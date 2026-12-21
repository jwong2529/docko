import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = StickerStore()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        store.applyCurrentDockIcon()
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()

        let nextItem = NSMenuItem(title: "Next Sticker", action: #selector(nextSticker), keyEquivalent: "")
        nextItem.target = self
        nextItem.isEnabled = !store.stickers.isEmpty
        menu.addItem(nextItem)

        let randomItem = NSMenuItem(title: "Random Sticker", action: #selector(randomSticker), keyEquivalent: "")
        randomItem.target = self
        randomItem.isEnabled = store.stickers.count > 1
        menu.addItem(randomItem)

        if !store.stickers.isEmpty {
            menu.addItem(NSMenuItem.separator())
            for (index, sticker) in store.stickers.prefix(8).enumerated() {
                let item = NSMenuItem(
                    title: "Sticker \(index + 1)",
                    action: #selector(selectStickerFromMenu(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = sticker.id
                item.state = sticker.id == store.selectedStickerID ? .on : .off
                menu.addItem(item)
            }
        }

        return menu
    }

    @objc private func nextSticker() {
        store.selectNext()
    }

    @objc private func randomSticker() {
        store.selectRandom()
    }

    @objc private func selectStickerFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let sticker = store.stickers.first(where: { $0.id == id }) else {
            return
        }
        store.select(sticker)
    }
}
