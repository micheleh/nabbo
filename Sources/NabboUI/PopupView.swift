import NabboCore
import SwiftUI
import UniformTypeIdentifiers

public struct PopupView: View {
    @Bindable var model: PopupModel
    @FocusState private var focus: PopupModel.Focus?

    public init(model: PopupModel) { self.model = model }

    public var body: some View {
        let clips = model.clips
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search, or type # for tags", text: $model.query)
                    .textFieldStyle(.plain).font(.title3).focused($focus, equals: .search)
                if !model.query.isEmpty {
                    Button { model.query = ""; focus = .search } label: {
                        Image(systemName: "xmark.circle.fill")
                    }.buttonStyle(.plain).foregroundStyle(.secondary).help("Clear search")
                }
                if let clipboard = model.clipboard {
                    Button(action: model.togglePause) {
                        if clipboard.paused {
                            Label("Paused", systemImage: "play.fill").font(.callout).foregroundStyle(.orange)
                        } else {
                            Image(systemName: "pause.circle")
                        }
                    }
                    .buttonStyle(.plain).help(clipboard.paused ? "Resume recording" : "Pause recording")
                    .accessibilityLabel(clipboard.paused ? "Resume recording" : "Pause recording")
                    Button(action: model.openSettings) { Image(systemName: "gearshape") }
                        .buttonStyle(.plain).help("Settings (⌘,)").accessibilityLabel("Settings")
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 13)
            .contentShape(.rect).gesture(WindowDragGesture())
            Divider()
            if clips.isEmpty { empty } else { list(clips) }
            if model.editingTags, let clip = model.selected { Divider(); tagEditor(clip) }
            Divider()
            footer(empty: clips.isEmpty).contentShape(.rect).gesture(WindowDragGesture())
        }
        .background(.regularMaterial)
        .clipShape(.rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.separator))
        .onDrop(of: [.data], delegate: Reorder(model: model))
        .onChange(of: clips.map(\.id)) { model.reconcileSelection() }
        .onChange(of: model.focus) { focus = model.focus }
        .onAppear { focus = model.focus }
    }

    private var empty: some View {
        let searching = !model.query.isEmpty
        let paused = model.clipboard?.paused == true
        let denied = model.clipboard?.denied == true
        return ContentUnavailableView {
            if searching { Label("No matching clips", systemImage: "magnifyingglass") }
            else if paused { Label("Recording paused", systemImage: "pause.circle") }
            else if denied { Label("Clipboard access is off", systemImage: "lock") }
            else { Label("Copy something to start", systemImage: "doc.on.clipboard") }
        } description: {
            if searching { Text("Try another word or tag.") }
            else if paused { Text("Copies made while paused stay out of your history.") }
            else if denied { Text("Allow Nabbo to read the clipboard in System Settings.") }
            else { Text("Copy text, a link, an image or a file. Allow clipboard access if macOS asks.") }
        } actions: {
            if searching { Button("Clear Search") { model.query = "" } }
            else if paused { Button("Resume Recording", action: model.togglePause) }
            else { Button(denied ? "View Settings" : "Import from CopyQ…", action: model.openSettings) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list(_ clips: [Clip]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(clips.enumerated()), id: \.element.id) { i, clip in
                        VStack(alignment: .leading, spacing: 1) {
                            if i == 0 || clips[i - 1].pinned != clip.pinned {
                                Text(clip.pinned ? "Pinned" : "Recent").font(.caption).foregroundStyle(.secondary)
                                    .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 2)
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.heading = $0 }
                            }
                            ClipRow(model: model, clip: clip, number: i < 9 ? i + 1 : nil)
                        }
                        // onScrollTargetVisibilityChange misses some programmatic scrolls, so rows are measured.
                        .onGeometryChange(for: PopupModel.Row.self) { row in
                            PopupModel.Row(index: i, count: clips.count, frame: row.frame(in: .named("rows")))
                        } action: { model.rows[clip.id] = $0 }
                        .id(clip.id)
                    }
                }
                .padding(6)
                .coordinateSpace(.named("rows"))
                .onGeometryChange(for: [UUID].self) { _ in clips.map(\.id) } action: { model.laidOut = $0 }
                .background(DragScroll(model: model))
            }
            .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, shown in model.shown = shown }
            .onChange(of: model.scroll, initial: true) {
                guard let (id, anchor) = model.scrollTarget else { return }
                proxy.scrollTo(id, anchor: anchor)
                // Row heights above aren't known until they're laid out, so settle once more.
                Task { proxy.scrollTo(id, anchor: anchor) }
            }
        }
    }

    private func tagEditor(_ clip: Clip) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !clip.tags.isEmpty {
                Flow { ForEach(clip.tags, id: \.self) { tag in TagLabel(tag: tag) { model.removeTag(tag) } } }
            }
            HStack {
                TextField("Add a tag", text: $model.newTag).textFieldStyle(.roundedBorder).focused($focus, equals: .tags)
                    .onChange(of: model.newTag) { if model.newTag.contains(",") { model.addTypedTags() } }
                Button("Done") { model.finishTags() }
            }
            let typed = model.newTag.trimmingCharacters(in: .whitespaces)
            let known = model.library.history.allTags.filter { tag in
                !clip.tags.contains(tag) && (typed.isEmpty || tag.localizedCaseInsensitiveContains(typed))
            }.prefix(6)
            if !known.isEmpty {
                Flow { ForEach(known, id: \.self) { tag in
                    Button(tag) { model.newTag = tag; model.addTypedTags() }.controlSize(.small)
                } }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func footer(empty: Bool) -> some View {
        HStack(spacing: 14) {
            if let error = model.library.saveError {
                Label("Changes not saved. \(error)", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red).help(error)
                Button("Retry") { model.library.saveNow() }.buttonStyle(.link).fixedSize()
            } else if model.copyFailed {
                Text("Couldn’t copy this clip. Try another one.").foregroundStyle(.red)
            } else if model.showsUndoHint {
                Text("Clip deleted").foregroundStyle(.secondary); hint("⌘Z", "Undo")
            } else if model.editingTags {
                hint("↵", "Add"); hint("⌫", "Remove last"); hint("esc", "Done")
            } else if model.clipboard?.denied == true {
                Button("Clipboard access is off. View Settings…", action: model.openSettings).buttonStyle(.link)
            } else if empty {
                hint("⌘,", "Settings")
            } else if !model.willPaste {
                hint("↵", "Copy"); hint("⇧↵", "Plain text")
                Text("Then press ⌘V to paste").foregroundStyle(.secondary)
                Spacer()
                Button("Paste Settings…", action: model.openSettings).buttonStyle(.link)
            } else {
                // With text in the search, ⌘⌫ edits it. In a narrow window there's no room.
                if model.query.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) { clipHints; hint("⌘⌫", "Delete") }
                        HStack(spacing: 14) { clipHints }
                    }
                } else { clipHints }
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1).font(.caption).padding(.horizontal, 16).padding(.vertical, 8)
    }

    @ViewBuilder private var clipHints: some View {
        hint("↵", "Paste"); hint("⇧↵", "Plain text"); hint("⌘P", model.selected?.pinned == true ? "Unpin" : "Pin")
        hint("⌘T", "Tags"); hint("⌥↑↓", "Move")
        if let clip = model.selected, clip.hidden {
            hint("⌘R", model.revealed.contains(clip.id) ? "Hide again" : "Reveal"); hint("⌘H", "Stop hiding")
        } else { hint("⌘H", "Hide value") }
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) { Text(key).foregroundStyle(.primary); Text(label).foregroundStyle(.secondary) }.fixedSize()
    }
}

