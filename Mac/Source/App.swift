import SwiftUI
import Combine

@main
@MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
    private var status: NSStatusItem?
    private var subscription: AnyCancellable?
    private lazy var model = RelayModel()

    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let main = NSMenu()
        main.addItem(withTitle: "О ScreenRelay", action: #selector(NSApp.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        main.addItem(.separator())
        main.addItem(withTitle: "Скрыть ScreenRelay", action: #selector(NSApp.hide(_:)), keyEquivalent: "h")
        main.addItem(withTitle: "Завершить ScreenRelay", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = main
        let edit = NSMenu(title: "Правка")
        edit.addItem(withTitle: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Выбрать всё", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = edit
        let actions = NSMenu(title: "Окно")
        actions.addItem(withTitle: "Свернуть", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        actions.addItem(withTitle: "Закрыть", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = actions
        NSApp.mainMenu = menu

        let content = NSHostingView(rootView: RelayView(model: model))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "ScreenRelay"
        window.delegate = self
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(Theme.base)
        window.isReleasedWhenClosed = false
        window.contentView = content
        window.center()
        subscription = model.$phase.sink { [weak self] phase in
            self?.showStatus(phase == .live || phase == .starting)
        }
        showWindow()
    }

    private func showStatus(_ active: Bool) {
        if let status { NSStatusBar.system.removeStatusItem(status); self.status = nil }
        guard active else { return }
        let icon = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        icon.button?.image = NSImage(systemSymbolName: "tv.fill", accessibilityDescription: "Идёт трансляция ScreenRelay")
        let menu = NSMenu()
        menu.addItem(withTitle: "Открыть ScreenRelay", action: #selector(showWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Остановить трансляцию", action: #selector(stop), keyEquivalent: "").target = self
        icon.menu = menu
        status = icon
    }

    @objc private func showWindow() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func stop() { model.stop() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func windowWillClose(_ notification: Notification) { model.stop() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { model.stop() }
}
