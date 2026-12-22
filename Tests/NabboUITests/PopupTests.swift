import AppKit
import CryptoKit
import NabboCore
import Testing
@testable import NabboUI

@Suite(.serialized) struct PopupTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "nabbo-ui-\(UUID().uuidString)")

    private func model(_ clips: [(String, Bool)]) throws -> PopupModel {
        let library = try Library(store: Store(folder: folder, key: SymmetricKey(size: .bits256)), limit: 500)
        library.change { h in _ = h.merge(clips.map { Clip(content: ClipContent(text: $0.0), pinned: $0.1) }) }
        let model = PopupModel(library: library)
        model.open()
        return model
    }

    @discardableResult
    private func press(_ model: PopupModel, _ code: Int, _ flags: NSEvent.ModifierFlags = []) -> Bool {
        model.handle(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                      context: nil, characters: "x", charactersIgnoringModifiers: "x", isARepeat: false,
                                      keyCode: UInt16(code))!)
    }

    @Test func keys() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([("P", true), ("Q", true), ("a", false), ("b", false)])
        var pasted: [String] = []
        m.paste = { pasted.append($0.text + ($1 ? " plain" : "")) }
        #expect(m.selected?.text == "a")
        press(m, 36); press(m, 36, .shift); press(m, 18, .command); press(m, 21, .command)
        #expect(pasted == ["a", "a plain", "P", "b"])
        press(m, 125, .option)
        #expect(m.clips.map(\.text) == ["P", "Q", "b", "a"])
        press(m, 126); press(m, 126); press(m, 126, .option)
        #expect(m.clips.map(\.text) == ["Q", "P", "b", "a"])
        #expect(m.selected?.text == "Q")
        press(m, 35, .command)
        #expect(m.clips.map(\.text) == ["P", "Q", "b", "a"])
        #expect(m.selected?.pinned == false)
        press(m, 51, .command)
        #expect(m.clips.map(\.text) == ["P", "b", "a"])
        #expect(m.selected?.text == "b")
        #expect(press(m, 0) == false)
    }

    @Test func tagEditing() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let m = try model([("a", false)])
        press(m, 17, .command)
        #expect(m.editingTags)
        m.newTag = "one, two"
        press(m, 36)
        m.newTag = "three"
        press(m, 36); press(m, 51); press(m, 36)
        #expect(m.selected?.tags == ["one", "two"])
        #expect(!m.editingTags)
    }

    @Test func clipboardRoundTrip() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let board = NSPasteboard(name: .init("nabbo-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let rich = ClipContent(text: "hi", html: Data("<b>hi</b>".utf8), rtf: Data("{\\rtf1 hi}".utf8))
        Clipboard.write(rich, to: board, plain: false)
        #expect(Clipboard.read(board) == rich)
        Clipboard.write(rich, to: board, plain: true)
        #expect(Clipboard.read(board) == ClipContent(text: "hi"))
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let image = ClipContent(png: bitmap.representation(using: .png, properties: [:]))
        Clipboard.write(image, to: board, plain: false)
        #expect(Clipboard.read(board) == image)
        let files = ClipContent(files: ["/Applications/Safari.app", "/tmp/a b.txt"])
        Clipboard.write(files, to: board, plain: false)
        #expect(Clipboard.read(board).files.count == 2)
        #expect(Clipboard.read(board).files.last == "/tmp/a b.txt")
    }

    @Test func imagesSurviveARestart() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder, key: SymmetricKey(size: .bits256))
        let library = try Library(store: store, limit: 1)
        library.add(ClipContent(png: Data([1, 2])), source: nil)
        library.saveNow()
        let again = try Library(store: store, limit: 1)
        #expect(again.content(of: again.history.clips[0]).png == Data([1, 2]))
        again.add(ClipContent(text: "newer"), source: nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "payloads").path()).isEmpty)
    }
}