struct ClipRow: View {
    let model: PopupModel
    let clip: Clip
    let number: Int?
    @State private var image: NSImage?
    @State private var eye = CGRect.zero
    @State private var pin = CGRect.zero

    private var isSelected: Bool { model.selection == clip.id }
    private var isMasked: Bool { clip.hidden && !model.revealed.contains(clip.id) }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "line.3.horizontal").font(.caption).foregroundStyle(.tertiary).frame(height: 18)
                .contentShape(.rect).help("Drag to reorder")
                .onDrag {
                    model.dragging = clip.id
                    // Not text, or the search field would take the drop.
                    let item = NSItemProvider()
                    item.registerDataRepresentation(forTypeIdentifier: UTType.data.identifier, visibility: .ownProcess) { done in
                        done(Data(), nil); return nil
                    }
                    return item
                }
            VStack(alignment: .leading, spacing: 4) {
                if isMasked {
                    Text("••••••••••••").foregroundStyle(.secondary).accessibilityLabel("Hidden value")
                } else { value }
                if !clip.tags.isEmpty { Flow { ForEach(clip.tags, id: \.self) { TagLabel(tag: $0) } } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                if clip.hidden {
                    Button { model.toggleReveal(clip) } label: {
                        Image(systemName: isMasked ? "eye.slash" : "eye").frame(width: 22, height: 18).contentShape(.rect)
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("row")) } action: { eye = $0 }
                    .buttonStyle(.plain).help(isMasked ? "Reveal (⌘R)" : "Hide again (⌘R)")
                    .accessibilityLabel(isMasked ? "Reveal value" : "Hide value again")
                }
                if clip.pinned {
                    Button { model.togglePin(clip) } label: {
                        Image(systemName: "pin.fill").frame(width: 22, height: 18).contentShape(.rect)
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("row")) } action: { pin = $0 }
                    .buttonStyle(.plain).help("Unpin (⌘P)").accessibilityLabel("Unpin")
                }
                if let source = clip.source { Text(source).lineLimit(1) }
                if let number { Text("⌘\(number)").monospacedDigit() }
            }
            .font(.caption).foregroundStyle(.secondary).frame(height: 18)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 9))
        .contentShape(.rect)
        .coordinateSpace(.named("row"))
        // Double-clicking the eye or the pin must not paste the clip.
        .gesture(SpatialTapGesture(count: 2).onEnded { tap in
            let onButton = clip.hidden && eye.contains(tap.location) || clip.pinned && pin.contains(tap.location)
            if !onButton { model.paste(clip, false) }
        })
        .simultaneousGesture(TapGesture().onEnded { model.select(clip.id) })
        .contextMenu {
            Button(model.willPaste ? "Paste" : "Copy") { model.paste(clip, false) }
            Button(model.willPaste ? "Paste as Plain Text" : "Copy as Plain Text") { model.paste(clip, true) }
            Divider()
            Button(clip.pinned ? "Unpin" : "Pin") { model.togglePin(clip) }
            Button("Edit Tags…") { model.editTags(clip) }
            Button(clip.hidden ? "Stop Hiding Value" : "Hide Value") { model.toggleHidden(clip) }
            Divider()
            Button("Delete", role: .destructive) { model.delete(clip) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var value: some View {
        // Enough to read a long clip when it's selected, without laying out megabytes.
        let text = String(clip.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(isSelected ? 4000 : 600))
        let lines = isSelected ? 40 : 3
        switch clip.kind {
        case .image:
            Group {
                if let image {
                    Image(nsImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 5))
                        // Large images shrink to fit, small ones keep their size.
                        .frame(maxWidth: min(image.size.width, 480), maxHeight: min(image.size.height, 270), alignment: .leading)
                } else {
                    RoundedRectangle(cornerRadius: 5).fill(.quaternary).frame(width: 360, height: 270)
                }
            }
            .task(id: clip.id) { image = await model.library.thumbnail(of: clip) }
            .accessibilityLabel("Image")
        case .color:
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 4).fill(Color(hex: text) ?? .clear).stroke(.separator).frame(width: 44, height: 18)
                Text(text).font(.callout.monospaced())
            }
        case .file:
            VStack(alignment: .leading, spacing: 2) {
                ForEach(clip.files.prefix(isSelected ? 20 : 3), id: \.self) { path in
                    Label { Text(URL(filePath: path).lastPathComponent) } icon: {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 16, height: 16)
                    }
                }
                if clip.files.count > 3, !isSelected { Text("and \(clip.files.count - 3) more").foregroundStyle(.secondary) }
            }
        case .code: Text(text).font(.callout.monospaced()).lineLimit(lines)
        case .link: Text(text).foregroundStyle(.link).lineLimit(lines)
        case .text: Text(text).lineLimit(lines)
        }
    }
}

