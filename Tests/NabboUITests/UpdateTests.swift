import Foundation
import Sparkle
import Testing
@testable import NabboUI

struct UpdateTests {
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
