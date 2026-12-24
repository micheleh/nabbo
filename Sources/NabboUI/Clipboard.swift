import AppKit
import Carbon.HIToolbox
import NabboCore
import Observation

/// Watches the clipboard, and puts clips back on it.
@Observable
public final class Clipboard {
    private let board: NSPasteboard
    private let defaults: UserDefaults
    private(set) var paused: Bool
    var allowSavingPasswords: Bool {
        didSet {
            guard oldValue != allowSavingPasswords else { return }
            defaults.set(allowSavingPasswords, forKey: "allowSavingPasswords")
            discardPendingCopy()
        }
    }
    var copyOnly: Bool {
        didSet { defaults.set(copyOnly, forKey: "copyOnly") }
    }
    private(set) var denied = false
    private(set) var pasteAllowed = false
    var willPaste: Bool { !copyOnly && pasteAllowed }
    private var lastChange: Int
    private var generation = 0
    private let access: () -> NSPasteboard.AccessBehavior
    private let sourceApp: () -> (id: String?, name: String?)
    private var timer: Timer?
    private let library: Library

    public convenience init(library: Library, board: NSPasteboard = .general, defaults: UserDefaults = .standard) {
        self.init(library: library, board: board, defaults: defaults, access: { board.accessBehavior }) {
            guard board.name == .general else { return (nil, nil) }
            let app = NSWorkspace.shared.frontmostApplication
            return (app?.bundleIdentifier, app?.localizedName)
        }
    }

    init(library: Library, board: NSPasteboard, defaults: UserDefaults,
         access: @escaping () -> NSPasteboard.AccessBehavior,
         sourceApp: @escaping () -> (id: String?, name: String?)) {
        self.library = library
        self.board = board
        self.defaults = defaults
        self.access = access
        self.sourceApp = sourceApp
        denied = access() == .alwaysDeny
        paused = defaults.bool(forKey: "paused")
        allowSavingPasswords = defaults.bool(forKey: "allowSavingPasswords")
        copyOnly = defaults.bool(forKey: "copyOnly")
        lastChange = board.changeCount
    }

    func refreshAccess() {
        checkAccess()
        pasteAllowed = Self.mayPaste
    }

    private func checkAccess() {
        let nowDenied = access() == .alwaysDeny
        guard nowDenied != denied else { return }
        denied = nowDenied
        discardPendingCopy()
    }

    // A prompt can run a nested event loop. Even if access comes back before
    // the read returns, its result belongs to the previous recording session.
    private func discardPendingCopy() {
        generation += 1
        lastChange = board.changeCount
    }

    func togglePause() {
        paused.toggle()
        defaults.set(paused, forKey: "paused")
        if paused {
            discardPendingCopy()
            timer?.invalidate()
            timer = nil
        } else {
            start()
        }
    }

    public func start() {
        refreshAccess()
        guard !paused, timer == nil else { return }
        // Never pick up a value copied before launch or during a pause.
        discardPendingCopy()
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // The frontmost app is only a hint. A browser extension or a quick app
    // switch can obscure the source, so always check every item for a marker.
    private static let passwordManagers: Set<String> = [
        "com.apple.passwords", "com.apple.passwords.menubarextra",
        "com.1password.1password", "com.agilebits.onepassword7", "com.agilebits.onepassword-osx",
        "com.bitwarden.desktop", "org.keepassxc.keepassxc"
    ]

    func check() {
        checkAccess()
        let change = board.changeCount
        guard !paused, !denied, change != lastChange else { return }
        lastChange = change
        let session = generation
        func stillCurrent() -> Bool {
            checkAccess()
            return session == generation && !paused && !denied && board.changeCount == change
        }

        let source = sourceApp()
        let manager = source.id.map { Self.passwordManagers.contains($0.lowercased()) } ?? false
        guard !manager || allowSavingPasswords else { return }
        let items = board.pasteboardItems
        guard stillCurrent(), let items, !items.isEmpty else { return }
        let sensitive = manager || items.contains { $0.types.contains(Self.concealed) }
        guard !sensitive || allowSavingPasswords else { return }
        let content = Self.read(board, concealed: sensitive)
        guard stillCurrent() else { return }
        library.add(content, source: source.name)
    }

    /// Password managers add this type to what they copy. See nspasteboard.org.
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    static func read(_ board: NSPasteboard, concealed: Bool? = nil) -> ClipContent {
        let concealed = concealed ?? (board.types?.contains(Self.concealed) == true)
        let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !files.isEmpty { return ClipContent(files: files.map { $0.path(percentEncoded: false) }, concealed: concealed) }
        let text = board.string(forType: .string)
        // Apps such as Excel add a picture of copied text. The text is what matters.
        let image = (text ?? "").isEmpty ? (board.data(forType: .png) ?? board.data(forType: .tiff)) : nil
        return ClipContent(text: text, html: board.data(forType: .html), rtf: board.data(forType: .rtf),
                           png: image.flatMap(pngData(from:)), concealed: concealed)
    }

    func copy(_ clip: Clip, plain: Bool) -> Bool {
        var content = library.content(of: clip)
        guard !content.isEmpty else { return false }
        content.concealed = clip.hidden
        let copied = Self.write(content, to: board, plain: plain)
        // Not added again, so pasting doesn't move the clip in the list.
        lastChange = board.changeCount
        return copied
    }

    @discardableResult
    static func write(_ content: ClipContent, to board: NSPasteboard, plain: Bool) -> Bool {
        board.clearContents()
        if !content.files.isEmpty, !plain {
            return board.writeObjects(content.files.map { NSURL(fileURLWithPath: $0) })
        }
        let item = NSPasteboardItem()
        let text = content.files.isEmpty ? content.text : content.files.joined(separator: "\n")
        if let text, !text.isEmpty { item.setString(text, forType: .string) }
        if !plain {
            if let html = content.html { item.setData(html, forType: .html) }
            if let rtf = content.rtf { item.setData(rtf, forType: .rtf) }
        }
        if let png = content.png { item.setData(png, forType: .png) }
        if content.concealed { item.setData(Data(), forType: concealed) }
        return board.writeObjects([item])
    }

    /// Whether macOS lets Nabbo press keys. AXIsProcessTrusted isn't enough: since macOS 27.3
    /// it's also true when only some apps may be controlled.
    static var mayPaste: Bool { CGPreflightPostEventAccess() }

    /// macOS can decline without showing another prompt. In that case take the
    /// user to the permission list. Opening Settings doesn't grant access.
    static func askToPaste(
        request: () -> Bool = CGRequestPostEventAccess,
        openSettings: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) -> Bool {
        if request() { return true }
        // The pane's name changed in macOS 27, but its link still uses Accessibility.
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        return openSettings(url)
    }

    /// What Privacy & Security calls the list Nabbo has to be in.
    static func permissionName(on version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        switch (version.majorVersion, version.minorVersion) {
        case (...26, _): "Accessibility"
        case (27, ...2): "Device Control and Data Access"
        default: "System & App Protection Override"
        }
    }

    /// Presses Command-V in the app the user came from.
    static func pressPaste() {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cgSessionEventTap)
        }
    }
}
