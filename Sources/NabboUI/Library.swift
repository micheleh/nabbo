import AppKit
import NabboCore
import Observation

/// The live history: applies changes and saves them.
@Observable
public final class Library {
    public private(set) var history: History
    public private(set) var saveError: String?
    @ObservationIgnored let store: Store
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private let thumbnails = NSCache<NSUUID, NSImage>()

    public init(store: Store, limit: Int) throws {
        self.store = store
        history = History(clips: try store.load(), limit: limit)
        thumbnails.countLimit = 200
    }

    public func change(_ body: (inout History) -> Void) {
        let before = Set(history.clips.map(\.id))
        body(&history)
        for id in before.subtracting(history.clips.map(\.id)) { store.deletePayload(id) }
        pendingSave?.cancel()
        pendingSave = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { saveNow() }
        }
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
        let cg = await Task.detached { () -> CGImage? in
            guard let png = try? store.loadPayload(id).png,
                  let source = CGImageSourceCreateWithData(png as CFData, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 640,
            ] as CFDictionary)
        }.value
        guard let cg else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width / 2, height: cg.height / 2))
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
