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

/// Made-up keys: the right shape, with a value that can't be mistaken for a live one.
private let fakeKeys = [
    "AKIA" + "EXAMPLEEXAMPLE00", "ghp_" + String(repeating: "EXAMPLE00", count: 4), "github_pat_" + String(repeating: "EXAMPLE_", count: 5),
    "glpat-" + "EXAMPLE-EXAMPLE-0000", "xoxb-" + "000000000000-EXAMPLE", "sk-" + "example-0000-EXAMPLE-EXAMPLE", "sk_test_" + "EXAMPLEEXAMPLE0000",
    "AIza" + String(repeating: "EXAMPLE", count: 5), "npm_" + String(repeating: "EXAMPLE00", count: 4), "hf_" + String(repeating: "EXAMPLE", count: 5),
    "SG." + "EXAMPLEEXAMPLE00." + "EXAMPLEEXAMPLE00", "eyJ" + "EXAMPLEEXAMPLE." + "eyJ" + "EXAMPLEEXAMPLE.EXAMPLE",
    "https://hooks.slack.com/services/" + "T000/B000/EXAMPLE",
    "11" + String(repeating: "e0", count: 16),
]

@Test(arguments: fakeKeys + [
    "-----BEGIN OPENSSH PRIVATE KEY-----\nEXAMPLE\n-----END OPENSSH PRIVATE KEY-----", "-----BEGIN PRIVATE KEY-----\nEXAMPLE",
    "postgres://user:example@db.example.com/app", "https://example.com/file?id=1&access_token=EXAMPLE0000",
    // Nothing known about these except that they look generated.
    "e4XaM7pLe9Fk2Ab8Qz3T", "API_KEY=e4XaM7pLe9Fk2Ab8Qz3T", "e4XaM7pLe9Fk2Ab8Qz3T/x+E1xAmPl3==", "fAk3#pA5s!w0Rd",
    // Shorter passwords, and ones with longer runs of one sort.
    "QX4M#*BTzkRN", "D7$KWPmz@h", "MyFakeKey!x123",
]) func likelySecrets(_ text: String) {
    #expect(Secret.isLikely(text))
    #expect(clip(text).hidden)
    #expect(Secret.isLikely("  \(text)\n"))
}

@Test(arguments: fakeKeys) func knownKeysAreFoundInsideOtherText(_ key: String) {
    #expect(Secret.isLikely("curl -H 'Authorization: Bearer \(key)' https://example.com"))
    #expect(Secret.isLikely("{\"token\":\"\(key)\"}"))
}

@Test(arguments: [
    "", "hello", "Meeting moved to Thursday at 14:00, room 3.", "שלום, הפגישה נדחתה", "antidisestablishmentarianism",
    "https://example.com/a?b=c", "https://docs.example.com/d/1aB2cD3eF4gH5iJ6kL7mN8oP9/edit?tab=t.0#heading=h.1", "http://localhost:8080/@user",
    "https://example.com/search?token=", "user@example.com", "git@github.com:example/nabbo.git",
    "/Users/me/Library/Developer/Xcode/DerivedData/Nabbo-a1b2c3d4e5f6g7h8/Build", "~/Projects/nabbo", "Sources/NabboCore/Clip.swift",
    "C:\\Users\\me\\file1", "IMG_20240101_123456.jpg", "e4XaM7pLe9Fk2Ab8Qz3T.png",
    "6F9619FF-8B86-D011-B42D-00C04FC964FF", "6f9619ff8b86d011b42d00c04fc964ff",
    // Hashes that start like a Jenkins token, but are shorter or longer.
    "11" + String(repeating: "e0", count: 15), "11" + String(repeating: "e0", count: 19), "11" + String(repeating: "e0", count: 31),
    "4510b0b", "da39a3ee5e6b4b0d3255bfef95601890afd80709", "sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    "README.md#L10", "Page1.html?x=1", "Search1?q=Ab", "React@18.2.0", "Logo@2x", "AppIcon1@2x", "Jo1@Example.online", "CUnsignedInt32*",
    "Issue#123", "Meeting@10am", "#1D9e75aF", "#1D9E75", "#1D9E75FF", "0xDEADBEEF12345678", "applicationDidFinishLaunchingWithOptions", "convertUTF8ToBase64String",
    "NSPasteboardTypeString2", "kVK_ANSI_KeypadEnter", "com.apple.developer.icloud-container-identifiers", "ubuntu-24-04-lts-x86-64",
    "sk-toggleable__label-arrow-active", "GB29NWBK60161331926819", "+972-50-000-0000", "4111111111111111", "2026-12-22T17:09:00Z",
    "func f(a: Int) {\n    return a + 1;\n}", "The password is on the note", "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXAMPLE me@example",
    "-----BEGIN PUBLIC KEY-----\nEXAMPLE", "-----BEGIN CERTIFICATE-----\nEXAMPLE",
]) func ordinaryTextIsNotASecret(_ text: String) {
    #expect(!Secret.isLikely(text))
}

