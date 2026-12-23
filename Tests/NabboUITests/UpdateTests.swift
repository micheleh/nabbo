import Foundation
import Sparkle
import Testing
@testable import NabboUI

struct UpdateTests {
    @Test func whatsNewSkipsSetupAndOpensOncePerUpgrade() throws {
        let suite = "nabbo-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func launch(_ version: String?, firstLaunch: Bool = false) -> Bool {
            WhatsNew.recordLaunch(version: version, firstLaunch: firstLaunch, defaults: defaults)
        }

        #expect(!launch("0.2.8", firstLaunch: true))
        #expect(!launch("0.2.8"))
        #expect(launch("0.2.9"))
        #expect(!launch("0.2.9"))
        #expect(launch("0.2.10"))
        #expect(!launch("0.2.9"))
        #expect(!launch("0.2.10"))
        #expect(launch("1.0.0"))
    }

    @Test func whatsNewRecognizesAnExistingInstallWithoutVersionHistory() throws {
        let suite = "nabbo-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!WhatsNew.recordLaunch(version: nil, firstLaunch: false, defaults: defaults))
        #expect(WhatsNew.recordLaunch(version: "0.2.4", firstLaunch: false, defaults: defaults))
        #expect(!WhatsNew.recordLaunch(version: "0.2.4", firstLaunch: false, defaults: defaults))
    }

    @Test func releaseNotesStartWithTheInstalledVersionAndExcludeNewerChanges() {
        let releases = WhatsNew.releases(for: "99.0.0")
        #expect(releases.first?.version == "99.0.0")
        #expect(releases.allSatisfy { !$0.features.isEmpty })
        for (newer, older) in zip(releases, releases.dropFirst()) {
            #expect(newer.version.compare(older.version, options: .numeric) == .orderedDescending)
        }
        #expect(WhatsNew.releases(for: "0.2.3").map(\.version) == ["0.2.3", "0.2.2"])
    }

    @Test func updateOptionsAndManualChecks() throws {
        // Use the real release defaults with a throwaway preferences domain.
        let id = "app.nabbo.tests.\(UUID().uuidString)"
        let app = FileManager.default.temporaryDirectory.appending(path: "\(id).app")
        defer {
            UserDefaults.standard.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: app)
        }
        let template = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "App/Info.plist")
        let info = try String(contentsOf: template, encoding: .utf8)
            .replacingOccurrences(of: "app.nabbo.Nabbo", with: id)
            .replacingOccurrences(of: "__BUILD__", with: "1")
            .replacingOccurrences(of: "__VERSION__", with: "1.0.0")
        try FileManager.default.createDirectory(at: app.appending(path: "Contents"), withIntermediateDirectories: true)
        try info.write(to: app.appending(path: "Contents/Info.plist"), atomically: true, encoding: .utf8)
        let bundle = try #require(Bundle(url: app))
        func makeUpdater() -> SPUUpdater {
            let driver = SPUStandardUserDriver(hostBundle: bundle, delegate: nil)
            return SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: driver, delegate: nil)
        }
        let updater = makeUpdater()
        let preferences = UpdatePreferences(updater: updater)
        #expect(preferences.checks && preferences.installs)
        preferences.setChecks(false)
        #expect(!preferences.checks && !preferences.installs)
        preferences.setChecks(true)
        #expect(preferences.checks && preferences.installs)
        preferences.setInstalls(false)
        #expect(preferences.checks && !preferences.installs)
        preferences.setChecks(false)

        // Start with scheduling off so the test never contacts GitHub.
        let next = makeUpdater()
        let restored = UpdatePreferences(updater: next)
        try next.start()
        #expect(!restored.checks && !restored.installs)
        #expect(restored.canCheck)
        next.automaticallyChecksForUpdates = true
        #expect(restored.checks && !restored.installs)
        next.automaticallyDownloadsUpdates = true
        #expect(restored.installs)
        next.automaticallyChecksForUpdates = false
    }
}
