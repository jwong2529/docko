import AppKit
import Combine
import Foundation
import ServiceManagement
import UniformTypeIdentifiers

enum ScheduleMode: String, Codable, CaseIterable, Identifiable {
    case sequential
    case random

    var id: String { rawValue }

    var label: String {
        switch self {
        case .sequential:
            return "Rotate"
        case .random:
            return "Random"
        }
    }
}

enum ScheduleInterval: TimeInterval, Codable, CaseIterable, Identifiable {
    case oneMinute = 60
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case thirtyMinutes = 1800
    case oneHour = 3600
    case oneDay = 86400

    var id: TimeInterval { rawValue }

    var label: String {
        switch self {
        case .oneMinute:
            return "1 min"
        case .fiveMinutes:
            return "5 min"
        case .fifteenMinutes:
            return "15 min"
        case .thirtyMinutes:
            return "30 min"
        case .oneHour:
            return "1 hour"
        case .oneDay:
            return "Daily"
        }
    }
}

struct StickerItem: Identifiable, Codable, Equatable {
    let id: UUID
    let fileName: String
    let createdAt: Date

    var title: String {
        fileName.replacingOccurrences(of: ".png", with: "")
    }
}

@MainActor
final class StickerStore: ObservableObject {
    @Published private(set) var stickers: [StickerItem] = []
    @Published var selectedStickerID: UUID?
    @Published var isProcessing = false
    @Published var errorMessage: String?
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var isSchedulerEnabled = false {
        didSet {
            userDefaults.set(isSchedulerEnabled, forKey: schedulerEnabledKey)
            rescheduleTimer()
        }
    }
    @Published var scheduleMode: ScheduleMode = .sequential {
        didSet {
            userDefaults.set(scheduleMode.rawValue, forKey: scheduleModeKey)
        }
    }
    @Published var scheduleInterval: ScheduleInterval = .fifteenMinutes {
        didSet {
            userDefaults.set(scheduleInterval.rawValue, forKey: scheduleIntervalKey)
            rescheduleTimer()
        }
    }

    private let fileManager = FileManager.default
    private let userDefaults: UserDefaults
    private let customStorageDirectory: URL?
    private let selectedKey = "Docko.selectedStickerID"
    private let schedulerEnabledKey = "Docko.schedulerEnabled"
    private let scheduleModeKey = "Docko.scheduleMode"
    private let scheduleIntervalKey = "Docko.scheduleInterval"
    private let metadataFileName = "stickers.json"
    private nonisolated(unsafe) var schedulerTimer: Timer?
    private nonisolated(unsafe) var wakeObserver: NSObjectProtocol?
    private var nextScheduledChange: Date?

    private var storageDirectory: URL {
        if let customStorageDirectory {
            return customStorageDirectory
        }
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("Docko", isDirectory: true)
    }

    private var metadataURL: URL {
        storageDirectory.appendingPathComponent(metadataFileName)
    }

    init(userDefaults: UserDefaults = .standard, storageDirectory: URL? = nil) {
        self.userDefaults = userDefaults
        self.customStorageDirectory = storageDirectory
        ensureStorageDirectory()
        load()
        applyCurrentDockIcon()
        observeWakeNotifications()
        rescheduleTimer()
    }

