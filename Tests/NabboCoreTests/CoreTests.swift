import CryptoKit
import Foundation
import Testing
@testable import NabboCore

private func clip(_ text: String, tags: [String] = [], pinned: Bool = false) -> Clip {
    Clip(content: ClipContent(text: text), tags: tags, pinned: pinned)
}
private extension History {
    var texts: [String] { clips.map(\.text) }
    func id(_ text: String) -> UUID { clips.first { $0.text == text }!.id }
}

@Test func newClipsGoBelowPinnedOnes() {
    var h = History(clips: [clip("a"), clip("P", pinned: true)])
    h.add(clip("b"))
    #expect(h.texts == ["P", "b", "a"])
}

@Test func copyingAgainMovesUpAndKeepsTags() {
    var h = History(clips: [clip("a"), clip("b", tags: ["x"]), clip("P", pinned: true)])
    #expect(h.add(clip("b")) == false)
    #expect(h.texts == ["P", "b", "a"])
    #expect(h.clips[1].tags == ["x"])
    h.add(clip("P"))
    #expect(h.texts == ["P", "b", "a"])
}

@Test func limitSparesPinnedAndTagged() {
    #expect(History().limit == 500)
    var h = History(clips: [clip("P", pinned: true), clip("a"), clip("T", tags: ["x"]), clip("b"), clip("c")], limit: 2)
    h.add(clip("new"))
    #expect(h.texts == ["P", "new", "a", "T"])
    h.setLimit(1)
    #expect(h.texts == ["P", "new", "T"])
}

@Test func pinningAndUnpinning() {
    var h = History(clips: [clip("P", pinned: true), clip("a"), clip("b")])
    h.setPinned(true, id: h.id("b"))
    #expect(h.texts == ["P", "b", "a"])
    h.setPinned(false, id: h.id("P"))
    #expect(h.texts == ["b", "P", "a"])
}

@Test func movingStaysInsideItsGroup() {
    var h = History(clips: [clip("P", pinned: true), clip("Q", pinned: true), clip("a"), clip("b"), clip("c")])
    h.move(h.id("a"), toPlaceOf: h.id("c"))
    #expect(h.texts == ["P", "Q", "b", "c", "a"])
    h.move(h.id("a"), toPlaceOf: h.id("b"))
    h.move(h.id("Q"), toPlaceOf: h.id("P"))
    #expect(h.texts == ["Q", "P", "a", "b", "c"])
    h.move(h.id("a"), toPlaceOf: h.id("P"))
    #expect(h.texts == ["Q", "P", "a", "b", "c"])
}

@Test func severalTagsPerClip() {
    var h = History(clips: [clip("a")])
    h.setTags([" one ", "two", "ONE", "", "three words"], id: h.id("a"))
    #expect(h.clips[0].tags == ["one", "two", "three words"])
    #expect(h.search("#tw").count == 1)
    #expect(h.search("#wo").isEmpty)
    #expect(h.search("three").count == 1)
}

@Test func hiddenValuesAreNotSearched() {
    var h = History(clips: [clip("secret", tags: ["key"])])
    h.setHidden(true, id: h.id("secret"))
    #expect(h.search("secret").isEmpty)
    #expect(h.search("#key").count == 1)
}

@Test func importKeepsOrderTagsAndPinsAndCanRunTwice() {
    let incoming = [clip("1"), clip("P1", tags: ["x", "y"], pinned: true), clip("2"), clip("P2", pinned: true), clip("1", tags: ["z"])]
    var h = History(clips: [clip("mine"), clip("2")])
    let r = h.merge(incoming)
    #expect(h.texts == ["P1", "P2", "mine", "2", "1"])
    #expect(h.clips[0].tags == ["x", "y"])
    #expect(h.clips.last!.tags == ["z"])
    #expect(r == .init(added: 3, merged: 2, overLimit: 0))
    let before = h
    #expect(h.merge(incoming).added == 0)
    #expect(h == before)
}

@Test func copyQRow() throws {
    func b(_ s: String) -> String { Data(s.utf8).base64EncodedString() }
    let item = try #require(CopyQImport.Row(formats: [
        "text/plain": b("שלום"), "text/html": b("<b>x</b>"),
        "application/x-copyq-tags": b("GCP API, Jenkins"), "application/x-copyq-item-pinned": ""]).item)
    #expect(item.clip.text == "שלום")
    #expect(item.clip.tags == ["GCP API", "Jenkins"])
    #expect(item.clip.pinned)
    #expect(item.content.html == Data("<b>x</b>".utf8))
    #expect(CopyQImport.Row(formats: ["application/x-copyq-tags": b("x")]).item == nil)
}

@Test func kinds() {
    #expect(clip("#1D9E75").kind == .color)
    #expect(clip("https://example.com/a?b=c").kind == .link)
    #expect(clip("see https://example.com").kind == .text)
    #expect(clip("if x {\n  y();\n}").kind == .code)
    #expect(clip("Hello\nthere").kind == .text)
    #expect(ClipContent(png: Data([1])).kind == .image)
}

@Test func storeIsEncryptedAndRefusesTheWrongKey() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "nabbo-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try Store(folder: folder, key: SymmetricKey(size: .bits256))
    #expect(try store.load().isEmpty)
    let content = ClipContent(text: "top secret", png: Data([1, 2, 3]))
    let saved = Clip(content: content, tags: ["a", "b"])
    try store.save([saved])
    try store.savePayload(content, id: saved.id)
    try store.savePayload(content, id: UUID())
    #expect(try store.load() == [saved])
    #expect(try store.loadPayload(saved.id) == content)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "payloads").path()).count == 1)
    #expect(try Data(contentsOf: folder.appending(path: "index.nabbo")).range(of: Data("top secret".utf8)) == nil)
    #expect(throws: (any Error).self) { try Store(folder: folder, key: SymmetricKey(size: .bits256)).load() }
}
