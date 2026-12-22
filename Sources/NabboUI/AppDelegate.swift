import AppKit
import NabboCore
import SwiftUI

final class PopupPanel: NSPanel {
    var onKey: (NSEvent) -> Bool = { _ in false }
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

    public func applicationWillTerminate(_ notification: Notification) { library?.saveNow() }

    /// Opening the app again, such as from Finder, shows the popup.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { show(); return false }

    private func makePanel() {
        model = PopupModel(library: library)
        panel = PopupPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 580),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: PopupView(model: model))
        panel.delegate = self
        panel.onKey = { [weak self] event in self?.model.handle(event) ?? false }
        model.close = { [weak self] in self?.panel.orderOut(nil) }
        model.paste = { [weak self] clip, plain in self?.paste(clip, plain: plain) }
    }

    private func toggle() { panel.isVisible ? panel.orderOut(nil) : show() }

    @objc private func show() {
        let mouse = NSEvent.mouseLocation
        let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let size = NSSize(width: min(600, area.width - 40), height: min(580, area.height - 40))
        panel.setFrame(NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2 + min(40, (area.height - size.height) / 4),
                              width: size.width, height: size.height), display: true)
        model.open()
        panel.makeKeyAndOrderFront(nil)
    }

    public func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === panel { panel.orderOut(nil) }
    }

    private func paste(_ clip: Clip, plain: Bool) {
        clipboard.copy(clip, plain: plain)
        panel.orderOut(nil)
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
