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
    private var welcome: NSWindow?
    private var whatsNew: NSWindow?
    private let pauseItem = NSMenuItem(title: "", action: #selector(togglePause), keyEquivalent: "")
    private var registered = false
    private var statusItem: NSStatusItem!
    private let updates = Updates()
    private let hotKey = HotKey()
    private var shortcut = Shortcut.load()

    public func applicationDidFinishLaunching(_ notification: Notification) {
        if Self.needsWelcome(hasHistory: Store.hasHistory(in: Store.defaultFolder), defaults: .standard) {
            let view = WelcomeView(shortcut: shortcut, start: { [weak self] importAll in
                self?.start(firstLaunch: true, importAll: importAll)
            }, quit: { NSApp.terminate(nil) })
            let window = makeWindow(title: "Welcome to Nabbo", content: view)
            welcome = window
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        } else {
            start(firstLaunch: false, importAll: false)
        }
    }

    static func needsWelcome(hasHistory: Bool, defaults: UserDefaults) -> Bool {
        !hasHistory && !defaults.bool(forKey: "didStart")
    }

    private func makeWindow(title: String, content: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    public func windowWillClose(_ notification: Notification) {
        if let welcome, notification.object as? NSWindow === welcome { NSApp.terminate(nil) }
        if let whatsNew, notification.object as? NSWindow === whatsNew { self.whatsNew = nil }
    }

    private func start(firstLaunch: Bool, importAll: Bool) {
        library = Self.openLibrary {
            let folder = Store.defaultFolder
            let key = try KeychainKey.load(mayCreate: !Store.hasHistory(in: folder))
            let limit = UserDefaults.standard.object(forKey: "limit") as? Int ?? History.defaultLimit
            return try Library(store: Store(folder: folder, key: key), limit: limit)
        } retry: { error in
            let alert = NSAlert()
            alert.messageText = "Nabbo can't open your saved clips"
            alert.informativeText = "\(error.localizedDescription)\n\nYour saved history and attachments are untouched. Allow Keychain access if asked. If the history is damaged, keep the original files and restore a known good backup before retrying."
            alert.addButton(withTitle: "Retry")
            alert.addButton(withTitle: "Quit")
            NSApp.activate()
            return alert.runModal() == .alertFirstButtonReturn
        }
        guard library != nil else { NSApp.terminate(nil); return }
        UserDefaults.standard.set(true, forKey: "didStart")
        welcome?.orderOut(nil)
        welcome = nil
        clipboard = Clipboard(library: library)
        clipboard.start()
        makePanel()
        makeStatusItem()
        hotKey.action = { [weak self] in self?.toggle() }
        registered = hotKey.register(shortcut)
        log("started: \(library.history.clips.count) clips, shortcut \(shortcut.display) \(registered ? "ready" : "taken"), may paste \(Clipboard.mayPaste), clipboard access \(NSPasteboard.general.accessBehavior.rawValue)")
        if WhatsNew.recordLaunch(version: Updates.version, firstLaunch: firstLaunch, defaults: .standard) {
            openWhatsNew()
        }
        if !registered || importAll { presentSettings(importAll: importAll) }
        else if firstLaunch { show() }
    }

    // Only a fully loaded library may reach capture or the quit-time save.
    static func openLibrary(_ open: () throws -> Library, retry: (Error) -> Bool) -> Library? {
        while true {
            do { return try open() }
            catch { if !retry(error) { return nil } }
        }
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Self.terminationReply(for: library) {
            let alert = NSAlert()
            alert.messageText = "Nabbo couldn’t save your changes"
            alert.informativeText = "Check free space and write permissions, then retry. Quitting now will lose changes since the last successful save."
            alert.addButton(withTitle: "Retry")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Quit Without Saving").hasDestructiveAction = true
            NSApp.activate()
            return alert.runModal()
        }
    }

    static func terminationReply(for library: Library?, onFailure: () -> NSApplication.ModalResponse) -> NSApplication.TerminateReply {
        guard let library else { return .terminateNow }
        while !library.finish() {
            switch onFailure() {
            case .alertFirstButtonReturn: continue
            case .alertThirdButtonReturn: return .terminateNow
            default: return .terminateCancel
            }
        }
        return .terminateNow
    }

    /// Opening the app again, such as from Finder, shows the popup.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { show(); return false }

    private func makePanel() {
        model = PopupModel(library: library, clipboard: clipboard)
        model.openSettings = { [weak self] in self?.openSettings() }
        model.togglePause = { [weak self] in self?.togglePause() }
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
        if let welcome { welcome.makeKeyAndOrderFront(nil); return }
        guard let panel else { return }
        clipboard.refreshAccess()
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
        guard clipboard.copy(clip, plain: plain) else {
            model.copyFailed = true
            NSSound.beep()
            return
        }
        hide()
        clipboard.refreshAccess()
        guard clipboard.willPaste else { return }
        let target = NSWorkspace.shared.frontmostApplication
        let change = NSPasteboard.general.changeCount
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            guard let target, target != .current, target == NSWorkspace.shared.frontmostApplication,
                  change == NSPasteboard.general.changeCount else { return }
            Clipboard.pressPaste()
        }
    }

    @objc private func togglePause() {
        clipboard.togglePause()
        updateStatus()
    }

    private func updateStatus() {
        let paused = clipboard.paused
        pauseItem.title = paused ? "Resume Recording" : "Pause Recording"
        let label = paused ? "Nabbo — Recording paused" : "Nabbo"
        statusItem.button?.image = paused
            ? NSImage(systemSymbolName: "pause.circle", accessibilityDescription: label)
            : .peek(description: label)
        statusItem.button?.toolTip = label
    }

    private func makeStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateStatus()
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Nabbo", action: #selector(show), keyEquivalent: "")
        menu.addItem(pauseItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "About Nabbo", action: #selector(about), keyEquivalent: "")
        menu.addItem(withTitle: "What’s New", action: #selector(openWhatsNew), keyEquivalent: "")
        updates.start(in: menu)
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Nabbo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for item in menu.items where item.target == nil && item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
        statusItem.menu = menu
    }

    static var aboutCredits: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        return NSAttributedString(string: "View Nabbo on GitHub", attributes: [
            .link: URL(string: "https://github.com/micheleh/nabbo")!,
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
            .paragraphStyle: paragraph
        ])
    }

    @objc private func about() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: Self.aboutCredits])
    }

    @objc private func openWhatsNew() {
        hide()
        if whatsNew == nil {
            let view = WhatsNewView(releases: WhatsNew.releases(for: Updates.version)) { [weak self] in
                self?.whatsNew?.close()
            }
            whatsNew = makeWindow(title: "What’s New in Nabbo", content: view)
        }
        NSApp.activate()
        whatsNew?.makeKeyAndOrderFront(nil)
    }

    @objc private func openSettings() { presentSettings(importAll: false) }

    private func presentSettings(importAll: Bool) {
        hide()
        if settings == nil {
            let view = SettingsView(library: library, clipboard: clipboard, updates: updates.preferences, limit: library.history.limit,
                                    shortcut: shortcut, shortcutTaken: !registered, importOnOpen: importAll,
                                    openWhatsNew: { [weak self] in self?.openWhatsNew() },
                                    togglePause: { [weak self] in self?.togglePause() }, setShortcut: { [weak self] new in
                guard let self else { return false }
                guard hotKey.register(new) else { registered = hotKey.register(shortcut); return false }
                registered = true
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
