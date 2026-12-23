import CryptoKit
import Foundation
import NabboCore
import Testing

struct SecurityTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "nabbo-security-\(UUID())")
    private let key = SymmetricKey(size: .bits256)

    @Test func historyDirectoriesArePrivate() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        // Opening an existing history must also restore owner-only access.
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path())
        _ = try Store(folder: folder, key: key)
        for directory in [folder, folder.appending(path: "payloads")] {
            let attributes = try files.attributesOfItem(atPath: directory.path())
            #expect(attributes[.posixPermissions] as? Int == 0o700)
        }
    }

    @Test func attachmentsAreEncryptedSeparatelyFromTheIndex() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder, key: key)
        let html = Data("<b>private attachment</b>".utf8)
        let content = ClipContent(text: "note", html: html)
        let id = UUID()
        try store.savePayload(content, id: id)
        let data = try Data(contentsOf: folder.appending(path: "payloads/\(id)"))
        #expect(data.range(of: html) == nil)
        let other = try Store(folder: folder, key: SymmetricKey(size: .bits256))
        #expect(throws: CryptoKitError.authenticationFailure) { try other.loadPayload(id) }
        #expect(try store.loadPayload(id) == content)
    }

    @Test func damagedHistoryIsRejectedWithoutDiscardingData() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder, key: key)
        let content = ClipContent(png: Data([1, 2, 3]))
        let clip = Clip(content: content)
        try store.savePayload(content, id: clip.id)
        try store.save([clip])

        let index = folder.appending(path: "index.nabbo")
        let original = try Data(contentsOf: index)
        var damaged = original
        damaged[damaged.count - 1] ^= 1
        try damaged.write(to: index)
        #expect(throws: CryptoKitError.authenticationFailure) { try store.load() }
        #expect(try Data(contentsOf: index) == damaged)
        #expect(try store.loadPayload(clip.id) == content)

        try original.write(to: index)
        #expect(try store.load() == [clip])
        let payload = folder.appending(path: "payloads/\(clip.id)")
        var bytes = try Data(contentsOf: payload)
        bytes[bytes.count - 1] ^= 1
        try bytes.write(to: payload)
        #expect(throws: CryptoKitError.authenticationFailure) { try store.loadPayload(clip.id) }
    }

    @Test func hiddenFilePathsStayOutOfSearchAfterRestart() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder, key: key)
        let content = ClipContent(files: ["/private/example-budget.pdf"], concealed: true)
        let clip = Clip(content: content, tags: ["work"])
        try store.save([clip])
        var history = History(clips: try store.load())
        #expect(history.search("#work") == [clip])
        #expect(history.search("budget").isEmpty)
        #expect(history.search("#work budget").isEmpty)
        history.setHidden(false, id: clip.id)
        #expect(history.search("#work budget").map(\.id) == [clip.id])
    }

    @Test func updatesRequireTheSignedNabboFeedAndVerificationBeforeExtraction() throws {
        let template = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "App/Info.plist")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: template), format: nil)
        let info = try #require(plist as? [String: Any])
        #expect(info["SUFeedURL"] as? String == "https://github.com/micheleh/nabbo/releases/latest/download/appcast.xml")
        #expect(info["SURequireSignedFeed"] as? Bool == true)
        #expect(info["SURequireFeedBundleIdentifier"] as? Bool == true)
        #expect(info["SUVerifyUpdateBeforeExtraction"] as? Bool == true)
        let publicKey = try #require(info["SUPublicEDKey"] as? String)
        #expect(Data(base64Encoded: publicKey)?.count == 32)
    }
}
