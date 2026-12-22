import NabboCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let library: Library
    @State var limit: Int
    @State var shortcut: Shortcut
    /// Registers a new shortcut. Returns false if it's taken.
    let setShortcut: (Shortcut) -> Bool
    let recording: (Bool) -> Void

    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var shortcutError: String?
    @State private var importing = false
    @State private var progress = 0.0
    @State private var importResult: String?
    @State private var importFailed = false
    @State private var atLogin = false
    @State private var loginError: String?
    @State private var mayPaste = Clipboard.mayPaste

    var body: some View {
        Form {
            Section {
                TextField(value: $limit, format: .number.grouping(.never)) {
                    Text("Maximum saved clips")
                    Text("The oldest are removed first. Pinned and tagged clips are always kept and don't count.")
                }
                .onSubmit(applyLimit)
                if limit != library.history.limit {
                    LabeledContent(limit < 1 ? "Enter 1 or more." : removalNote) {
                        Button("Apply", action: applyLimit).disabled(limit < 1)
                    }
                }
            }
            Section {
                LabeledContent {
                    Button(isRecording ? "Type a shortcut…" : shortcut.display) { isRecording ? stop() : record() }
                } label: {
                    Text("Open Nabbo")
                    if let shortcutError { Text(shortcutError).foregroundStyle(.red) }
                }
                Toggle(isOn: Binding(get: { atLogin }, set: setLogin)) {
                    Text("Open at login")
                    if let loginError { Text(loginError).foregroundStyle(.red) }
                }
                if !mayPaste {
                    LabeledContent {
                        Button("Allow…") { Clipboard.askToPaste() }
                    } label: {
                        Text("Paste into other apps")
                        Text("Needs full control of your Mac, in System Settings › Privacy & Security › \(Clipboard.permissionName()). Until then, Nabbo copies the clip and you press ⌘V.")
                    }
                }
            }
            Section {
                LabeledContent {
                    if importing { ProgressView(value: progress).frame(width: 120) } else {
                        Button("Import") { Task { await runImport() } }
                    }
                } label: {
                    Text("Import from CopyQ")
                    Text(importResult ?? "Brings your clips with their order, pins and tags. CopyQ must be open, and isn't changed.")
                        .foregroundStyle(importFailed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480).fixedSize(horizontal: false, vertical: true)
        .task { atLogin = await Task.detached { SMAppService.mainApp.status == .enabled }.value }
        .task {
            while !Task.isCancelled {
                mayPaste = Clipboard.mayPaste
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onDisappear(perform: stop)
    }

    private var removalNote: String {
        let counted = library.history.clips.count { !$0.pinned && $0.tags.isEmpty }
        return counted > limit ? "This deletes your \(counted - limit) oldest clips." : "Press Return to apply."
    }

    private func applyLimit() {
        guard limit >= 1 else { return }
        UserDefaults.standard.set(limit, forKey: "limit")
        library.change { $0.setLimit(limit) }
    }

    private func record() {
        isRecording = true
        shortcutError = nil
        recording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }
            guard let new = Shortcut(event: event) else { NSSound.beep(); return nil }
            stop()
            if setShortcut(new) { shortcut = new } else { shortcutError = "\(new.display) is used by another app." }
            return nil
        }
    }

    private func stop() {
        guard isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        recording(false)
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            atLogin = on
            loginError = nil
        } catch { loginError = error.localizedDescription }
    }

    private func runImport() async {
        importing = true
        progress = 0
        do {
            importResult = try await library.importFromCopyQ { done, total in
                Task { @MainActor in progress = Double(done) / Double(max(total, 1)) }
            }
            importFailed = false
        } catch {
            importResult = error.localizedDescription
            importFailed = true
        }
        importing = false
    }
}
