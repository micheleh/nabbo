import CryptoKit
import Foundation

/// One saved clip. Images and rich text live in a separate payload file.
public struct Clip: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case text, link, code, color, image, file }

    public let id: UUID
    public var kind: Kind
    public var text: String
    public var files: [String]
    public var tags: [String]
    public var pinned: Bool
    /// The value is masked in the list until it's revealed.
    public private(set) var hidden: Bool
    /// Whether the user hid or showed the value themself. Missing in older histories, where
    /// a shown clip could be either, so those are checked.
    private var userDecided: Bool?
    public var source: String?
    /// Identifies equal content, so copying something again doesn't duplicate it.
    public var fingerprint: String

    public init(content: ClipContent, tags: [String] = [], pinned: Bool = false, source: String? = nil) {
        id = UUID()
        text = content.text ?? ""
        files = content.files
        self.tags = Self.cleanTags(tags)
        self.pinned = pinned
        hidden = content.concealed || Secret.isLikely(text)
        self.source = source
        kind = content.kind
        fingerprint = content.fingerprint
    }

    /// The user's own choice, which nothing changes later.
    mutating func setHidden(_ hidden: Bool) {
        self.hidden = hidden
        userDecided = true
    }

    /// Masks the value unless the user decided otherwise.
    mutating func maskIfUndecided() {
        if userDecided != true { hidden = true }
    }

    /// Takes over whether a newer copy of the same content is hidden. The user's latest choice wins.
    mutating func mergeHidden(from copy: Clip) {
        if copy.userDecided == true { setHidden(copy.hidden) } else if copy.hidden { maskIfUndecided() }
    }

    /// Trims tags and drops empty and repeated ones, ignoring case.
    public static func cleanTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}

/// What was copied, in every format Nabbo keeps.
public struct ClipContent: Codable, Equatable, Sendable {
    public var text: String?
    public var html: Data?
    public var rtf: Data?
    public var png: Data?
    public var files: [String]
    /// The app it was copied from marked it as a secret. Only the clip remembers this.
    public var concealed = false

    private enum CodingKeys: CodingKey { case text, html, rtf, png, files }

    public init(text: String? = nil, html: Data? = nil, rtf: Data? = nil, png: Data? = nil, files: [String] = [],
                concealed: Bool = false) {
        self.text = text; self.html = html; self.rtf = rtf; self.png = png; self.files = files; self.concealed = concealed
    }

    public var isEmpty: Bool { (text ?? "").isEmpty && png == nil && files.isEmpty }
    /// Plain text and file paths are already in the index.
    public var needsPayload: Bool { html != nil || rtf != nil || png != nil }

    public var kind: Clip.Kind {
        if !files.isEmpty { return .file }
        guard let text, !text.isEmpty else { return .image }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.wholeMatch(of: /#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})/) != nil { return .color }
        if trimmed.wholeMatch(of: /https?:\/\/\S+/) != nil { return .link }
        let lines = trimmed.split(separator: "\n").prefix(50)
        let codeLines = lines.filter { line in
            let end = line.trimmingCharacters(in: .whitespaces).last
            return line.hasPrefix("  ") || line.hasPrefix("\t") || end.map { "{};)".contains($0) } == true
        }
        return lines.count > 1 && codeLines.count * 2 >= lines.count ? .code : .text
    }

    public var fingerprint: String {
        var hash = SHA256()
        if !files.isEmpty {
            hash.update(data: Data(("files\0" + files.joined(separator: "\0")).utf8))
        } else if let text, !text.isEmpty {
            hash.update(data: Data(("text\0" + text).utf8))
        } else {
            hash.update(data: Data("png\0".utf8) + (png ?? Data()))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