/// Accepts a dragged clip anywhere in the popup. DragScroll has already moved it into place.
private struct Reorder: DropDelegate {
    let model: PopupModel

    func validateDrop(info: DropInfo) -> Bool { model.dragging != nil }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { model.dragging = nil; return true }
}

struct TagLabel: View {
    let tag: String
    var remove: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            Text(tag).lineLimit(1)
            if let remove {
                Button(action: remove) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                    .buttonStyle(.plain).accessibilityLabel("Remove \(tag)")
            }
        }
        .font(.caption).padding(.horizontal, 7).padding(.vertical, 2)
        .foregroundStyle(.purple).background(.purple.opacity(0.14), in: .rect(cornerRadius: 5))
    }
}

/// Lays its views out in lines, wrapping like text.
struct Flow: Layout {
    var spacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(frame.size))
        }
    }

    private func frames(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        return subviews.map { view in
            var size = view.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            defer { x += size.width + spacing; line = max(line, size.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}

extension Color {
    init?(hex: String) {
        var digits = hex.dropFirst().map(String.init)
        if digits.count == 3 { digits = digits.flatMap { [$0, $0] } }
        guard digits.count == 6 || digits.count == 8, let v = UInt32(digits.joined(), radix: 16) else { return nil }
        let rgba = digits.count == 6 ? v << 8 | 0xFF : v
        self.init(.sRGB, red: Double(rgba >> 24) / 255, green: Double(rgba >> 16 & 0xFF) / 255,
                  blue: Double(rgba >> 8 & 0xFF) / 255, opacity: Double(rgba & 0xFF) / 255)
    }
}