@Test func theUsersChoiceToShowOrHideWins() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "nabbo-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try Store(folder: folder, key: SymmetricKey(size: .bits256))
    let key = fakeKeys[0]
    var h = History(clips: [clip(key), clip("plain")])
    #expect(h.clips.map(\.hidden) == [true, false])
    #expect(h.search(key).isEmpty)
    h.setHidden(false, id: h.id(key))
    h.setHidden(true, id: h.id("plain"))
    try store.save(h.clips)
    h = History(clips: try store.load())
    h.add(clip(key))
    h.add(Clip(content: ClipContent(text: key, concealed: true)))
    h.add(clip("plain"))
    _ = h.merge([clip(key), clip("plain")])
    #expect(h.clips.first { $0.text == key }?.hidden == false)
    #expect(h.clips.first { $0.text == "plain" }?.hidden == true)
}

@Test func concealedClipsAreMasked() {
    let concealed = Clip(content: ClipContent(text: "correct horse", concealed: true))
    #expect(concealed.hidden)
    // Also when the same text was copied from somewhere else first, or is imported.
    var h = History(clips: [clip("correct horse")])
    #expect(h.add(concealed) == false)
    #expect(h.clips[0].hidden)
    h = History(clips: [clip("correct horse")])
    #expect(h.merge([concealed]).merged == 1)
    #expect(h.clips[0].hidden)
}

/// What the first version of Nabbo saved, before it knew who hid a clip.
@Test func olderHistoriesOpenAndAreChecked() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "nabbo-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    func old(_ text: String, hidden: Bool) -> String {
        """
        {"id":"\(UUID().uuidString)","kind":"text","text":"\(text)","files":[],"tags":["t"],"pinned":false,\
        "hidden":\(hidden),"source":"Safari","fingerprint":"\(ClipContent(text: text).fingerprint)"}
        """
    }
    let key = SymmetricKey(size: .bits256)
    let store = try Store(folder: folder, key: key)
    let json = "[" + [old("plain", hidden: false), old("mine", hidden: true), old(fakeKeys[0], hidden: false)].joined(separator: ",") + "]"
    try AES.GCM.seal(Data(json.utf8), using: key).combined!.write(to: folder.appending(path: "index.nabbo"))
    let clips = try store.load()
    #expect(clips.map(\.text) == ["plain", "mine", fakeKeys[0]])
    #expect(clips.map(\.hidden) == [false, true, true])
    #expect(clips[0].tags == ["t"] && clips[0].source == "Safari")

    // Saved images and rich text too.
    struct OldContent: Encodable { var text = "hi", html = Data("<b>hi</b>".utf8), files: [String] = [] }
    let content = try PropertyListDecoder().decode(ClipContent.self, from: PropertyListEncoder().encode(OldContent()))
    #expect(content == ClipContent(text: "hi", html: Data("<b>hi</b>".utf8)))
}

