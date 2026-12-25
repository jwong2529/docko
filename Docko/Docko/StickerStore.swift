import AppKit
import Combine
import Foundation
import ServiceManagement
import UniformTypeIdentifiers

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

    private let fileManager = FileManager.default
    private let selectedKey = "Docko.selectedStickerID"
    private let metadataFileName = "stickers.json"

    private var storageDirectory: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("Docko", isDirectory: true)
    }

    private var metadataURL: URL {
        storageDirectory.appendingPathComponent(metadataFileName)
    }

    init() {
        ensureStorageDirectory()
        load()
        applyCurrentDockIcon()
    }

    func imageURL(for item: StickerItem) -> URL {
        storageDirectory.appendingPathComponent(item.fileName)
    }

    func image(for item: StickerItem) -> NSImage? {
        NSImage(contentsOf: imageURL(for: item))
    }

    func select(_ item: StickerItem) {
        selectedStickerID = item.id
        UserDefaults.standard.set(item.id.uuidString, forKey: selectedKey)
        applyDockIcon(for: item)
    }

    func selectNext() {
        guard !stickers.isEmpty else { return }
        guard let currentID = selectedStickerID,
              let index = stickers.firstIndex(where: { $0.id == currentID }) else {
            select(stickers[0])
            return
        }
        let nextIndex = (index + 1) % stickers.count
        select(stickers[nextIndex])
    }

    func selectRandom() {
        guard !stickers.isEmpty else { return }
        if stickers.count == 1 {
            select(stickers[0])
            return
        }
        let candidates = stickers.filter { $0.id != selectedStickerID }
        if let pick = candidates.randomElement() {
            select(pick)
        }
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
                UserDefaults.standard.removeObject(forKey: selectedKey)
                NSApp.applicationIconImage = nil
            }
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
        if let rawID = UserDefaults.standard.string(forKey: selectedKey) {
            selectedStickerID = UUID(uuidString: rawID)
        }

        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode([StickerItem].self, from: data) else {
            stickers = []
            return
        }

        stickers = decoded.filter { fileManager.fileExists(atPath: imageURL(for: $0).path) }
    }

    private func saveMetadata() {
        guard let data = try? JSONEncoder().encode(stickers) else { return }
        try? data.write(to: metadataURL, options: .atomic)
    }
}
