import AppKit
import Combine
import SwiftUI

@main
struct DuoMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

/// Menu bar icon with a real dropdown menu (like Wi-Fi or Control Center), not a floating window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = Settings.shared
    private let status = Status()
    private var engine: Engine?
    private var statusItem: NSStatusItem?
    private var panelHost: NSHostingView<PopoverView>?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item

        let host = NSHostingView(rootView: PopoverView(settings: settings, status: status))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        panelHost = host

        let panelItem = NSMenuItem()
        panelItem.view = host
        let menu = NSMenu()
        menu.addItem(panelItem)
        menu.delegate = self
        item.menu = menu

        updateIcon()
        settings.$enabled
            .sink { [weak self] _ in Task { @MainActor in self?.updateIcon() } }
            .store(in: &cancellables)

        // Keep the menu sized to its content (e.g. when the permissions card goes away).
        status.objectWillChange.merge(with: settings.objectWillChange)
            .sink { [weak self] _ in Task { @MainActor in self?.resizePanel() } }
            .store(in: &cancellables)

        status.launchAtLogin = LoginItem.isEnabled

        let engine = Engine(settings: settings, status: status)
        engine.start()
        self.engine = engine
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine?.removeTaps()
    }

    func menuWillOpen(_ menu: NSMenu) {
        status.launchAtLogin = LoginItem.isEnabled
        resizePanel()
    }

    private func resizePanel() {
        guard let host = panelHost else { return }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        if host.frame.size != size {
            host.setFrameSize(size)
        }
    }

    private func updateIcon() {
        let name = settings.enabled ? "cursorarrow.rays" : "cursorarrow.slash"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Duo")
            ?? NSImage(systemSymbolName: "cursorarrow", accessibilityDescription: "Duo")
        image?.isTemplate = true
        statusItem?.button?.image = image
    }
}
