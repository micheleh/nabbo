import AppKit
import Carbon.HIToolbox
import NabboCore
import Observation
import SwiftUI

/// What the popup shows, and what its keys do.
@Observable
public final class PopupModel {
    enum Focus { case search, tags }

    let library: Library
    let clipboard: Clipboard?
    var copyFailed = false
    var willPaste: Bool { clipboard?.willPaste ?? true }
    @ObservationIgnored var openSettings: () -> Void = {}
    @ObservationIgnored var togglePause: () -> Void = {}
    var query = "" { didSet { if query != oldValue { selectFirst() } } }
    var selection: UUID?
    var editingTags = false
    var newTag = ""
    var focus: Focus = .search
    var revealed: Set<UUID> = []
    var dragging: UUID?
    /// Where the pointer is on the screen, or nil once the drag is over.
    @ObservationIgnored var pointer: () -> NSPoint? = {
        let cancelled = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Escape))
        return NSEvent.pressedMouseButtons & 1 == 1 && !cancelled ? NSEvent.mouseLocation : nil
    }
    /// Set for a few seconds after a deletion.
    private var justDeleted = false
    @ObservationIgnored private var hideHint: Task<Void, Never>?
    /// Changes when the list should scroll to the selection.
    private(set) var scroll = 0
    /// The clip to scroll to, and where to put it. No anchor scrolls only as far as needed.
    @ObservationIgnored private(set) var scrollTarget: (id: UUID, anchor: UnitPoint?)?
    /// Where a row was last laid out. Rows that are off screen can be out of date.
    nonisolated struct Row: Equatable { var index: Int, count: Int, frame: CGRect }
    @ObservationIgnored var rows: [UUID: Row] = [:]
    /// The part of the list on screen, in the same coordinates as the rows.
    @ObservationIgnored var shown = CGRect.zero { willSet { noteLanding() } }
    /// The clips as last laid out. Until this matches `clips`, where a row is isn't known.
    @ObservationIgnored var laidOut: [UUID] = [] { willSet { noteLanding() } }
    /// The height of the "Pinned" and "Recent" headings, which are part of the row below them.
    @ObservationIgnored var heading: CGFloat = 0
    /// Whether the list was asked to scroll and hasn't been seen to get there yet.
    @ObservationIgnored private var scrolling = false
    @ObservationIgnored private var left: Place?

    /// Where the list was when the popup closed. Kept in memory only, so a restart starts fresh.
    private struct Place {
        var clips: [UUID]
        var visible: Set<UUID>
        var wasNewest: Bool
        var wasSearching: Bool
    }
    @ObservationIgnored var paste: (Clip, Bool) -> Void = { _, _ in }
    @ObservationIgnored var close: () -> Void = {}

    public init(library: Library, clipboard: Clipboard? = nil) {
        self.library = library
        self.clipboard = clipboard
    }

    var clips: [Clip] { library.history.search(query) }
    var selected: Clip? { library.history.clips.first { $0.id == selection } }

    /// Starts on the newest recent clip the first time, and after that where the list was left.
    /// The search always starts empty.
    public func open() {
        copyFailed = false
        let kept = selection
        query = ""
        editingTags = false
        newTag = ""
        revealed = []
        justDeleted = false
        focus = .search
        guard let left, let kept, library.history.clips.contains(where: { $0.id == kept }) else { return selectFirst() }
        // On the newest clip, stay on the newest, so a fresh copy is ready to paste.
        selection = left.wasNewest ? library.history.newestRecent?.id ?? kept : kept
        if left.wasSearching { scrollToSelection(.center); return }
        let now = clips.map(\.id)
        guard !left.wasNewest, now != left.clips else { return }
        // Clips copied meanwhile push the rows down, so go back to the row that was on top.
        let present = Set(now)
        if let top = left.clips.first(where: { left.visible.contains($0) && present.contains($0) }), top != left.clips.first {
            scroll(to: top, .top)
        } else if left.visible.contains(kept) {
            scrollToSelection()
        }
    }

    /// The clips on screen, leaving out rows that only peek in.
    var visible: Set<UUID> {
        let clips = clips
        return Set(clips.enumerated().filter { i, clip in
            guard let row = rows[clip.id], row.index == i, row.count == clips.count else { return false }
            return row.frame.maxY > shown.minY + 8 && row.frame.minY < shown.maxY - 8
        }.map(\.element.id))
    }

    /// Notes where the list is, for the next time it opens.
    func closed() {
        revealed.removeAll()
        left = Place(clips: clips.map(\.id), visible: visible, wasNewest: selection == library.history.newestRecent?.id,
                     wasSearching: !query.isEmpty)
    }

    private func scroll(to id: UUID, _ anchor: UnitPoint?) {
        scrollTarget = (id, anchor)
        scrolling = true
        scroll += 1
    }

    /// Whether enough of a clip shows to see what it is: about its first line, or as much of a
    /// tall one. Nil if that isn't known, because the list has changed and isn't laid out yet.
    func isOnScreen(_ id: UUID) -> Bool? {
        let clips = clips
        guard laidOut == clips.map(\.id), let i = clips.firstIndex(where: { $0.id == id }) else { return nil }
        // Rows on screen are always measured, so one that isn't is off screen.
        guard let row = frame(i, in: clips) else { return false }
        let top = row.minY + (i == 0 || clips[i - 1].pinned != clips[i].pinned ? heading : 0)
        return min(row.maxY, shown.maxY) - max(top, shown.minY) >= 24
    }

    private func noteLanding() {
        if scrolling, let scrollTarget, isOnScreen(scrollTarget.id) == true { scrolling = false }
    }

    /// Pastes the selected clip, or only scrolls to it if it's known to be off screen.
    private func pasteSelected(plain: Bool) {
        guard let selected else { return }
        noteLanding()
        if !scrolling, isOnScreen(selected.id) == false { scrollToSelection(.center) } else { paste(selected, plain) }
    }

    private func scrollToSelection(_ anchor: UnitPoint? = nil) {
        if let selection { scroll(to: selection, anchor) }
    }

    /// A copy or import can populate the list while the empty state is visible.
    func reconcileSelection() {
        if !editingTags, !clips.contains(where: { $0.id == selection }) { selectFirst() }
    }

    private func selectFirst() {
        let clips = clips
        selection = (clips.first { !$0.pinned && query.isEmpty } ?? clips.first)?.id
        editingTags = false
        // Centered, so clips on both sides show.
        scrollToSelection(.center)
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
        scrollToSelection()
    }

    private func moveSelection(_ offset: Int) {
        let clips = clips
        guard let i = clips.firstIndex(where: { $0.id == selection }), clips.indices.contains(i + offset) else { return }
        library.change { $0.move(clips[i].id, toPlaceOf: clips[i + offset].id) }
        scrollToSelection()
    }

    private func frame(_ i: Int, in clips: [Clip]) -> CGRect? {
        guard let row = rows[clips[i].id], row.index == i, row.count == clips.count else { return nil }
        return row.frame
    }

    /// Moves the dragged clip to the row at `y`, staying among the pinned or the recent clips.
    func drag(to y: CGFloat) {
        let clips = clips
        guard let from = clips.firstIndex(where: { $0.id == dragging }), let height = rows[clips[from].id]?.frame.height else { return }
        func distance(_ row: CGRect) -> CGFloat { max(row.minY - y, y - row.maxY, 0) }
        var nearest: (index: Int, frame: CGRect)?
        for i in clips.indices {
            guard let row = frame(i, in: clips) else { continue }
            if nearest.map({ distance(row) < distance($0.frame) }) ?? true { nearest = (i, row) }
        }
        guard let nearest, nearest.index != from else { return }
        var to = nearest.index
        if clips[to].pinned != clips[from].pinned {
            // Over the other group, so go to the end of this one that's closest to it.
            let group = clips.indices.filter { clips[$0].pinned == clips[from].pinned }
            to = min(max(to, group[0]), group[group.count - 1])
        } else if to > from, y < nearest.frame.maxY - height {
            // Only move if the clip then lands under the pointer. Otherwise it would jump back
            // and forth over a taller row.
            to -= 1
        } else if to < from, y > nearest.frame.minY + height {
            to += 1
        }
        guard to != from else { return }
        library.change { $0.move(clips[from].id, toPlaceOf: clips[to].id) }
    }

    /// Whether the dragged clip is as far as it can go, and that place is on screen.
    func dragIsAtEnd(down: Bool) -> Bool {
        let clips = clips
        guard let i = clips.firstIndex(where: { $0.id == dragging }) else { return true }
        let next = down ? i + 1 : i - 1
        if clips.indices.contains(next) {
            if clips[next].pinned == clips[i].pinned { return false }
            if let row = frame(next, in: clips), down ? row.minY <= shown.maxY : row.maxY >= shown.minY { return true }
        }
        guard let row = frame(i, in: clips) else { return false }
        return down ? row.maxY <= shown.maxY : row.minY >= shown.minY
    }

    func togglePin(_ clip: Clip) { library.change { $0.setPinned(!clip.pinned, id: clip.id) }; scrollToSelection() }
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
        // Back to the search, where ⌘Z restores the clip.
        editingTags = false
        focus = .search
        library.delete(clip.id, search: query)
        justDeleted = true
        hideHint?.cancel()
        hideHint = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.justDeleted = false }
        }
        AccessibilityNotification.Announcement("Clip deleted. Press Command-Z to undo.").post()
    }

    /// ⌘Z restores the last deleted clip if the search is empty, or hasn't changed since. Otherwise,
    /// and always while editing tags, it undoes typing.
    private var undoesDelete: Bool {
        guard !editingTags, let last = library.deletions.last else { return false }
        return query.isEmpty || query == last.search
    }

    var showsUndoHint: Bool { justDeleted && undoesDelete }

    private func undoDelete() {
        justDeleted = false
        guard let id = library.undoDelete() else { return }
        selection = id
        scrollToSelection()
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
        let composing = (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true
        if flags == .command, code == kVK_ANSI_Comma { openSettings(); return true }
        if flags == .command, code == kVK_ANSI_Z, !composing, undoesDelete { undoDelete(); return true }
        if flags == .command, let action = Self.editing[code] { return NSApp.sendAction(action, to: nil, from: nil) }
        // Leave keys to an input method that's composing text.
        if composing { return false }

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
        // Holding the key down isn't a second press.
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []): if !event.isARepeat { pasteSelected(plain: false) }
        case (kVK_Return, .shift), (kVK_ANSI_KeypadEnter, .shift): if !event.isARepeat { pasteSelected(plain: true) }
        case (kVK_Escape, _): if query.isEmpty { close() } else { query = "" }
        case (kVK_ANSI_P, .command): if let selected { togglePin(selected) }
        case (kVK_ANSI_T, .command): if let selected { editTags(selected) }
        case (kVK_ANSI_H, .command): if let selected { toggleHidden(selected) }
        case (kVK_ANSI_R, .command): if let selected, selected.hidden { toggleReveal(selected) }
        case (kVK_Delete, .command):
            // With text in the search, this edits it.
            guard query.isEmpty else { return false }
            // Holding the keys to clear the search must not go on to delete clips.
            if !event.isARepeat, let selected { delete(selected) }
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
