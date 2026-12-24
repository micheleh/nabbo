import CryptoKit
import Foundation
import Security

/// Saves the history encrypted (AES-GCM): an index, plus one payload file per clip
/// that has an image or rich text.
public struct Store: Sendable {
    public let folder: URL
    private let key: SymmetricKey
    // Tests can fail an individual encrypted write without filling a real disk.
    var writeEncrypted: @Sendable (Data, URL) throws -> Void = { data, url in
        try data.write(to: url, options: .atomic)
    }
    private var index: URL { folder.appending(path: "index.nabbo") }
    private var payloads: URL { folder.appending(path: "payloads") }

    public static var defaultFolder: URL {
        URL.applicationSupportDirectory.appending(path: "Nabbo")
    }

    public init(folder: URL, key: SymmetricKey) throws {
        self.folder = folder
        self.key = key
        try FileManager.default.createDirectory(at: folder.appending(path: "payloads"), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700],
                                              ofItemAtPath: folder.path(percentEncoded: false))
    }

    public static func hasHistory(in folder: URL) -> Bool {
        // A permissions error must never authorize creating a replacement key or index.
        do {
            _ = try FileManager.default.attributesOfItem(atPath: folder.appending(path: "index.nabbo").path(percentEncoded: false))
            return true
        } catch CocoaError.fileReadNoSuchFile {
            return false
        } catch {
            return true
        }
    }

    /// Throws if a saved history can't be decrypted, so it's never replaced by an empty one.
    public func load() throws -> [Clip] {
        guard Self.hasHistory(in: folder) else { return [] }
        var clips = try JSONDecoder().decode([Clip].self, from: open(Data(contentsOf: index)))
        // Clips saved before Nabbo looked for secrets, or by a version that knew fewer.
        for i in clips.indices where !clips[i].hidden && Secret.isLikely(clips[i].text) { clips[i].maskIfUndecided() }
        removePayloads(except: Set(clips.map(\.id)))
        return clips
    }

    public func save(_ clips: [Clip]) throws {
        try write(JSONEncoder().encode(clips), to: index)
    }

    public func savePayload(_ content: ClipContent, id: UUID) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try write(encoder.encode(content), to: payload(id))
    }

    public func loadPayload(_ id: UUID) throws -> ClipContent {
        try PropertyListDecoder().decode(ClipContent.self, from: open(Data(contentsOf: payload(id))))
    }

    public func hasPayload(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: payload(id).path(percentEncoded: false))
    }

    public func deletePayload(_ id: UUID) { try? FileManager.default.removeItem(at: payload(id)) }

    private func payload(_ id: UUID) -> URL { payloads.appending(path: id.uuidString) }

    private func removePayloads(except ids: Set<UUID>) {
        let files = (try? FileManager.default.contentsOfDirectory(at: payloads, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            if let id = UUID(uuidString: file.lastPathComponent), !ids.contains(id) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        let sealed = try AES.GCM.seal(data, using: key).combined!
        try writeEncrypted(sealed, url)
    }

    private func open(_ data: Data) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
    }
}

/// The encryption key, kept in the login keychain.
public enum KeychainKey {
    public struct Failure: LocalizedError {
        let status: OSStatus
        public var errorDescription: String? {
            "Keychain: " + ((SecCopyErrorMessageString(status, nil) as String?) ?? "error \(status)")
        }
    }

    private static var base: [CFString: Any] { [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "Nabbo", kSecAttrAccount: "History encryption key",
    ] }

    /// Creates a key only when `mayCreate` is true: a new key can't open an old history.
    public static func load(mayCreate: Bool) throws -> SymmetricKey {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(base.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data, data.count == 32 { return SymmetricKey(data: data) }
        guard status == errSecItemNotFound, mayCreate else { throw Failure(status: status) }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let added = SecItemAdd(base.merging([kSecValueData: data]) { $1 } as CFDictionary, nil)
        guard added == errSecSuccess else { throw Failure(status: added) }
        return key
    }
}
