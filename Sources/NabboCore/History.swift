import Foundation

/// The ordered list of clips. Pinned clips always come before recent ones.
public struct History: Equatable, Sendable {
    public static let defaultLimit = 500

    public private(set) var clips: [Clip]
    /// How many clips to keep. Pinned and tagged clips don't count and are never trimmed.
    public private(set) var limit: Int

    public init(clips: [Clip] = [], limit: Int = History.defaultLimit) {
        self.clips = Self.pinnedFirst(clips)
        self.limit = max(1, limit)
    }

    public var pinnedCount: Int { clips.prefix { $0.pinned }.count }
    public var newestRecent: Clip? { clips.first { !$0.pinned } }

    /// Adds a new clip at the top of the recent ones, or brings an equal one back there.
    /// Returns true if the clip is new.
    @discardableResult
    public mutating func add(_ clip: Clip) -> Bool {
        if let i = clips.firstIndex(where: { $0.fingerprint == clip.fingerprint }) {
            if clip.hidden { clips[i].maskIfUndecided() }
            if !clips[i].pinned {
                let old = clips.remove(at: i)
                clips.insert(old, at: pinnedCount)
            }
            return false
        }
        var new = clip
        new.pinned = false
        clips.insert(new, at: pinnedCount)
        trim()
        return true
    }

    /// A newly pinned clip goes last among the pinned ones, so their shortcuts don't
    /// shift. An unpinned one goes first among the recent ones.
    public mutating func setPinned(_ pinned: Bool, id: UUID) {
        guard let i = index(id), clips[i].pinned != pinned else { return }
        var clip = clips.remove(at: i)
        let place = pinnedCount
        clip.pinned = pinned
        clips.insert(clip, at: place)
        trim()
    }

    public mutating func setTags(_ tags: [String], id: UUID) {
        guard let i = index(id) else { return }
        clips[i].tags = Clip.cleanTags(tags)
        trim()
    }

    public mutating func setHidden(_ hidden: Bool, id: UUID) {
        guard let i = index(id) else { return }
        clips[i].setHidden(hidden)
    }

    public mutating func delete(_ id: UUID) { clips.removeAll { $0.id == id } }

    /// Puts a deleted clip back where it was in `order`, the ids from before it was deleted, or as
    /// near as the list now allows. If the same content was copied again meanwhile, the two become
    /// one, as if it had never been deleted. Nothing is trimmed, so undoing can't cost another clip.
    public mutating func restore(_ clip: Clip, order: [UUID]) {
        guard index(clip.id) == nil else { return }
        var clip = clip
        if let i = clips.firstIndex(where: { $0.fingerprint == clip.fingerprint }) {
            let copy = clips.remove(at: i)
            clip.tags = Clip.cleanTags(clip.tags + copy.tags)
            clip.mergeHidden(from: copy)
            // Copying moves a recent clip up, but leaves a pinned one in its place.
            if copy.pinned || !clip.pinned {
                clip.pinned = copy.pinned
                clips.insert(clip, at: i)
                return
            }
        }
        clips.insert(clip, at: place(for: clip, order: order))
    }

    /// The place in the clip's group that puts the fewest clips on the wrong side of it.
    private func place(for clip: Clip, order: [UUID]) -> Int {
        let group = clip.pinned ? 0..<pinnedCount : pinnedCount..<clips.count
        guard let old = order.firstIndex(of: clip.id) else { return group.lowerBound }
        let above = Set(order[..<old]), below = Set(order[(old + 1)...])
        var wrong = clips[group].count { above.contains($0.id) }
        // With nothing above it before, it goes under any newer clips.
        let wasFirst = wrong == 0
        var best = (place: group.lowerBound, wrong: wrong)
        for i in group {
            if above.contains(clips[i].id) { wrong -= 1 } else if below.contains(clips[i].id) { wrong += 1 }
            if wrong < best.wrong || (wasFirst && wrong == best.wrong) { best = (i + 1, wrong) }
        }
        return best.place
    }

    /// Moves a clip to another's place. Does nothing across the pinned/recent boundary.
    public mutating func move(_ id: UUID, toPlaceOf target: UUID) {
        guard let from = index(id), let to = index(target), from != to,
              clips[from].pinned == clips[to].pinned else { return }
        clips.insert(clips.remove(at: from), at: to)
    }

    public mutating func setLimit(_ limit: Int) {
        self.limit = max(1, limit)
        trim()
    }

    public struct ImportResult: Equatable, Sendable {
        public var added = 0, merged = 0, overLimit = 0
        public init(added: Int = 0, merged: Int = 0, overLimit: Int = 0) {
            self.added = added; self.merged = merged; self.overLimit = overLimit
        }
    }

    /// Appends imported clips in their own order, after what's already here. A clip
    /// that already exists isn't repeated: it gains the imported tags and pin.
    public mutating func merge(_ incoming: [Clip], expandLimit: Bool = false) -> ImportResult {
        var result = ImportResult()
        var all = clips
        var places = Dictionary(all.enumerated().map { ($1.fingerprint, $0) }, uniquingKeysWith: { a, _ in a })
        for clip in incoming {
            if let i = places[clip.fingerprint] {
                all[i].tags = Clip.cleanTags(all[i].tags + clip.tags)
                all[i].pinned = all[i].pinned || clip.pinned
                if clip.hidden { all[i].maskIfUndecided() }
                result.merged += 1
            } else {
                places[clip.fingerprint] = all.count
                all.append(clip)
                result.added += 1
            }
        }
        clips = Self.pinnedFirst(all)
        if expandLimit {
            limit = max(limit, clips.count { !$0.pinned && $0.tags.isEmpty })
        }
        let before = clips.count
        trim()
        result.overLimit = before - clips.count
        return result
    }

    /// Every word must match the value, a tag or the source. "#word" matches tag
    /// beginnings only, unless a value itself starts with it (such as a color).
    /// The value of a hidden clip isn't searched.
    public func search(_ query: String) -> [Clip] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return clips }
        return clips.filter { clip in
            let value = clip.hidden ? "" : clip.text + " " + clip.files.joined(separator: " ")
            return words.allSatisfy { word in
                if word.hasPrefix("#") {
                    let name = String(word.dropFirst())
                    return name.isEmpty ? !clip.tags.isEmpty
                        : clip.tags.contains { $0.range(of: name, options: [.caseInsensitive, .anchored]) != nil }
                        || value.range(of: word, options: [.caseInsensitive, .anchored]) != nil
                }
                return value.localizedCaseInsensitiveContains(word)
                    || clip.tags.contains { $0.localizedCaseInsensitiveContains(word) }
                    || clip.source?.localizedCaseInsensitiveContains(word) == true
                    || clip.kind.rawValue.caseInsensitiveCompare(word) == .orderedSame
            }
        }
    }

    public var allTags: [String] {
        Clip.cleanTags(clips.flatMap(\.tags)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private func index(_ id: UUID) -> Int? { clips.firstIndex { $0.id == id } }

    private mutating func trim() {
        var kept = 0
        clips = clips.filter { clip in
            if clip.pinned || !clip.tags.isEmpty { return true }
            kept += 1
            return kept <= limit
        }
    }

    private static func pinnedFirst(_ clips: [Clip]) -> [Clip] {
        clips.filter(\.pinned) + clips.filter { !$0.pinned }
    }
}
