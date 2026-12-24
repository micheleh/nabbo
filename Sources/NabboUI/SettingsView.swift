import NabboCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let library: Library
    let clipboard: Clipboard
    let updates: UpdatePreferences
    @State var limit: Int
    @State var shortcut: Shortcut
    @State var shortcutTaken: Bool
    @State var importOnOpen: Bool
    let openWhatsNew: () -> Void
    let togglePause: () -> Void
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
    @State private var pasteSettingsFailed = false
    @State private var confirmingLimit = false
    @State private var confirmingClear = false
    @State private var includeProtected = false
    @State private var clearError: String?

    var body: some View {
        Form {
            Section("General") {
                LabeledContent {
                    Button(isRecording ? "Type a shortcut…" : shortcut.display) { isRecording ? stop() : record() }
                } label: {
                    Text("Open Nabbo")
                    if let shortcutError { Text(shortcutError).foregroundStyle(.red) }
                    else if shortcutTaken { Text("Shortcut unavailable. Choose another.").foregroundStyle(.red) }
                }
                Toggle(isOn: Binding(get: { atLogin }, set: setLogin)) {
                    Text("Open at login")
                    if let loginError { Text(loginError).foregroundStyle(.red) }
                }
                if clipboard.pasteAllowed {
                    Toggle("Paste automatically on Return", isOn: Binding(
                        get: { !clipboard.copyOnly }, set: { clipboard.copyOnly = !$0 }))
                } else {
                    LabeledContent {
                        Button("Allow…") {
                            pasteSettingsFailed = !Clipboard.askToPaste()
                            clipboard.refreshAccess()
                        }
                    } label: {
                        Text("Paste automatically on Return")
                        if pasteSettingsFailed {
                            Text("Couldn’t open System Settings. Go to Privacy & Security › \(Clipboard.permissionName()) and enable Nabbo.").foregroundStyle(.red)
                        } else {
                            Text("Enable Nabbo in Privacy & Security › \(Clipboard.permissionName()), or press ⌘V after choosing a clip.")
                        }
                    }
                }
            }
            Section("Privacy") {
                Toggle(isOn: Binding(get: { clipboard.allowSavingPasswords },
                                     set: { clipboard.allowSavingPasswords = $0 })) {
                    Text("Allow saving passwords and confidential copies")
                    Text(clipboard.allowSavingPasswords
                         ? "Nabbo saves copies marked confidential or from recognized password managers. New sensitive clips are encrypted and masked by default."
                         : "Nabbo skips copies marked confidential or from recognized password managers. Other passwords can still be saved.")
                    Text("Only affects new copies. Saved clips and CopyQ imports stay unchanged.")
                }
            }
            UpdateSettings(updates: updates, openWhatsNew: openWhatsNew)
            Section("CopyQ") {
                LabeledContent {
                    if importing {
                        ProgressView(value: progress).frame(width: 108)
                    } else {
                        Button("Import All") { Task { await runImport() } }
                    }
                } label: {
                    Text(importing ? "Importing from CopyQ…" : "Import from every tab")
                    Text(importResult ?? "Keep CopyQ open. Nabbo preserves pins and tags, merges duplicates and raises the limit if needed. CopyQ stays unchanged.")
                        .foregroundStyle(importFailed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                }
            }
            Section("History") {
                LabeledContent {
                    Button(clipboard.paused ? "Resume" : "Pause", action: togglePause)
                } label: {
                    Text(clipboard.paused ? "Recording paused" : "Record clipboard changes")
                    if clipboard.denied {
                        Text("Allow clipboard access for Nabbo in System Settings under Privacy & Security.").foregroundStyle(.orange)
                    } else {
                        Text(clipboard.paused ? "Copies made while paused won’t be saved, even after a restart." :
                            "History is encrypted on this Mac. Pause before copying sensitive information.")
                    }
                }
                TextField(value: $limit, format: .number.grouping(.never)) {
                    Text("Maximum saved clips")
                    Text("Oldest clips go first. Pinned and tagged clips don’t count.")
                }
                .onSubmit(applyLimit).disabled(importing)
                .alert("Reduce the history limit?", isPresented: $confirmingLimit) {
                    Button("Cancel", role: .cancel) {}
                    Button("Delete Clips", role: .destructive) { saveLimit() }
                } message: {
                    Text("\(removalNote) This can’t be undone.")
                }
                if limit != library.history.limit {
                    LabeledContent(limit < 1 ? "Enter 1 or more." : removalNote) {
                        Button("Apply", action: applyLimit).disabled(limit < 1 || importing)
                    }
                }
                LabeledContent {
                    Button("Clear History…", role: .destructive) {
                        includeProtected = false
                        confirmingClear = true
                    }.disabled(importing || (library.history.clips.isEmpty && library.deletions.isEmpty))
                } label: {
                    Text(library.history.clips.count == 1 ? "1 saved clip" : "\(library.history.clips.count) saved clips")
                    if let clearError { Text(clearError).foregroundStyle(.red) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 512, height: 596)
        .sheet(isPresented: $confirmingClear) { clearSheet }
        .task {
            if importOnOpen {
                importOnOpen = false
                await runImport()
            }
        }
        .task { atLogin = await Task.detached { SMAppService.mainApp.status == .enabled }.value }
        .task {
            while !Task.isCancelled {
                clipboard.refreshAccess()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onDisappear(perform: stop)
    }

    private var clearSheet: some View {
        let protected = library.history.clips.count { $0.pinned || !$0.tags.isEmpty }
        let count = library.history.clips.count - (includeProtected ? 0 : protected)
        let summary = count == 1 ? "1 saved clip" : "\(count) saved clips"
        return VStack(alignment: .leading, spacing: 16) {
            Text("Clear clipboard history?").font(.title2.bold())
            if protected > 0 {
                Toggle("Include pinned and tagged clips (\(protected))", isOn: $includeProtected)
            }
            Text("Nabbo will delete \(summary) and discard any pending undo history. Your Mac’s clipboard stays unchanged. This can’t be undone.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { confirmingClear = false }.keyboardShortcut(.cancelAction)
                Button("Clear History", role: .destructive) {
                    do {
                        try library.clearHistory(includingProtected: includeProtected)
                        clearError = nil
                    } catch { clearError = error.localizedDescription }
                    confirmingClear = false
                }.disabled(count == 0 && library.deletions.isEmpty)
            }
        }.frame(width: 346).padding(24)
    }

    private var removalCount: Int {
        library.history.clips.count { !$0.pinned && $0.tags.isEmpty } - max(1, limit)
    }

    private var removalNote: String {
        if removalCount == 1 { return "This deletes your oldest clip." }
        return removalCount > 0 ? "This deletes your \(removalCount) oldest clips." : "Press Return to apply."
    }

    private func applyLimit() {
        guard !importing, limit >= 1 else { return }
        if removalCount > 0 { confirmingLimit = true } else { saveLimit() }
    }

    private func saveLimit() {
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
            if setShortcut(new) { shortcut = new; shortcutTaken = false } else { shortcutError = "\(new.display) is used by another app." }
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
        guard !importing else { return }
        importing = true
        importResult = nil
        importFailed = false
        progress = 0
        do {
            importResult = try await library.importFromCopyQ { done, total in
                Task { @MainActor in progress = Double(done) / Double(max(total, 1)) }
            }
            limit = library.history.limit
        } catch {
            importResult = error.localizedDescription
            importFailed = true
        }
        importing = false
    }
}