    deinit {
        schedulerTimer?.invalidate()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    func imageURL(for item: StickerItem) -> URL {
        storageDirectory.appendingPathComponent(item.fileName)
    }

    func image(for item: StickerItem) -> NSImage? {
        NSImage(contentsOf: imageURL(for: item))
    }

    func select(_ item: StickerItem, resetSchedule: Bool = true) {
        selectedStickerID = item.id
        userDefaults.set(item.id.uuidString, forKey: selectedKey)
        applyDockIcon(for: item)
        if resetSchedule {
            rescheduleTimer()
        }
    }

    func selectNext(resetSchedule: Bool = true) {
        guard !stickers.isEmpty else { return }
        guard let currentID = selectedStickerID,
              let index = stickers.firstIndex(where: { $0.id == currentID }) else {
            select(stickers[0], resetSchedule: resetSchedule)
            return
        }
        let nextIndex = (index + 1) % stickers.count
        select(stickers[nextIndex], resetSchedule: resetSchedule)
    }

    func selectRandom(resetSchedule: Bool = true) {
        guard !stickers.isEmpty else { return }
        if stickers.count == 1 {
            select(stickers[0], resetSchedule: resetSchedule)
            return
        }
        let candidates = stickers.filter { $0.id != selectedStickerID }
        if let pick = candidates.randomElement() {
            select(pick, resetSchedule: resetSchedule)
        }
    }

    func advanceScheduledSticker() {
        guard stickers.count > 1 else { return }
        switch scheduleMode {
        case .sequential:
            selectNext(resetSchedule: false)
        case .random:
            selectRandom(resetSchedule: false)
        }
    }

    func toggleScheduler() {
        isSchedulerEnabled.toggle()
    }

    func delete(_ item: StickerItem) {
        try? fileManager.removeItem(at: imageURL(for: item))
        stickers.removeAll { $0.id == item.id }
        saveMetadata()

        if selectedStickerID == item.id {
            if let first = stickers.first {
                select(first)
            } else {
                selectedStickerID = nil
                userDefaults.removeObject(forKey: selectedKey)
                NSApp.applicationIconImage = nil
                rescheduleTimer()
            }
        } else {
            rescheduleTimer()
        }
    }

    func importFile(at url: URL) async {
        isProcessing = true
        errorMessage = nil
        defer { isProcessing = false }

        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let stickerImage = try await StickerProcessor.makeSticker(from: url)
            saveStickerImage(stickerImage)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importImage(_ image: NSImage) async {
        isProcessing = true
        errorMessage = nil
        defer { isProcessing = false }

        do {
            let stickerImage = try await StickerProcessor.makeSticker(from: image)
            saveStickerImage(stickerImage)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importFromPasteboard(_ pasteboard: NSPasteboard = .general) async {
        if let pngData = pasteboard.data(forType: .png),
           let image = NSImage(data: pngData) {
            await importImage(image)
            return
        }

        if let heicData = pasteboard.data(forType: NSPasteboard.PasteboardType(UTType.heic.identifier)),
           let image = NSImage(data: heicData) {
            await importImage(image)
            return
        }

        if let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let image = images.first {
            await importImage(image)
            return
        }

        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL],
           let url = urls.first {
            await importFile(at: url)
            return
        }

        errorMessage = "Clipboard does not contain an image."
    }

    func applyCurrentDockIcon() {
        guard let selectedID = selectedStickerID,
              let item = stickers.first(where: { $0.id == selectedID }) else {
            return
        }
        applyDockIcon(for: item)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            errorMessage = "Could not update Launch at Login: \(error.localizedDescription)"
        }
    }

    private func applyDockIcon(for item: StickerItem) {
        guard let image = image(for: item) else { return }
        NSApp.applicationIconImage = image
    }

    private func saveStickerImage(_ image: NSImage) {
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            errorMessage = "Failed to encode sticker as PNG."
            return
        }

        let id = UUID()
        let fileName = "\(id.uuidString).png"
        let destination = storageDirectory.appendingPathComponent(fileName)

        do {
            try pngData.write(to: destination, options: .atomic)
            let item = StickerItem(id: id, fileName: fileName, createdAt: Date())
            stickers.insert(item, at: 0)
            saveMetadata()
            select(item)
        } catch {
            errorMessage = "Could not save sticker: \(error.localizedDescription)"
        }
    }

    private func ensureStorageDirectory() {
        try? fileManager.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
    }

    private func load() {
        isSchedulerEnabled = userDefaults.bool(forKey: schedulerEnabledKey)
        if let rawMode = userDefaults.string(forKey: scheduleModeKey),
           let mode = ScheduleMode(rawValue: rawMode) {
            scheduleMode = mode
        }
        let rawInterval = userDefaults.double(forKey: scheduleIntervalKey)
        if let interval = ScheduleInterval(rawValue: rawInterval) {
            scheduleInterval = interval
        }

        if let rawID = userDefaults.string(forKey: selectedKey) {
            selectedStickerID = UUID(uuidString: rawID)
        }

        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode([StickerItem].self, from: data) else {
            stickers = []
            return
        }

        stickers = decoded.filter { fileManager.fileExists(atPath: imageURL(for: $0).path) }
    }

    private func rescheduleTimer() {
        schedulerTimer?.invalidate()
        schedulerTimer = nil
        nextScheduledChange = nil

        guard isSchedulerEnabled, stickers.count > 1 else {
            return
        }

        let interval = scheduleInterval.rawValue
        nextScheduledChange = Date().addingTimeInterval(interval)

        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.advanceScheduledSticker()
                self.nextScheduledChange = Date().addingTimeInterval(self.scheduleInterval.rawValue)
            }
        }
        timer.tolerance = min(interval * 0.1, 30)
        schedulerTimer = timer
    }

    private func observeWakeNotifications() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      self.isSchedulerEnabled,
                      self.stickers.count > 1,
                      let nextScheduledChange = self.nextScheduledChange,
                      Date() >= nextScheduledChange else {
                    return
                }
                self.advanceScheduledSticker()
                self.rescheduleTimer()
            }
        }
    }

    private func saveMetadata() {
        guard let data = try? JSONEncoder().encode(stickers) else { return }
        try? data.write(to: metadataURL, options: .atomic)
    }
}
