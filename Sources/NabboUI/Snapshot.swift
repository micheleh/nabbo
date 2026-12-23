import AppKit
import NabboCore
import SwiftUI

/// Draws the popup and settings with made-up clips, for `nabbo-check snapshot`.
public enum Snapshot {
    public static func write(to folder: URL, store: Store) async throws {
        let library = try Library(store: store, limit: History.defaultLimit)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let welcome = WelcomeView(shortcut: .standard, start: { _ in }, quit: {})
        try await draw(welcome, dark: false, to: folder.appending(path: "welcome.png"))
        try await draw(welcome, dark: true, to: folder.appending(path: "welcome-dark.png"))
        let whatsNew = WhatsNewView(releases: WhatsNew.releases(for: nil), close: {})
        try await draw(whatsNew, dark: false, to: folder.appending(path: "whats-new.png"))
        try await draw(whatsNew, dark: true, to: folder.appending(path: "whats-new-dark.png"))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let clipboard = Clipboard(library: library, board: board)
        let model = PopupModel(library: library, clipboard: clipboard)
        try await draw(PopupView(model: model).frame(width: 480, height: 300), dark: false, to: folder.appending(path: "empty.png"))
        let samples: [(String, [String], Bool)] = [
            ("https://jenkins.example.com/job/nightly/", ["Jenkins", "Work", "CI"], true),
            // Shaped like keys, but plainly made up.
            ("AIza" + String(repeating: "EXAMPLE", count: 5), ["Maps key", "Work"], true),
            ("https://developer.apple.com/documentation/appkit/nspasteboard", [], false),
            ("let board = NSPasteboard.general\nif board.changeCount > 0 {\n    print(board)\n}", ["Swift", "Nabbo"], false),
            ("ghp_" + String(repeating: "EXAMPLE00", count: 4), [], false),
            ("#1D9E75", [], false),
            (String(repeating: "Meeting moved to Thursday at 14:00, room 3. Bring the updated roadmap. ", count: 6), [], false),
            ("שלום, הפגישה נדחתה ליום חמישי", ["Work"], false),
        ]
        library.change { h in _ = h.merge(samples.map { Clip(content: ClipContent(text: $0.0), tags: $0.1, pinned: $0.2, source: "Safari") }) }
        let picture = NSImage(size: NSSize(width: 640, height: 300), flipped: false) { rect in
            NSColor.systemTeal.setFill(); rect.fill()
            NSColor.systemOrange.setFill(); NSBezierPath(ovalIn: NSRect(x: 420, y: 130, width: 110, height: 110)).fill()
            return true
        }
        library.add(ClipContent(png: picture.tiffRepresentation.flatMap(pngData(from:))), source: "Screenshot")

        model.open()
        let popup = PopupView(model: model).frame(width: 600, height: 580)
        try await draw(popup, dark: false, to: folder.appending(path: "popup-light.png"))
        try await draw(popup, dark: true, to: folder.appending(path: "popup-dark.png"))
        try await draw(PopupView(model: model).frame(width: 480, height: 300), dark: false, to: folder.appending(path: "popup-narrow.png"))
        // Just deleted: by key, then from the context menu during a search.
        model.delete(library.history.clips[3])
        try await draw(popup, dark: false, to: folder.appending(path: "deleted-light.png"))
        try await draw(popup, dark: true, to: folder.appending(path: "deleted-dark.png"))
        model.query = "work"
        try await draw(popup, dark: false, to: folder.appending(path: "search.png"))
        model.delete(model.clips[1])
        try await draw(popup, dark: false, to: folder.appending(path: "deleted-search.png"))
        while library.undoDelete() != nil {}
        model.open()
        model.select(library.history.clips[1].id)
        try await draw(popup, dark: false, to: folder.appending(path: "secret-selected.png"))
        model.toggleReveal(library.history.clips[1])
        try await draw(popup, dark: false, to: folder.appending(path: "secret-revealed.png"))
        model.editTags(library.history.clips[0])
        try await draw(popup, dark: false, to: folder.appending(path: "tags.png"))
        let settings = SettingsView(library: library, clipboard: clipboard, updates: UpdatePreferences(updater: nil), limit: 500, shortcut: .standard,
                                    shortcutTaken: false, importOnOpen: false, openWhatsNew: {}, togglePause: {},
                                    setShortcut: { _ in true }, recording: { _ in })
        try await draw(settings, dark: false, to: folder.appending(path: "settings.png"))
        // Opening with many pinned clips must land on the newest recent one.
        library.change { h in _ = h.merge((1...31).map { Clip(content: ClipContent(text: "Pinned clip \($0)"), pinned: true) }) }
        model.open()
        try await draw(popup, dark: false, to: folder.appending(path: "many-pinned.png"))
    }

    private static func draw(_ view: some View, dark: Bool, to url: URL) async throws {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        try await Task.sleep(for: .milliseconds(700))
        host.layoutSubtreeIfNeeded()
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: url)
    }
}
