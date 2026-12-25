import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = StickerStore()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        store.applyCurrentDockIcon()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            NSApp.activate(ignoringOtherApps: true)
            if let window = sender.windows.first(where: { $0.canBecomeMain }) {
                window.makeKeyAndOrderFront(nil)
            }
        }
        return true
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()

        let openItem = NSMenuItem(title: "Open Window", action: #selector(openMainWindow), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(NSMenuItem.separator())

        let nextItem = NSMenuItem(title: "Next Sticker", action: #selector(nextSticker), keyEquivalent: "")
        nextItem.target = self
        nextItem.isEnabled = !store.stickers.isEmpty
        menu.addItem(nextItem)

        let randomItem = NSMenuItem(title: "Random Sticker", action: #selector(randomSticker), keyEquivalent: "")
        randomItem.target = self
        randomItem.isEnabled = store.stickers.count > 1
        menu.addItem(randomItem)

        let autoChangeTitle = store.isSchedulerEnabled
            ? "Auto-Change: \(store.scheduleMode.label) (\(store.scheduleInterval.label))"
            : "Auto-Change"
        let autoChangeItem = NSMenuItem(title: autoChangeTitle, action: #selector(toggleAutoChange), keyEquivalent: "")
        autoChangeItem.target = self
        autoChangeItem.state = store.isSchedulerEnabled ? .on : .off
        menu.addItem(autoChangeItem)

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

    @objc private func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func nextSticker() {
        store.selectNext()
    }

    @objc private func randomSticker() {
        store.selectRandom()
    }

    @objc private func toggleAutoChange() {
        store.toggleScheduler()
    }

    @objc private func selectStickerFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let sticker = store.stickers.first(where: { $0.id == id }) else {
            return
        }
        store.select(sticker)
    }
}
