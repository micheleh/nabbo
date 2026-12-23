import AppKit
import CryptoKit
import NabboCore
import Testing
@testable import NabboUI

@Suite(.serialized) struct FirstRunTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "nabbo-first-run-\(UUID())")
    let suite = "nabbo-test-\(UUID())"

    private func cleanUp() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func library() throws -> Library {
        try Library(store: Store(folder: folder, key: SymmetricKey(size: .bits256)), limit: 500)
    }

    @Test func controlBacktickIsTheDefaultUnlessCustomized() throws {
        defer { cleanUp() }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let shortcut = Shortcut.load(from: defaults)
        #expect(shortcut.keyCode == 50)
        #expect(shortcut.modifiers == .control)
        #expect(shortcut.display == "⌃`")
        let custom = Shortcut(keyCode: 9, modifiers: [.control, .command], label: "V")
        custom.save(to: defaults)
        #expect(Shortcut.load(from: defaults) == custom)
    }

    @Test func onlyNewUsersNeedConsent() throws {
        defer { cleanUp() }
        let defaults = try #require(UserDefaults(suiteName: suite))
        #expect(AppDelegate.needsWelcome(hasHistory: false, defaults: defaults))
        #expect(!AppDelegate.needsWelcome(hasHistory: true, defaults: defaults))
        defaults.set(true, forKey: "didStart")
        #expect(!AppDelegate.needsWelcome(hasHistory: false, defaults: defaults))
    }

    @Test func aFirstCopyCanBeChosenImmediately() async throws {
        defer { cleanUp() }
        let library = try library()
        let model = PopupModel(library: library)
        model.open()
        let panel = PopupPanel(content: PopupView(model: model))
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(350))
        library.add(ClipContent(text: "first"), source: nil)
        try await Task.sleep(for: .milliseconds(350))
        #expect(model.selected?.text == "first")
        library.finish()
    }

    @Test func openingChecksForAPendingCopyButIgnoresNabbosOwnWrites() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally(); cleanUp() }
        let library = try library()
        defer { library.finish() }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let clipboard = Clipboard(library: library, board: board, defaults: defaults)
        let model = PopupModel(library: library, clipboard: clipboard)
        library.add(ClipContent(text: "earlier"), source: nil)
        model.open()
        model.query = "earlier"
        model.closed()
        Clipboard.write(ClipContent(text: "just copied"), to: board, plain: false)
        model.open()
        #expect(model.selected?.text == "just copied" && model.query.isEmpty)

        model.query = "earlier"
        let selected = try #require(model.selected)
        #expect(clipboard.copy(selected, plain: false))
        model.closed()
        model.open()
        #expect(model.query == "earlier" && model.selection == selected.id)
        #expect(library.history.newestRecent?.text == "just copied")
    }

    @Test func pauseSkipsChangesEvenAcrossRestarts() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally(); cleanUp() }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let library = try library()
        func put(_ text: String) { Clipboard.write(ClipContent(text: text), to: board, plain: false) }
        let clipboard = Clipboard(library: library, board: board, defaults: defaults)
        put("before starting")
        clipboard.start()
        clipboard.check()
        #expect(library.history.clips.isEmpty)
        put("first")
        clipboard.check()
        clipboard.togglePause()
        clipboard.copyOnly = true
        put("during pause")
        clipboard.check()
        let next = Clipboard(library: library, board: board, defaults: defaults)
        next.start()
        #expect(next.paused && next.copyOnly && !next.willPaste)
        put("still paused")
        next.togglePause()
        next.check()
        put("second")
        next.check()
        #expect(library.history.clips.map(\.text) == ["second", "first"])
        next.togglePause()
        library.finish()
    }

    @Test func concealedCopiesStayConcealedAndMissingImagesLeaveClipboardAlone() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally(); cleanUp() }
        let library = try library()
        let clipboard = Clipboard(library: library, board: board)
        library.add(ClipContent(text: "hidden", concealed: true), source: nil)
        #expect(clipboard.copy(library.history.clips[0], plain: true))
        #expect(Clipboard.read(board).concealed)
        let missing = Clip(content: ClipContent(png: Data([1])))
        #expect(!clipboard.copy(missing, plain: false))
        #expect(Clipboard.read(board).text == "hidden")
        library.finish()
    }

    @Test func clearingCommitsAndDiscardsUndoWithoutLosingProtectedPayloads() throws {
        defer { cleanUp() }
        let library = try library()
        for value in ["pinned", "tagged", "ordinary", "deleted"] {
            library.add(ClipContent(text: value, html: Data(value.utf8)), source: nil)
        }
        let before = library.history.clips
        library.change {
            $0.setPinned(true, id: before[3].id)
            $0.setTags(["keep"], id: before[2].id)
        }
        library.delete(before[0].id)
        try library.clearHistory(includingProtected: false)
        #expect(library.undoDelete() == nil)
        #expect(library.history.clips.map(\.text) == ["pinned", "tagged"])
        #expect(before.map { library.store.hasPayload($0.id) } == [false, false, true, true])
        #expect(try library.store.load() == library.history.clips)
        try library.clearHistory(includingProtected: true)
        #expect(before.allSatisfy { !library.store.hasPayload($0.id) })
        #expect(try library.store.load().isEmpty)
    }

    @Test func failedCommitKeepsClipsAndUndo() throws {
        defer { cleanUp() }
        let library = try library()
        library.add(ClipContent(png: Data([1])), source: nil)
        library.add(ClipContent(png: Data([2])), source: nil)
        let clips = library.history.clips
        library.delete(clips[0].id)
        try FileManager.default.createDirectory(at: folder.appending(path: "index.nabbo"), withIntermediateDirectories: false)
        #expect(throws: (any Error).self) { try library.clearHistory(includingProtected: true) }
        #expect(library.history.clips == [clips[1]])
        #expect(library.undoDelete() == clips[0].id)
        #expect(clips.allSatisfy { library.store.hasPayload($0.id) })
        library.finish()
    }

    /// Stand-in for the CopyQ executable. No real clipboard or CopyQ history is read.
    private func makeCopyQ(failSecondTab: Bool = false) throws -> URL {
        let app = folder.appending(path: "CopyQ.app")
        let bin = app.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let tool = bin.appending(path: "CopyQ")
        for start in stride(from: 0, to: 501, by: 25) {
            let rows = (start..<min(start + 25, 501)).map {
                ["text/plain": Data("item \($0)".utf8).base64EncodedString(), "text/html": "YQ=="]
            }
            try JSONEncoder().encode(rows).write(to: bin.appending(path: "\(start).json"))
        }
        let script = #"""
        #!/bin/sh
        case "$2" in
          *'var names=tab()'*) echo '[{"name":"QQ==","count":501},{"name":"Qg==","count":3}]' ;;
          *'fromBase64("QQ==")'*)
            start=$(echo "$2" | sed -n 's/.*for (var r=\([0-9]*\);.*/\1/p')
            cat "$(dirname "$0")/$start.json" ;;
          *'fromBase64("Qg==")'*)
            \#(failSecondTab ? "exit 1" : "")
            echo '[{"text/plain":"cGlu","application/x-copyq-item-pinned":"","application/x-copyq-tags":"YSxi"},{"text/plain":"cGlu","application/x-copyq-tags":"Yw=="},{}]' ;;
          *) exit 1 ;;
        esac
        """#
        try script.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path())
        return app
    }

    @Test func importAllExpandsTheLimitAndIsRepeatable() async throws {
        defer { cleanUp() }
        let library = try library()
        library.add(ClipContent(text: "already here"), source: nil)
        let defaults = try #require(UserDefaults(suiteName: suite))
        let app = try makeCopyQ()
        let result = try await library.importFromCopyQ(app: app, defaults: defaults) { _, _ in }
        #expect(result.contains("1 duplicate merged") && result.contains("1 couldn't be read"))
        #expect(library.history.limit == 502 && defaults.integer(forKey: "limit") == 502)
        let clips = library.history.clips
        try #require(clips.count == 503)
        #expect(clips[0].pinned && clips[0].tags == ["a", "b", "c"])
        #expect(clips[1].text == "already here")
        #expect(clips[2].text == "item 0" && clips.last?.text == "item 500")
        #expect(library.content(of: clips[502]).html == Data("a".utf8))
        _ = try await library.importFromCopyQ(app: app, defaults: defaults) { _, _ in }
        #expect(library.history.clips == clips)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "payloads").path()).count == 501)
        #expect(try library.store.load() == clips)
    }

    @Test func brokenImportRemovesStagedPayloads() async throws {
        defer { cleanUp() }
        let library = try library()
        let app = try makeCopyQ(failSecondTab: true)
        do {
            _ = try await library.importFromCopyQ(app: app) { _, _ in }
            Issue.record("Expected a failed import")
        } catch is CopyQImport.Failure {}
        #expect(library.history.clips.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "payloads").path()).isEmpty)
    }
}
