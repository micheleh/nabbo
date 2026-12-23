import Foundation

/// Guesses whether copied text is a credential, so its value starts out masked.
public enum Secret {
    /// The list never shows more of a clip than this, so nothing further in can leak.
    static let checkedLength = 5000

    public static func isLikely(_ text: String) -> Bool {
        let start = String(text.drop(while: \.isWhitespace).prefix(checkedLength))
        if matches(known, start) { return true }
        let token = start.trimmingCharacters(in: .whitespacesAndNewlines)
        return !token.contains(where: \.isWhitespace) && isRandom(token)
    }

    /// Formats that are credentials wherever they appear, even inside longer text.
    private static let known = pattern("(?<![A-Za-z0-9])(?:" + [
        "(?:AKIA|ASIA)[A-Z0-9]{16}",                                  // AWS
        "gh[pousr]_[A-Za-z0-9]{20,}", "github_pat_\\w{20,}",          // GitHub
        "glpat-[\\w-]{16,}",                                          // GitLab
        "xox[a-z]-[A-Za-z0-9-]{10,}", "xapp-[A-Za-z0-9-]{10,}",       // Slack
        "hooks\\.slack\\.com/services/\\w+/\\w+/\\w+",
        "sk-(?=[A-Za-z_-]*[0-9])[\\w-]{20,}",                         // OpenAI, Anthropic
        "[sr]k_(?:live|test)_[A-Za-z0-9]{16,}", "whsec_[\\w+/=]{16,}", // Stripe
        "AIza[\\w-]{35}", "ya29\\.[\\w-]{20,}", "GOCSPX-[\\w-]{20,}", // Google
        "npm_[A-Za-z0-9]{36}", "pypi-AgE[\\w-]{16,}",
        "SG\\.[\\w-]{16,}\\.[\\w-]{16,}",                             // SendGrid
        "hf_[A-Za-z0-9]{30,}",                                        // Hugging Face
        "eyJ[\\w-]{10,}\\.eyJ[\\w-]{10,}",                            // JSON Web Token
        "11[0-9a-f]{32}(?![A-Za-z0-9])",                              // Jenkins: two digits longer than an MD5
    ].joined(separator: "|") + ")"
        + "|-----BEGIN [A-Z0-9 ]*PRIVATE KEY"
        // Links that carry a password or a token.
        + "|://[^/\\s:@?#]*:[^/\\s@?#]+@"
        + "|(?i:[?&#](?:access_token|refresh_token|id_token|auth_token|token|api_?key|client_secret|secret|password|sig|signature|x-amz-signature)=[^&\\s#]{8,})")

    /// Whether a single word looks generated rather than written. Judged by how often it
    /// switches between capitals, small letters and digits, which names and paths rarely do.
    private static func isRandom(_ token: String) -> Bool {
        guard token.utf8.count >= 8, token.allSatisfy(\.isASCII),
              !matches(notRandom, token) else { return false }
        if matches(password, token), !matches(notPassword, token), switches(token) >= 0.35 { return true }
        // Separators split names, UUIDs and slugs into short parts, but rarely a key.
        let longest = token.split { !$0.isLetter && !$0.isNumber }.max { $0.count < $1.count } ?? ""
        return longest.count >= 12 && !longest.allSatisfy(\.isHexDigit)
            && longest.contains(where: \.isNumber) && longest.contains(where: \.isLetter) && switches(longest) > 0.25
    }

    /// Links, paths, file names, checksums and addresses.
    private static let notRandom = pattern("://|^[/~.]|^[A-Za-z]:\\\\|\\.[A-Za-z][A-Za-z0-9]{0,4}$|^(?i:sha\\d+[:-]|data:|mailto:)")
    /// All four sorts of character, and none that suggest code.
    private static let password = pattern("^(?=.*[a-z])(?=.*[A-Z])(?=.*[0-9])(?=.*[!#$%^&*?@])[A-Za-z0-9!#$%^&*?@+=_.-]{8,64}$")
    /// Short text that also mixes all four: colors, addresses, versions and image scales
    /// (`Logo@2x`), places in files, query strings and number types.
    private static let notPassword = pattern("^#[0-9A-Fa-f]{3,8}$|^[^@]+@[\\w-]+(?:\\.[\\w-]+)*\\.[A-Za-z]{2,}$|@v?[0-9]+\\.[0-9]|@[1-3]x$"
        + "|\\.[A-Za-z][A-Za-z0-9]{0,4}[#?]|[?&]\\w+=|(?i:int|float)[0-9]+[?*!&]+$")

    /// The share of neighbors of different sorts. A capital before a small letter doesn't
    /// count, since that's how words start.
    private static func switches(_ token: some StringProtocol) -> Double {
        func sort(_ c: Character) -> Int { c.isLowercase ? 0 : c.isUppercase ? 1 : c.isNumber ? 2 : 3 }
        let sorts = token.map(sort)
        let count = zip(sorts, sorts.dropFirst()).count { $0 != $1 && ($0, $1) != (1, 0) }
        return Double(count) / Double(max(1, sorts.count - 1))
    }

    // Compiled once: every saved clip is checked when Nabbo starts.
    private static func pattern(_ text: String) -> NSRegularExpression { try! NSRegularExpression(pattern: text) }
    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
