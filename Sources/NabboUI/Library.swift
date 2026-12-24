import AppKit
import NabboCore
import Observation

/// The live history: applies changes and saves them.
@Observable
public final class Library {
    public private(set) var history: History
    /// Every recorded copy has a fresh event ID, even when it reuses an existing clip.
    @ObservationIgnored private(set) var lastCopy: (event: UUID, clipID: UUID)?
    public private(set) var saveError: String?
    /// Deleted clips that can still be restored, oldest first. They're already gone from the saved
    /// index; only their payload files stay, until the time is up or Nabbo quits.
    private(set) var deletions: [Deletion] = []
    @ObservationIgnored var undoTime = Duration.seconds(5 * 60)
    @ObservationIgnored let store: Store
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var unsavedPayloads: [UUID: ClipContent] = [:]
    @ObservationIgnored private var pendingRemoval: Set<UUID> = []
    @ObservationIgnored private let thumbnails = NSCache<NSUUID, NSImage>()

    struct Deletion {
        let id = UUID()
        var clip: Clip
        /// The clips from before the deletion, in order.
        var order: [UUID]
        /// What the search was when the clip was deleted.
        var search: String
        var hasPayload: Bool
    }

    public init(store: Store, limit: Int) throws {
        self.store = store
        history = History(clips: try store.load(), limit: limit)
        thumbnails.countLimit = 200
    }

