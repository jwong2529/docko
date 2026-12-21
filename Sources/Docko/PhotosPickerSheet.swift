import AppKit
import PhotosUI
import SwiftUI

struct PhotosPickerSheet: NSViewControllerRepresentable {
    let onSelect: (NSImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeNSViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateNSViewController(_ nsViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect, dismiss: dismiss)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onSelect: (NSImage) -> Void
        private let dismiss: DismissAction

        init(onSelect: @escaping (NSImage) -> Void, dismiss: DismissAction) {
            self.onSelect = onSelect
            self.dismiss = dismiss
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let provider = results.first?.itemProvider else {
                Task { @MainActor in
                    self.dismiss()
                }
                return
            }

            if provider.canLoadObject(ofClass: NSImage.self) {
                provider.loadObject(ofClass: NSImage.self) { [weak self] object, _ in
                    guard let self else { return }
                    if let image = object as? NSImage {
                        Task { @MainActor in
                            self.onSelect(image)
                            self.dismiss()
                        }
                    } else {
                        Task { @MainActor in
                            self.dismiss()
                        }
                    }
                }
            } else {
                Task { @MainActor in
                    self.dismiss()
                }
            }
        }
    }
}
