import AppKit
import NabboCore
import SwiftUI

final class PopupPanel: NSPanel {
    static let standardSize = NSSize(width: 600, height: 580)
    var onKey: (NSEvent) -> Bool = { _ in false }
    private var placed = false

    init(content: some View) {
        super.init(contentRect: NSRect(origin: .zero, size: Self.standardSize),
                   styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: content)
        // The user sets the size, not the content.
        host.sizingOptions = []
        contentView = host
        contentMinSize = NSSize(width: 480, height: 300)
    }

    /// Centers the panel in `area` the first time. After that it stays where the user left it,
    /// until Nabbo quits, unless that place is no longer on a screen.
    func place(in area: NSRect, screens: [NSRect]) {
        let reachable = screens.contains { let part = $0.intersection(frame); return part.width >= 100 && part.height >= 100 }
        if placed, reachable { return }
        let wanted = placed ? frame.size : Self.standardSize
        placed = true
        let size = NSSize(width: min(wanted.width, area.width - 40), height: min(wanted.height, area.height - 40))
        setFrame(NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2 + min(40, (area.height - size.height) / 4),
                        width: size.width, height: size.height), display: true)
    }

    override var canBecomeKey: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKey(event) { return }
        super.sendEvent(event)
    }
}

public final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var library: Library!
    private var clipboard: Clipboard!
    private var model: PopupModel!
    private var panel: PopupPanel!
    private var settings: NSWindow?
    private var statusItem: NSStatusItem!
    private let hotKey = HotKey()
    private var shortcut = Shortcut.load()

    public func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let folder = Store.defaultFolder
            let key = try KeychainKey.load(mayCreate: !Store.hasHistory(in: folder))
            let limit = UserDefaults.standard.object(forKey: "limit") as? Int ?? History.defaultLimit
            library = try Library(store: Store(folder: folder, key: key), limit: limit)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Nabbo can't open your saved clips"
            alert.informativeText = "\(error.localizedDescription)\n\nNothing was changed or deleted. Open Nabbo again, and allow access to its key if your Mac asks."
            NSApp.activate()
            alert.runModal()
            exit(1)
        }
        clipboard = Clipboard(library: library)
        clipboard.start()
        makePanel()
        makeStatusItem()
        hotKey.action = { [weak self] in self?.toggle() }
        let registered = hotKey.register(shortcut)
        log("started: \(library.history.clips.count) clips, shortcut \(shortcut.display) \(registered ? "ready" : "taken"), may paste \(Clipboard.mayPaste), clipboard access \(NSPasteboard.general.accessBehavior.rawValue)")
        if !registered { openSettings() }
    }

    public func applicationWillTerminate(_ notification: Notification) { library?.finish() }

    /// Opening the app again, such as from Finder, shows the popup.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { show(); return false }

    private func makePanel() {
        model = PopupModel(library: library)
        panel = PopupPanel(content: PopupView(model: model))
        panel.delegate = self
        panel.onKey = { [weak self] event in self?.model.handle(event) ?? false }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        model.close = { [weak self] in self?.hide() }
        model.paste = { [weak self] clip, plain in self?.paste(clip, plain: plain) }
    }

    private func toggle() { panel.isVisible ? hide() : show() }

    private func hide() {
        guard panel.isVisible else { return }
        model.closed()
        panel.orderOut(nil)
    }

    @objc private func show() {
        let mouse = NSEvent.mouseLocation
        let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
        panel.place(in: area, screens: NSScreen.screens.map(\.visibleFrame))
        if !panel.isVisible { model.open() }
        panel.makeKeyAndOrderFront(nil)
    }

    public func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSWindow === panel else { return }
        Task {
            // The frontmost app can lag slightly behind the loss of focus.
            try? await Task.sleep(for: .milliseconds(50))
            if !panel.isKeyWindow { hide(unlessCapturing: NSWorkspace.shared.frontmostApplication) }
        }
    }

    /// Ends the stay that `hide(unlessCapturing:)` allows: the popup has no focus left to lose then.
    @objc private func appActivated(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard app != .current, !panel.isKeyWindow else { return }
        hide(unlessCapturing: app)
    }

    /// Snagit takes focus before it lists the windows it can capture, so hiding then would
    /// leave the popup in its picture of the screen but not among the windows to pick.
    private func hide(unlessCapturing app: NSRunningApplication?) {
        if !Self.isCaptureTool(app?.bundleIdentifier) { hide() }
    }

    /// Only Snagit's capture helper, whose identifier ends in its version, and not its editor.
    static func isCaptureTool(_ bundleID: String?) -> Bool {
        bundleID?.lowercased().hasPrefix("com.techsmith.snagit.capturehelper") ?? false
    }

    private func paste(_ clip: Clip, plain: Bool) {
        clipboard.copy(clip, plain: plain)
        hide()
        guard Clipboard.mayPaste else {
            if !UserDefaults.standard.bool(forKey: "askedToPaste") {
                UserDefaults.standard.set(true, forKey: "askedToPaste")
                Clipboard.askToPaste()
            }
            return
        }
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            Clipboard.pressPaste()
        }
    }

    private func makeStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "paperclip", accessibilityDescription: "Nabbo")
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Nabbo", action: #selector(show), keyEquivalent: "")
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Nabbo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
        statusItem.menu = menu
    }

    @objc private func openSettings() {
        if settings == nil {
            let view = SettingsView(library: library, limit: library.history.limit, shortcut: shortcut, setShortcut: { [weak self] new in
                guard let self else { return false }
                guard hotKey.register(new) else { _ = hotKey.register(shortcut); return false }
                shortcut = new
                new.save()
                return true
            }, recording: { [weak self] on in
                guard let self else { return }
                if on { hotKey.unregister() } else { _ = hotKey.register(shortcut) }
            })
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Nabbo Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    /// Startup facts only, never clip contents.
    private func log(_ line: String) {
        let url = URL.libraryDirectory.appending(path: "Logs/Nabbo.log")
        try? Data("\(Date().ISO8601Format()) \(line)\n".utf8).write(to: url)
    }
}
