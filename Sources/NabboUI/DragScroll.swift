import AppKit
import SwiftUI

/// Follows the pointer while a clip is dragged: scrolls the list when the pointer is near or past
/// its top or bottom, and moves the clip along. SwiftUI doesn't scroll during a drag, and drop
/// callbacks don't fire for rows that scroll under a still pointer.
struct DragScroll: NSViewRepresentable {
    let model: PopupModel

    final class Probe: NSView {
        var task: Task<Void, Never>?
        var dragging: UUID?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ view: Probe, context: Context) {
        guard view.dragging != model.dragging else { return }
        view.dragging = model.dragging
        view.task?.cancel()
        view.task = model.dragging.map { id in Task { [weak view, model] in await Self.follow(id, model, view) } }
    }

    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.task?.cancel() }

    private static func follow(_ id: UUID, _ model: PopupModel, _ view: Probe?) async {
        var start: CGFloat?
        var last = ContinuousClock.now
        while !Task.isCancelled, model.dragging == id {
            guard let mouse = model.pointer(), let scroll = view?.enclosingScrollView, let window = scroll.window,
                  let document = scroll.documentView else { break }
            let now = ContinuousClock.now
            let elapsed = min((now - last) / .seconds(1), 0.05)
            last = now

            let clip = scroll.contentView
            let inClip = clip.convert(window.convertPoint(fromScreen: mouse), from: nil)
            // From the top of the list's visible part, downwards.
            let y = clip.isFlipped ? inClip.y - clip.bounds.minY : clip.bounds.maxY - inClip.y
            let from = start ?? y
            start = from
            let speed = speed(at: y, from: from, height: clip.bounds.height)
            if speed != 0, !model.dragIsAtEnd(down: speed > 0) {
                let end = max(0, document.frame.height - clip.bounds.height)
                let top = min(max(clip.bounds.minY + speed * elapsed, 0), end)
                if top != clip.bounds.minY {
                    clip.scroll(to: NSPoint(x: clip.bounds.minX, y: top))
                    scroll.reflectScrolledClipView(clip)
                }
            }
            // Animated rows that scroll off screen keep reporting a place they only passed through.
            withAnimation(speed == 0 ? .snappy : nil) { model.drag(to: model.shown.minY + min(max(y, 0), clip.bounds.height)) }
            try? await Task.sleep(for: .milliseconds(16))
        }
        // Also when the drag was cancelled or ended outside the popup.
        if !Task.isCancelled, model.dragging == id { model.dragging = nil }
    }

    /// Points per second, negative to scroll up. Faster the further the pointer goes.
    /// A clip picked up near an edge doesn't scroll until it's dragged towards that edge.
    static func speed(at y: CGFloat, from start: CGFloat, height: CGFloat) -> CGFloat {
        let zone = min(44, height / 4)
        func speed(_ depth: CGFloat) -> CGFloat { 120 + 1100 * min(depth / (zone * 2), 1) }
        if y < zone, y < start - 4 { return -speed(zone - y) }
        if y > height - zone, y > start + 4 { return speed(y - (height - zone)) }
        return 0
    }
}
