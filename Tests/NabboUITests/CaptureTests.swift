import AppKit
import CryptoKit
@testable import NabboCore
import Synchronization
import Testing
@testable import NabboUI

private nonisolated final class PromisedText: NSObject, NSPasteboardItemDataProvider {
    let requested = Mutex(false)

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        requested.withLock { $0 = true }
        item.setString("promised value", forType: type)
    }
}

@Suite(.serialized) final class CaptureTests {
    let board = NSPasteboard.withUniqueName()
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = UUID().uuidString
    let defaults: UserDefaults
    let store: Store
    var source: String?
    var access: NSPasteboard.AccessBehavior = .alwaysAllow

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        store = try Store(folder: folder, key: SymmetricKey(size: .bits256))
    }

    isolated deinit {
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func clipboard(_ library: Library) -> Clipboard {
        Clipboard(library: library, board: board, defaults: defaults, access: { self.access },
                  sourceApp: { (self.source, nil) })
    }

    @Test func defaultSkipsWholeCopyBeforeReadingAnyPayload() throws {
        let library = try Library(store: store, limit: 10)
        let recorder = clipboard(library)
        #expect(!recorder.allowSavingPasswords)
        let provider = PromisedText()
        let text = NSPasteboardItem(), marked = NSPasteboardItem()
        text.setDataProvider(provider, forTypes: [.string])
        marked.setString("second", forType: .string)
        marked.setData(Data(), forType: Clipboard.concealed)
        board.clearContents()
        try #require(board.writeObjects([text, marked]))
        recorder.check()
        #expect(!provider.requested.withLock { $0 })
        for content in [ClipContent(text: "marked", html: Data([1]), concealed: true),
                        ClipContent(png: Data([0x89, 0x50, 0x4e, 0x47]), concealed: true)] {
            try #require(Clipboard.write(content, to: board, plain: false))
            recorder.check()
        }
        #expect(library.lastCopy == nil && library.history.clips.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "payloads").path()).isEmpty)
        Clipboard.write(ClipContent(text: "ordinary"), to: board, plain: false)
        recorder.check()
        #expect(library.finish())
        let reopened = try Library(store: store, limit: 10)
        #expect(reopened.history.clips.map(\.text) == ["ordinary"])
        #expect(reopened.history.search("marked").isEmpty)
    }

    @Test func managerExclusionAndOverrideAreIndependentOfSourceNames() throws {
        let library = try Library(store: store, limit: 10)
        let recorder = clipboard(library)
        let managers = ["com.apple.Passwords", "com.apple.Passwords.MenuBarExtra", "com.1password.1password",
                        "com.bitwarden.desktop", "org.keepassxc.keepassxc"]
        for id in managers {
            source = id
            Clipboard.write(ClipContent(text: "skip " + id), to: board, plain: false)
            recorder.check()
        }
        #expect(library.history.clips.isEmpty)
        source = "com.example.Passwords"
        Clipboard.write(ClipContent(text: "ordinary"), to: board, plain: false)
        recorder.check()
        Clipboard.write(ClipContent(text: "before toggle", concealed: true), to: board, plain: false)
        recorder.allowSavingPasswords = true
        recorder.check()
        #expect(library.history.clips.map(\.text) == ["ordinary"])
        source = "com.bitwarden.desktop"
        Clipboard.write(ClipContent(text: "unmarked"), to: board, plain: false)
        recorder.check()
        source = nil
        Clipboard.write(ClipContent(text: "marked", concealed: true), to: board, plain: false)
        recorder.check()
        #expect(library.finish())
        let reopened = try Library(store: store, limit: 10)
        #expect(clipboard(reopened).allowSavingPasswords)
        #expect(reopened.history.clips.map(\.text) == ["marked", "unmarked", "ordinary"])
        #expect(reopened.history.clips.map(\.hidden) == [true, true, false])
        #expect(reopened.history.search("marked").isEmpty)
    }

    @Test func existingPasswordsSurviveUpgradeToggleRestartAndSkippedDuplicate() throws {
        let rich = ClipContent(text: "old password", html: Data([1, 2]), concealed: true)
        let pinned = Clip(content: rich, tags: ["work"], pinned: true)
        var visible = Clip(content: ClipContent(text: "explicitly shown", concealed: true))
        visible.setHidden(false)
        let original = [pinned, Clip(content: ClipContent(text: "untagged", concealed: true)), visible]
        try store.savePayload(rich, id: pinned.id)
        try store.save(original)
        let index = folder.appending(path: "index.nabbo")
        let bytes = try Data(contentsOf: index)
        for enabled in [false, true, false, false] {
            let library = try Library(store: store, limit: 10)
            let recorder = clipboard(library)
            recorder.allowSavingPasswords = enabled
            if !enabled {
                Clipboard.write(ClipContent(text: visible.text, concealed: true), to: board, plain: false)
                recorder.check()
            }
            #expect(library.history.clips == original)
            let model = PopupModel(library: library, clipboard: recorder)
            model.toggleReveal(pinned)
            #expect(model.revealed.contains(pinned.id))
            #expect(recorder.copy(pinned, plain: false))
            #expect(Clipboard.read(board) == rich)
            recorder.check()
            #expect(library.finish())
            #expect(try Data(contentsOf: index) == bytes)
            #expect(try store.load() == original)
        }
        #expect(!clipboard(try Library(store: store, limit: 10)).allowSavingPasswords)
    }

    @Test func revocationDuringReadAndReauthorizationBeforePopupDiscardOldCopies() throws {
        let library = try Library(store: store, limit: 10)
        let provider = PromisedText()
        var restored = false
        let recorder = Clipboard(library: library, board: board, defaults: defaults, access: {
            provider.requested.withLock { $0 } && !restored ? .alwaysDeny : .alwaysAllow
        }, sourceApp: { ("com.apple.Passwords", nil) })
        recorder.allowSavingPasswords = true
        let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.string])
        board.clearContents()
        try #require(board.writeObjects([item]))
        recorder.check()
        #expect(recorder.denied && library.history.clips.isEmpty)
        Clipboard.write(ClipContent(text: "denied"), to: board, plain: false)
        restored = true
        recorder.refreshAccess()
        PopupModel(library: library, clipboard: recorder).open()
        #expect(!recorder.denied && library.history.clips.isEmpty)
        Clipboard.write(ClipContent(text: "new"), to: board, plain: false)
        recorder.check()
        #expect(library.finish())
        #expect(try store.load().map(\.text) == ["new"])
    }
}
