import AppKit
import Carbon.HIToolbox
import NabboCore

/// Watches the clipboard, and puts clips back on it.
public final class Clipboard {
    private let board = NSPasteboard.general
    private var lastChange: Int
    private var timer: Timer?
    private let library: Library

    public init(library: Library) {
        self.library = library
        lastChange = board.changeCount
    }

    public func start() {
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func check() {
        guard board.changeCount != lastChange else { return }
        lastChange = board.changeCount
        library.add(Self.read(board), source: NSWorkspace.shared.frontmostApplication?.localizedName)
    }

    static func read(_ board: NSPasteboard) -> ClipContent {
        let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !files.isEmpty { return ClipContent(files: files.map { $0.path(percentEncoded: false) }) }
        let text = board.string(forType: .string)
        // Apps such as Excel add a picture of copied text. The text is what matters.
        let image = (text ?? "").isEmpty ? (board.data(forType: .png) ?? board.data(forType: .tiff)) : nil
        return ClipContent(text: text, html: board.data(forType: .html), rtf: board.data(forType: .rtf),
                           png: image.flatMap(pngData(from:)))
    }

    func copy(_ clip: Clip, plain: Bool) {
        Self.write(library.content(of: clip), to: board, plain: plain)
        lastChange = board.changeCount
        library.change { $0.add(clip) }
    }

    static func write(_ content: ClipContent, to board: NSPasteboard, plain: Bool) {
        board.clearContents()
        if !content.files.isEmpty, !plain {
            board.writeObjects(content.files.map { NSURL(fileURLWithPath: $0) })
            return
        }
        let item = NSPasteboardItem()
        let text = content.files.isEmpty ? content.text : content.files.joined(separator: "\n")
        if let text, !text.isEmpty { item.setString(text, forType: .string) }
        if !plain {
            if let html = content.html { item.setData(html, forType: .html) }
            if let rtf = content.rtf { item.setData(rtf, forType: .rtf) }
        }
        if let png = content.png { item.setData(png, forType: .png) }
        board.writeObjects([item])
    }

    static var mayPaste: Bool { AXIsProcessTrusted() }

    static func askToPaste() {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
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
