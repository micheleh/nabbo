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
    var copyOnly: Bool {
        didSet { defaults.set(copyOnly, forKey: "copyOnly") }
    }
    private(set) var denied = false
    private(set) var pasteAllowed = false
    var willPaste: Bool { !copyOnly && pasteAllowed }
    private var lastChange: Int
    private var timer: Timer?
    private let library: Library

    public init(library: Library, board: NSPasteboard = .general, defaults: UserDefaults = .standard) {
        self.library = library
        self.board = board
        self.defaults = defaults
        paused = defaults.bool(forKey: "paused")
        copyOnly = defaults.bool(forKey: "copyOnly")
        lastChange = board.changeCount
    }

    func refreshAccess() {
        denied = board.accessBehavior == .alwaysDeny
        pasteAllowed = Self.mayPaste
    }

    func togglePause() {
        paused.toggle()
        defaults.set(paused, forKey: "paused")
        if paused {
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
        lastChange = board.changeCount
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func check() {
        guard !paused, board.changeCount != lastChange else { return }
        let change = board.changeCount
        lastChange = change
        denied = board.accessBehavior == .alwaysDeny
        guard !denied else { return }
        let source = NSWorkspace.shared.frontmostApplication?.localizedName
        let content = Self.read(board)
        // A system access prompt can run a nested event loop.
        guard !paused, board.changeCount == change else { return }
        library.add(content, source: source)
    }

    /// Password managers add this type to what they copy. See nspasteboard.org.
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    static func read(_ board: NSPasteboard) -> ClipContent {
        let concealed = board.types?.contains(Self.concealed) == true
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
