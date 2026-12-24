import SwiftUI

struct WelcomeView: View {
    let shortcut: Shortcut
    let start: (Bool) -> Void
    @State private var importAll = false
    let quit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                NabboIcon().frame(width: 82, height: 82)
                Text("Welcome to Nabbo").font(.system(size: 26, weight: .bold))
                Text("Your clipboard history, one shortcut away.")
                    .font(.title3).foregroundStyle(.secondary)
            }
            .padding(.bottom, 22)
            VStack(alignment: .leading, spacing: 16) {
                FeatureRow("keyboard", "Find a clip with \(shortcut.display)",
                           "Choose a clip and press Return to copy it. Press ⌘V to paste, or enable automatic pasting in Settings.")
                FeatureRow("lock.shield", "Saved on this Mac",
                           "Nabbo encrypts your last 500 clips and keeps pinned and tagged clips until you delete them.")
                FeatureRow("eye.slash", "Some passwords can still be saved",
                           "Nabbo skips marked copies and recognized password managers unless you opt in under Settings → Privacy. Pause recording for other secrets.")
            }
            Text("Allow clipboard access when macOS asks.")
                .foregroundStyle(.secondary).font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14).background(.quaternary.opacity(0.55), in: .rect(cornerRadius: 12))
                .padding(.top, 22)
            Toggle(isOn: $importAll) {
                Text("Import all from CopyQ")
                Text("Keep CopyQ open. All tabs are included. Nabbo raises the clip limit if needed.")
                    .foregroundStyle(.secondary).font(.callout)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 18)
            HStack {
                Button("Quit Nabbo", action: quit).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Start Saving Clips") { start(importAll) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }.controlSize(.large).padding(.top, 22)
        }
        .padding(.horizontal, 32).padding(.vertical, 26)
        .frame(width: 466).fixedSize(horizontal: false, vertical: true)
    }
}

struct FeatureRow: View {
    let symbol: String
    let title: String
    let detail: String

    init(_ symbol: String, _ title: String, _ detail: String) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 21, weight: .medium))
                .foregroundStyle(.indigo).frame(width: 30, height: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
