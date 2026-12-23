import Sparkle
import SwiftUI

final class Updates: NSObject, SPUStandardUserDriverDelegate {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private var controller: SPUStandardUpdaterController?
    private let menuItem = NSMenuItem(title: "Check for Updates…", action: nil, keyEquivalent: "")
    var preferences: UpdatePreferences { UpdatePreferences(updater: controller?.updater) }

    func start(in menu: NSMenu) {
        // Only the packaged app has a feed and can be updated.
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        self.controller = controller
        menuItem.target = controller
        menuItem.action = #selector(SPUStandardUpdaterController.checkForUpdates(_:))
        menu.addItem(menuItem)
    }

    // A menu bar app has no Dock badge to draw attention to a background alert.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        menuItem.title = "Update to Nabbo \(update.displayVersionString)…"
    }

    func standardUserDriverWillFinishUpdateSession() {
        menuItem.title = "Check for Updates…"
    }
}

/// Sparkle persists both preferences. Its own update dialog can change them
/// too, so observe the live values even while Settings stays open.
final class UpdatePreferences: ObservableObject {
    private let updater: SPUUpdater?
    @Published private(set) var checks = true
    @Published private(set) var installs = true
    @Published private(set) var canCheck = false

    init(updater: SPUUpdater?) {
        self.updater = updater
        guard let updater else { return }
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$checks)
        updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$installs)
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }

    func setChecks(_ enabled: Bool) { updater?.automaticallyChecksForUpdates = enabled }
    func setInstalls(_ enabled: Bool) { updater?.automaticallyDownloadsUpdates = enabled }
    func checkNow() { updater?.checkForUpdates() }
}

struct UpdateSettings: View {
    @ObservedObject var updates: UpdatePreferences
    let openWhatsNew: () -> Void

    var body: some View {
        Section("Updates") {
            LabeledContent(Updates.version.map { "Nabbo \($0)" } ?? "Nabbo") {
                Button("What’s New", action: openWhatsNew)
                Button("Check Now", action: updates.checkNow).disabled(!updates.canCheck)
            }
            Toggle("Check for updates automatically", isOn: Binding(get: { updates.checks }, set: updates.setChecks))
            Toggle(isOn: Binding(get: { updates.installs }, set: updates.setInstalls)) {
                Text("Download and install updates automatically")
                Text("Updates install when you quit Nabbo.")
            }.disabled(!updates.checks)
        }
    }
}