@Test func restoringPutsAClipBackInItsPlace() {
    let start = History(clips: [clip("P", pinned: true), clip("Q", tags: ["x"], pinned: true), clip("a"), clip("b"), clip("c"), clip("d")])
    let order = start.clips.map(\.id)
    for deleted in start.clips {
        var h = start
        h.delete(deleted.id)
        h.restore(deleted, order: order)
        #expect(h == start)
        h.restore(deleted, order: order)
        #expect(h == start)
    }
    func restored(_ text: String, after change: (inout History) -> Void) -> [String] {
        var h = start
        h.delete(h.id(text))
        change(&h)
        h.restore(start.clips.first { $0.text == text }!, order: order)
        return h.texts
    }
    // Newer clips stay on top.
    #expect(restored("a") { $0.add(clip("new")) } == ["P", "Q", "new", "a", "b", "c", "d"])
    #expect(restored("b") { $0.add(clip("new")) } == ["P", "Q", "new", "a", "b", "c", "d"])
    // A neighbour that moved away doesn't take it along.
    #expect(restored("c") { $0.add(clip("b")) } == ["P", "Q", "b", "a", "c", "d"])
    // Neighbours are gone, or in the other group.
    #expect(restored("c") { h in h.delete(h.id("b")); h.setPinned(true, id: h.id("d")) } == ["P", "Q", "d", "a", "c"])
    #expect(restored("P") { h in h.setPinned(false, id: h.id("Q")) } == ["P", "Q", "a", "b", "c", "d"])
    #expect(restored("b") { h in for c in h.clips { h.delete(c.id) } } == ["b"])
}

@Test func restoringKeepsTheChoiceToShowOrHide() {
    let key = fakeKeys[0]
    /// Deletes a clip, copies it again and restores it, with a choice made before or after that.
    func restored(_ text: String, before: Bool? = nil, after: Bool? = nil) -> Bool {
        var h = History(clips: [clip(text)])
        if let before { h.setHidden(before, id: h.id(text)) }
        let old = h.clips[0]
        h.delete(old.id)
        h.add(clip(text))
        if let after { h.setHidden(after, id: h.id(text)) }
        h.restore(old, order: [old.id])
        let hidden = h.clips[0].hidden
        // A choice outlasts copying it again as a secret.
        h.add(Clip(content: ClipContent(text: text, concealed: true)))
        #expect(h.clips.count == 1 && h.clips[0].hidden == (before == nil && after == nil ? true : hidden))
        return hidden
    }
    #expect(restored(key))
    #expect(!restored(key, before: false))
    #expect(!restored(key, after: false))
    #expect(!restored(key, before: true, after: false))
    #expect(!restored("plain"))
    #expect(restored("plain", before: true))
    #expect(restored("plain", before: false, after: true))
}

@Test func restoringDoesNotDuplicateOrTrim() {
    var old = clip("a", tags: ["x"])
    old.setHidden(true)
    let start = History(clips: [clip("P", pinned: true), clip("b"), old], limit: 2)
    let order = start.clips.map(\.id)
    // Copied again since: one clip, with its old identity and tags, where the copy is.
    var h = start
    h.delete(old.id)
    h.add(clip("a"))
    h.setTags(["y"], id: h.id("a"))
    h.restore(old, order: order)
    #expect(h.texts == ["P", "a", "b"])
    #expect(h.clips[1].id == old.id && h.clips[1].tags == ["x", "y"] && h.clips[1].hidden)
    // A pinned clip goes back to its pinned place.
    h = start
    h.delete(h.id("P"))
    h.add(clip("P"))
    h.restore(start.clips[0], order: order)
    #expect(h.clips == start.clips)
    // Over the limit, nothing is dropped to make room.
    h = History(clips: [clip("1"), clip("2")], limit: 2)
    let two = h.clips[1], before = h.clips.map(\.id)
    h.delete(two.id)
    h.add(clip("3"))
    h.restore(two, order: before)
    #expect(h.texts == ["3", "1", "2"])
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
    #expect(!item.clip.hidden)
    #expect(try #require(CopyQImport.Row(formats: ["text/plain": b(fakeKeys[0])]).item).clip.hidden)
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
