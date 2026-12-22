import AppKit
import Carbon.HIToolbox
import NabboCore
import Observation

/// What the popup shows, and what its keys do.
@Observable
public final class PopupModel {
    enum Focus { case search, tags }

    let library: Library
    var query = "" { didSet { if query != oldValue { selectFirst() } } }
    var selection: UUID?
    var editingTags = false
    var newTag = ""
    var focus: Focus = .search
    var revealed: Set<UUID> = []
    var dragging: UUID?
    /// Changes when the list should scroll to the selection.
    private(set) var scroll = 0
    /// Opening centers the selection, so clips on both sides show.
    @ObservationIgnored private(set) var centers = false
    @ObservationIgnored var paste: (Clip, Bool) -> Void = { _, _ in }
    @ObservationIgnored var close: () -> Void = {}

    public init(library: Library) { self.library = library }

    var clips: [Clip] { library.history.search(query) }
    var selected: Clip? { library.history.clips.first { $0.id == selection } }

    /// Starts fresh, on the newest recent clip.
    public func open() {
        query = ""
        editingTags = false
        newTag = ""
        revealed = []
        focus = .search
        selectFirst()
    }

    private func selectFirst() {
        let clips = clips
        selection = (clips.first { !$0.pinned && query.isEmpty } ?? clips.first)?.id
        editingTags = false
        centers = true
        scroll += 1
    }

    func select(_ id: UUID) {
        if id != selection { editingTags = false }
        selection = id
        if !editingTags { focus = .search }
    }

    private func step(_ offset: Int) {
        let clips = clips
        guard let i = clips.firstIndex(where: { $0.id == selection }) else { return }
        select(clips[min(max(i + offset, 0), clips.count - 1)].id)
        centers = false
        scroll += 1
    }

    private func moveSelection(_ offset: Int) {
        let clips = clips
        guard let i = clips.firstIndex(where: { $0.id == selection }), clips.indices.contains(i + offset) else { return }
        library.change { $0.move(clips[i].id, toPlaceOf: clips[i + offset].id) }
        centers = false
        scroll += 1
    }

    func togglePin(_ clip: Clip) { library.change { $0.setPinned(!clip.pinned, id: clip.id) }; centers = false; scroll += 1 }
    func toggleHidden(_ clip: Clip) {
        revealed.remove(clip.id)
        library.change { $0.setHidden(!clip.hidden, id: clip.id) }
    }
    func toggleReveal(_ clip: Clip) { revealed.formSymmetricDifference([clip.id]) }

    func delete(_ clip: Clip) {
        let clips = clips
        if clip.id == selection, let i = clips.firstIndex(where: { $0.id == clip.id }) {
            selection = clips.indices.contains(i + 1) ? clips[i + 1].id : (i > 0 ? clips[i - 1].id : nil)
        }
        library.change { $0.delete(clip.id) }
    }

    func editTags(_ clip: Clip) {
        selection = clip.id
        newTag = ""
        editingTags = true
        focus = .tags
    }

    func addTypedTags() {
        guard let clip = selected else { return }
        library.change { $0.setTags(clip.tags + newTag.components(separatedBy: ","), id: clip.id) }
        newTag = ""
    }

    func removeTag(_ tag: String) {
        guard let clip = selected else { return }
        library.change { $0.setTags(clip.tags.filter { $0 != tag }, id: clip.id) }
    }

    func finishTags() {
        addTypedTags()
        editingTags = false
        focus = .search
        // A changed tag can take the clip out of the current search.
        if !clips.contains(where: { $0.id == selection }) { selectFirst() }
    }

    /// Returns true if the key was used. Uses key positions, so shortcuts work in any
    /// keyboard language.
    func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let code = Int(event.keyCode)
        if flags == .command, let action = Self.editing[code] { return NSApp.sendAction(action, to: nil, from: nil) }
        // Leave keys to an input method that's composing text.
        if let editor = event.window?.firstResponder as? NSTextView, editor.hasMarkedText() { return false }

        if editingTags {
            switch code {
            case kVK_Return, kVK_ANSI_KeypadEnter:
                newTag.trimmingCharacters(in: .whitespaces).isEmpty ? finishTags() : addTypedTags()
            case kVK_Escape: newTag = ""; finishTags()
            case kVK_Delete where newTag.isEmpty: if let last = selected?.tags.last { removeTag(last) }
            default: return false
            }
            return true
        }
        switch (code, flags) {
        case (kVK_DownArrow, .option): moveSelection(1)
        case (kVK_UpArrow, .option): moveSelection(-1)
        case (kVK_DownArrow, []): step(1)
        case (kVK_UpArrow, []): step(-1)
        case (kVK_PageDown, _): step(8)
        case (kVK_PageUp, _): step(-8)
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []): if let selected { paste(selected, false) }
        case (kVK_Return, .shift), (kVK_ANSI_KeypadEnter, .shift): if let selected { paste(selected, true) }
        case (kVK_Escape, _): if query.isEmpty { close() } else { query = "" }
        case (kVK_ANSI_P, .command): if let selected { togglePin(selected) }
        case (kVK_ANSI_T, .command): if let selected { editTags(selected) }
        case (kVK_ANSI_H, .command): if let selected { toggleHidden(selected) }
        case (kVK_ANSI_R, .command): if let selected, selected.hidden { toggleReveal(selected) }
        case (kVK_Delete, .command): if let selected { delete(selected) }
        default:
            guard flags == .command, let n = Self.digits.firstIndex(of: code) else { return false }
            let clips = clips
            if clips.indices.contains(n) { paste(clips[n], false) }
        }
        return true
    }

    private static let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                                 kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
    // The app has no visible Edit menu, so it routes these itself.
    private static let editing: [Int: Selector] = [
        kVK_ANSI_A: #selector(NSText.selectAll(_:)), kVK_ANSI_C: #selector(NSText.copy(_:)),
        kVK_ANSI_X: #selector(NSText.cut(_:)), kVK_ANSI_V: #selector(NSText.paste(_:)), kVK_ANSI_Z: Selector(("undo:")),
    ]
}
