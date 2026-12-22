import AppKit
import NabboCore
import Observation

/// The live history: applies changes and saves them.
@Observable
public final class Library {
    public private(set) var history: History
    public private(set) var saveError: String?
    /// Deleted clips that can still be restored, oldest first. They're already gone from the saved
    /// index; only their payload files stay, until the time is up or Nabbo quits.
    private(set) var deletions: [Deletion] = []
    @ObservationIgnored var undoTime = Duration.seconds(5 * 60)
    @ObservationIgnored let store: Store
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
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
        let undoable = Set(deletions.map(\.clip.id))
        for id in before.subtracting(history.clips.map(\.id)) where !undoable.contains(id) { erase(id) }
        pendingSave?.cancel()
        pendingSave = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { saveNow() }
        }
    }

    private func erase(_ id: UUID) {
        store.deletePayload(id)
        thumbnails.removeObject(forKey: id as NSUUID)
    }

    /// Deletes a clip, keeping it for `undoTime` so it can be restored.
    func delete(_ id: UUID, search: String = "") {
        guard let clip = history.clips.first(where: { $0.id == id }) else { return }
        let deletion = Deletion(clip: clip, order: history.clips.map(\.id), search: search, hasPayload: store.hasPayload(id))
        deletions.append(deletion)
        change { $0.delete(id) }
        let time = undoTime
        Task { [weak self] in
            try? await Task.sleep(for: time)
            guard let self, let i = deletions.firstIndex(where: { $0.id == deletion.id }) else { return }
            erase(deletions.remove(at: i).clip.id)
        }
    }

    /// Restores the last deleted clip. Returns its id, or nil if there's none or its image or rich text is gone.
    func undoDelete() -> UUID? {
        guard let last = deletions.popLast(), !last.hasPayload || store.hasPayload(last.clip.id) else { return nil }
        change { $0.restore(last.clip, order: last.order) }
        return last.clip.id
    }

    /// Saves, and removes deleted clips for good. For quitting.
    func finish() {
        for deletion in deletions { erase(deletion.clip.id) }
        deletions = []
        saveNow()
    }

    public func saveNow() {
        do { try store.save(history.clips); saveError = nil } catch { saveError = error.localizedDescription }
    }

    public func add(_ content: ClipContent, source: String?) {
        guard !content.isEmpty else { return }
        let clip = Clip(content: content, source: source)
        if content.needsPayload, !history.clips.contains(where: { $0.fingerprint == clip.fingerprint }) {
            do { try store.savePayload(content, id: clip.id) } catch { saveError = error.localizedDescription; return }
        }
        change { $0.add(clip) }
    }

    public func content(of clip: Clip) -> ClipContent {
        (try? store.loadPayload(clip.id)) ?? ClipContent(text: clip.text.isEmpty ? nil : clip.text, files: clip.files)
    }

    func thumbnail(of clip: Clip) async -> NSImage? {
        if let image = thumbnails.object(forKey: clip.id as NSUUID) { return image }
        let store = store, id = clip.id
        let loaded = await Task.detached { () -> (CGImage, NSSize)? in
            guard let png = try? store.loadPayload(id).png,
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

    public func importFromCopyQ(progress: @escaping @Sendable (Int, Int) -> Void) async throws -> String {
        let store = store
        let output = try await Task.detached { () -> CopyQImport.Output in
            let output = try CopyQImport().read(progress: progress)
            for item in output.items where item.content.needsPayload { try store.savePayload(item.content, id: item.clip.id) }
            return output
        }.value
        var result = History.ImportResult()
        change { result = $0.merge(output.items.map(\.clip)) }
        let kept = Set(history.clips.map(\.id))
        for item in output.items where !kept.contains(item.clip.id) { store.deletePayload(item.clip.id) }
        saveNow()
        var parts = ["\(result.added) clips imported."]
        if result.merged > 0 { parts.append("\(result.merged) duplicates merged.") }
        if result.overLimit > 0 { parts.append("\(result.overLimit) oldest clips dropped, over your limit.") }
        if output.unsupported > 0 { parts.append("\(output.unsupported) couldn't be read.") }
        return parts.joined(separator: " ")
    }
}
