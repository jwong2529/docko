import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var store: StickerStore
    @State private var isShowingFileImporter = false
    @State private var isShowingPhotosPicker = false
    @State private var isDropTargeted = false

    private let columns = [
        GridItem(.adaptive(minimum: 96, maximum: 112), spacing: 12)
    ]

    var body: some View {
        VStack(spacing: 16) {
            headerView

            if let errorMessage = store.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text(errorMessage)
                        .font(.callout)
                        .lineLimit(2)
                    Spacer()
                    Button("Dismiss") {
                        store.errorMessage = nil
                    }
                    .buttonStyle(.borderless)
                }
                .padding(10)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }

            if store.stickers.isEmpty {
                emptyStateView
            } else {
                stickerGridView
            }

            schedulerBarView

            footerView
        }
        .padding(20)
        .frame(minWidth: 460, minHeight: 380)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    .padding(8)
            }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .fileImporter(
            isPresented: $isShowingFileImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                Task {
                    for url in urls {
                        await store.importFile(at: url)
                    }
                }
            }
        }
        .sheet(isPresented: $isShowingPhotosPicker) {
            PhotosPickerSheet { image in
                Task {
                    await store.importImage(image)
                }
            }
            .frame(width: 640, height: 480)
        }
    }

    private var headerView: some View {
        HStack(spacing: 14) {
            Group {
                if let selectedID = store.selectedStickerID,
                   let selected = store.stickers.first(where: { $0.id == selectedID }),
                   let image = store.image(for: selected) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: "sparkles.square.filled.on.square")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 56, height: 56)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 2) {
                Text("Docko")
                    .font(.headline)
                Text("Drop an image or pick a photo to lift its subject onto your Dock.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if store.isProcessing {
                ProgressView()
                    .controlSize(.small)
            }

            Button("Paste") {
                Task {
                    await store.importFromPasteboard()
                }
            }

            Button("Photos") {
                isShowingPhotosPicker = true
            }

            Button("Import File...") {
                isShowingFileImporter = true
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var schedulerBarView: some View {
        HStack(spacing: 12) {
            Toggle("Auto-Change", isOn: $store.isSchedulerEnabled)
                .toggleStyle(.switch)
                .controlSize(.small)

            Picker("Mode", selection: $store.scheduleMode) {
                ForEach(ScheduleMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 140)
            .disabled(!store.isSchedulerEnabled)

            Picker("Every", selection: $store.scheduleInterval) {
                ForEach(ScheduleInterval.allCases) { interval in
                    Text(interval.label).tag(interval)
                }
            }
            .frame(width: 120)
            .disabled(!store.isSchedulerEnabled)

            Spacer()

            if store.isSchedulerEnabled && store.stickers.count < 2 {
                Text("Add 2+ stickers")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private var footerView: some View {
        HStack {
            Toggle(
                "Launch at Login",
                isOn: Binding(
                    get: { store.launchAtLogin },
                    set: { store.setLaunchAtLogin($0) }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.small)

            Spacer()

            Text("Closing this window keeps your sticker in the Dock.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.badge.plus")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text("No stickers yet")
                .font(.headline)
            Text("Drag a PNG, HEIC, or JPG here, or use Photos / Import File above.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
    }

    private var stickerGridView: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(store.stickers) { item in
                    StickerTile(
                        image: store.image(for: item),
                        isSelected: item.id == store.selectedStickerID
                    )
                    .onTapGesture {
                        store.select(item)
                    }
                    .contextMenu {
                        Button("Use as Dock Icon") {
                            store.select(item)
                        }
                        Divider()
                        Button("Delete", role: .destructive) {
                            store.delete(item)
                        }
                    }
                }
            }
            .padding(4)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                    guard let urlData = data as? Data,
                          let url = URL(dataRepresentation: urlData, relativeTo: nil) else {
                        return
                    }
                    Task { @MainActor in
                        await store.importFile(at: url)
                    }
                }
            } else if provider.canLoadObject(ofClass: NSImage.self) {
                handled = true
                provider.loadObject(ofClass: NSImage.self) { object, _ in
                    guard let image = object as? NSImage else { return }
                    Task { @MainActor in
                        await store.importImage(image)
                    }
                }
            }
        }
        return handled
    }
}

private struct StickerTile: View {
    let image: NSImage?
    let isSelected: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(.quaternary.opacity(0.45))

            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(8)
            }
        }
        .frame(height: 96)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2.5)
        )
    }
}
