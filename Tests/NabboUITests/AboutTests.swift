import AppKit
import Testing
@testable import NabboUI

struct AboutTests {
    @Test func aboutPanelLinksToNabboOnGitHub() throws {
        let credits = AppDelegate.aboutCredits
        let label = (credits.string as NSString).range(of: "GitHub")
        try #require(label.location != NSNotFound)
        let link = credits.attribute(.link, at: label.location, effectiveRange: nil) as? URL
        #expect(link?.absoluteString == "https://github.com/micheleh/nabbo")
    }
}