    public func change(_ body: (inout History) -> Void) {
        let before = Set(history.clips.map(\.id))
        body(&history)
        dirty = true
        let undoable = Set(deletions.map(\.clip.id))
        let removed = before.subtracting(history.clips.map(\.id)).subtracting(undoable)
        pendingSave?.cancel()
        // A full disk can persist across many captures. Don't retain evicted images in memory.
        for id in removed { unsavedPayloads[id] = nil }
        pendingRemoval.formUnion(removed)
        if removed.contains(where: store.hasPayload) {
            saveNow()
            return
        }
        pendingSave = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { saveNow() }
        }
    }

    private func erase(_ id: UUID) {
        unsavedPayloads[id] = nil
        store.deletePayload(id)
        thumbnails.removeObject(forKey: id as NSUUID)
    }

    /// Deletes a clip, keeping it for `undoTime` so it can be restored.
    func delete(_ id: UUID, search: String = "") {
        guard let clip = history.clips.first(where: { $0.id == id }) else { return }
        let deletion = Deletion(clip: clip, order: history.clips.map(\.id), search: search, hasPayload: store.hasPayload(id))
        deletions.append(deletion)
        change { $0.delete(id) }
        let time = undoTime, token = deletion.id
        Task { [weak self] in
            try? await Task.sleep(for: time)
            guard let self, let i = deletions.firstIndex(where: { $0.id == token }) else { return }
            pendingRemoval.insert(deletions.remove(at: i).clip.id)
            saveNow()
        }
    }

    /// Restores the last deleted clip. Returns its id, or nil if there's none or its image or rich text is gone.
    func undoDelete() -> UUID? {
        guard let last = deletions.popLast(), !last.hasPayload || store.hasPayload(last.clip.id) else { return nil }
        change { $0.restore(last.clip, order: last.order) }
        return last.clip.id
    }

    /// Saves, and removes deleted clips for good. For quitting.
    @discardableResult
    func finish() -> Bool {
        if dirty && !saveNow() { return false }
        for deletion in deletions { erase(deletion.clip.id) }
        deletions.removeAll()
        return true
    }

    @discardableResult
    public func saveNow() -> Bool {
        pendingSave?.cancel()
        do {
            try commit(history.clips)
            removeObsoletePayloads()
            return true
        } catch {
            saveError = error.localizedDescription
            return false
        }
    }

    /// Never publish an index that references a failed attachment write.
    /// Clear and import must also retry any unsaved attachments they retain.
    private func commit(_ clips: [Clip]) throws {
        if !unsavedPayloads.isEmpty {
            for clip in clips {
                guard let content = unsavedPayloads[clip.id] else { continue }
                try store.savePayload(content, id: clip.id)
                unsavedPayloads[clip.id] = nil
            }
        }
        try store.save(clips)
        pendingSave?.cancel()
        dirty = false
        saveError = nil
    }

    /// Only discard payloads once the on-disk index no longer depends on them.
    private func removeObsoletePayloads() {
        for id in pendingRemoval { erase(id) }
        pendingRemoval.removeAll()
    }

    /// Commit first so a failed write leaves the list and its undo stack intact.
    func clearHistory(includingProtected: Bool) throws {
        let kept = history.clips.filter { !includingProtected && ($0.pinned || !$0.tags.isEmpty) }
        try commit(kept)
        pendingRemoval.formUnion(Set(history.clips.map(\.id)).subtracting(kept.map(\.id)))
        pendingRemoval.formUnion(deletions.map(\.clip.id))
        history = History(clips: kept, limit: history.limit)
        deletions.removeAll()
        removeObsoletePayloads()
    }

    public func add(_ content: ClipContent, source: String?) {
        guard !content.isEmpty else { return }
        let clip = Clip(content: content, source: source)
        let existing = history.clips.first { $0.fingerprint == clip.fingerprint }
        if content.needsPayload, existing == nil {
            do { try store.savePayload(content, id: clip.id) }
            catch {
                unsavedPayloads[clip.id] = content
                saveError = error.localizedDescription
            }
        }
        change { $0.add(clip) }
        lastCopy = (event: clip.id, clipID: existing?.id ?? clip.id)
    }

    public func content(of clip: Clip) -> ClipContent {
        unsavedPayloads[clip.id] ?? (try? store.loadPayload(clip.id)) ??
            ClipContent(text: clip.text.isEmpty ? nil : clip.text, files: clip.files)
    }

    func thumbnail(of clip: Clip) async -> NSImage? {
        if let image = thumbnails.object(forKey: clip.id as NSUUID) { return image }
        let store = store, id = clip.id
        let pendingImage = unsavedPayloads[id]?.png
        let loaded = await Task.detached { () -> (CGImage, NSSize)? in
            guard let png = pendingImage ?? (try? store.loadPayload(id).png),
                  let source = CGImageSourceCreateWithData(png as CFData, nil) else { return nil }
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 960,
            ] as CFDictionary) else { return nil }
            // The original size in points. Retina screenshots are saved at 144 dpi.
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            func points(_ pixels: CFString, _ dpi: CFString, or fallback: Int) -> Double {
                let density = info[dpi] as? Double ?? 72
                return (info[pixels] as? Double ?? Double(fallback)) * 72 / (density > 0 ? density : 72)
            }
            return (cg, NSSize(width: points(kCGImagePropertyPixelWidth, kCGImagePropertyDPIWidth, or: cg.width),
                               height: points(kCGImagePropertyPixelHeight, kCGImagePropertyDPIHeight, or: cg.height)))
        }.value
        guard let (cg, size) = loaded else { return nil }
        let image = NSImage(cgImage: cg, size: size)
        thumbnails.setObject(image, forKey: id as NSUUID)
        return image
    }

    public func importFromCopyQ(app: URL = URL(filePath: "/Applications/CopyQ.app"),
                                defaults: UserDefaults = .standard,
                                progress: @escaping @Sendable (Int, Int) -> Void) async throws -> String {
        let store = store
        let (incoming, unsupported) = try await Task.detached {
            var clips: [Clip] = []
            do {
                let unsupported = try CopyQImport(app: app).readItems(progress: progress) { item in
                    if item.content.needsPayload { try store.savePayload(item.content, id: item.clip.id) }
                    clips.append(item.clip)
                }
                return (clips, unsupported)
            } catch {
                for clip in clips { store.deletePayload(clip.id) }
                throw error
            }
        }.value

        // Copies made during the import must survive too. Commit before reporting success.
        let oldLimit = history.limit
        var merged = history
        let result = merged.merge(incoming, expandLimit: true)
        defer {
            let kept = Set(history.clips.map(\.id))
            for clip in incoming where !kept.contains(clip.id) { store.deletePayload(clip.id) }
        }
        try commit(merged.clips)
        history = merged
        removeObsoletePayloads()
        var parts = [result.added == 1 ? "1 clip imported." : "\(result.added) clips imported."]
        if result.merged > 0 { parts.append(result.merged == 1 ? "1 duplicate merged." : "\(result.merged) duplicates merged.") }
        if unsupported > 0 { parts.append("\(unsupported) couldn't be read.") }
        if history.limit > oldLimit {
            defaults.set(history.limit, forKey: "limit")
            parts.append("Limit raised to \(history.limit).")
        }
        return parts.joined(separator: " ")
    }
}
