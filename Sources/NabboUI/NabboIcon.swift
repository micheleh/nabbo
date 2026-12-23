import SwiftUI

/// Peek, the creature that just nabbed a page.
/// Shared by the welcome screen and the bundle icon generator.
public struct NabboIcon: View {
    private static let ink = Color(.sRGB, red: 0.125, green: 0.114, blue: 0.239)
    private static let yellow = Color(.sRGB, red: 1, green: 0.769, blue: 0.18)
    private static let line = Color(.sRGB, red: 0.839, green: 0.816, blue: 0.925)

    public init() {}

    public var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            // Apple's icon grid leaves a margin around the tile.
            let tile = side * 0.81
            ZStack {
                RoundedRectangle(cornerRadius: tile * 0.232, style: .continuous).fill(Self.yellow)
                    .shadow(color: .black.opacity(0.22), radius: side * 0.015, y: side * 0.012)
                Canvas { context, size in
                    context.scaleBy(x: size.width / 1024, y: size.height / 1024)
                    Self.draw(in: context)
                }
            }
            .frame(width: tile, height: tile)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    /// Draws on a 1024-point square.
    private static func draw(in context: GraphicsContext) {
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat, _ color: Color) {
            context.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: radius), with: .color(color))
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: Color) {
            context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(color))
        }
        let head = Path { p in
            p.move(to: CGPoint(x: 202, y: 700))
            p.addLine(to: CGPoint(x: 202, y: 520))
            p.addArc(center: CGPoint(x: 512, y: 520), radius: 310, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            p.addLine(to: CGPoint(x: 822, y: 700))
            p.closeSubpath()
        }
        context.fill(head, with: .color(ink))
        dot(398, 430, 92, .white); dot(626, 430, 92, .white)
        dot(416, 456, 46, ink); dot(608, 456, 46, ink)
        box(142, 584, 740, 310, 60, .white)
        box(262, 722, 500, 40, 20, line); box(262, 806, 340, 40, 20, line)
        box(246, 520, 124, 150, 62, ink); box(654, 520, 124, 150, 62, ink)
    }
}
