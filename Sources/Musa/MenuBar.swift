import AppKit

extension Notification.Name {
    static let musaOpenSettings = Notification.Name("musaOpenSettings")
}

@MainActor final class MenuBarController: NSObject, ObservableObject, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var toggleItem: NSMenuItem?
    private weak var voice: VoiceEngine?

    func install(voice: VoiceEngine) {
        self.voice = voice
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "MUSA")
        image?.isTemplate = true
        item.button?.image = image

        let menu = NSMenu()
        menu.delegate = self
        let toggle = NSMenuItem(title: "Start Listening", action: #selector(toggleListening), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        toggleItem = toggle
        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit MUSA", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        item.menu = menu
        statusItem = item
    }

    func menuWillOpen(_ menu: NSMenu) {
        toggleItem?.title = voice?.listening == true ? "Stop Listening" : "Start Listening"
    }

    @objc private func toggleListening() {
        voice?.toggle()
    }

    @objc private func openSettings() {
        NotificationCenter.default.post(name: .musaOpenSettings, object: nil)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first?.makeKeyAndOrderFront(nil)
    }
}
