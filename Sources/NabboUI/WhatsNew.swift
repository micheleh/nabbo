import SwiftUI

enum WhatsNew {
    /// A fresh install starts with Welcome. Existing installs predate this preference,
    /// so their first launch with release notes counts as an update.
    static func recordLaunch(version: String?, firstLaunch: Bool, defaults: UserDefaults) -> Bool {
        guard let version else { return false }
        let key = "lastWhatsNewVersion"
        if let previous = defaults.string(forKey: key),
           version.compare(previous, options: .numeric) != .orderedDescending { return false }
        defaults.set(version, forKey: key)
        return !firstLaunch
    }

    struct Release {
        let version: String
        let features: [FeatureRow]
    }

    // The release tag supplies the current version. Move these highlights into
    // history when writing the next update.
    static let current = [
        FeatureRow("eye.slash", "Choose whether to save passwords",
                   "Nabbo now skips copies marked confidential or from recognized password managers by default. Allow them in Settings → Privacy. Your saved clips stay available."),
        FeatureRow("hand.raised", "Resume with new copies",
                   "If you turn off clipboard access, Nabbo discards pending reads. When you restore access, recording resumes with new copies."),
        FeatureRow("externaldrive", "Retry a failed save",
                   "If Nabbo can’t save your changes, retry from the popup or before quitting."),
        FeatureRow("lock.shield", "Reopen your history safely",
                   "If your history won’t open, Nabbo leaves the saved files intact and lets you retry after restoring access or a backup."),
        FeatureRow("sparkles", "Catch up on changes",
                   "What’s New opens once after each update. To read it again, choose What’s New from Nabbo’s menu bar icon."),
        FeatureRow("link", "Find Nabbo on GitHub",
                   "Choose About Nabbo from the menu bar to visit the project on GitHub.")
    ]

    static let history = [
        Release(version: "0.2.3", features: [
            FeatureRow("arrow.uturn.backward", "Pick up where you left off",
                       "Reopen Nabbo to resume your search and selection. A new copy takes you straight to that clip."),
            FeatureRow("arrow.triangle.2.circlepath", "Automatic updates",
                       "Nabbo checks daily and installs updates when you quit. Change either option in Settings → Updates.")
        ]),
        Release(version: "0.2.2", features: [
            FeatureRow("pause.circle", "Pause recording",
                       "Pause from the menu bar before copying sensitive text. Nabbo skips those copies even after you resume."),
            FeatureRow("tray.and.arrow.down", "Bring your clips over from CopyQ",
                       "Import every tab from Settings → CopyQ. Nabbo keeps your pins and tags and merges duplicate clips.")
        ])
    ]

    static func releases(for version: String?) -> [Release] {
        if let version, let latest = history.first,
           version.compare(latest.version, options: .numeric) != .orderedDescending {
            return history.filter { $0.version.compare(version, options: .numeric) != .orderedDescending }
        }
        return [Release(version: version ?? "Unreleased", features: current)] + history
    }
}

struct WhatsNewView: View {
    let releases: [WhatsNew.Release]
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                NabboIcon().frame(width: 68, height: 68).accessibilityHidden(true)
                Text("What’s New in Nabbo").font(.system(size: 24, weight: .bold))
                Spacer()
            }
            .padding(.horizontal, 22).padding(.top, 10).padding(.bottom, 14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(releases, id: \.version) { release in
                        if release.version != releases.first?.version { Divider() }
                        Text(release.version == "Unreleased" ? release.version : "Version \(release.version)")
                            .font(.title3.bold()).accessibilityAddTraits(.isHeader)
                        ForEach(release.features, id: \.title) { feature in feature }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 30).padding(.vertical, 18)
            }
            Divider()
            HStack {
                Link(destination: URL(string: "https://github.com/micheleh/nabbo/releases")!) {
                    Label("All Releases", systemImage: "arrow.up.right")
                }
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
            .padding(.horizontal, 30).padding(.vertical, 16)
        }
        .frame(width: 500, height: 636)
        .onExitCommand(perform: close)
    }
}
