import SwiftUI

/// The Desert Ant mark, drawn in the surrounding text color.
struct DesertAntMark: View {
    var size: CGFloat = 12

    var body: some View {
        Ant()
            .fill(.foreground)
            .frame(width: size, height: size)
            .accessibilityLabel("Desert Ant")
    }
}

extension DesertAntMark {
    /// The mark as an image for toolbar buttons, so the whole button takes taps.
    nonisolated static func image(size: CGFloat) -> Image {
        Image(size: CGSize(width: size, height: size)) { context in
            context.fill(Ant().path(in: CGRect(x: 0, y: 0, width: size, height: size)), with: .foreground)
        }
    }
}

private struct Ant: Shape {
    /// The rectangles of the brand's mark-isolated.svg (viewBox 0 0 40 38) as x, y, width, height:
    /// the body, then the three pairs of legs.
    private static let blocks: [CGRect] = [
        CGRect(x: 17.9, y: 7.5, width: 4.2, height: 23),
        CGRect(x: 22.1, y: 16.72, width: 4.2, height: 4.43),
        CGRect(x: 13.7, y: 16.72, width: 4.2, height: 4.43),
        CGRect(x: 26.3, y: 12.43, width: 4.2, height: 4.42),
        CGRect(x: 9.5, y: 12.43, width: 4.2, height: 4.42),
        CGRect(x: 26.3, y: 21.15, width: 4.2, height: 4.42),
        CGRect(x: 9.5, y: 21.15, width: 4.2, height: 4.42),
    ]
    /// The blocks' bounds: 21 by 23, centered.
    private static let bounds = CGRect(x: 9.5, y: 7.5, width: 21, height: 23)
    /// How much of the rect's height the mark takes, leaving the inset an SF Symbol has, so it
    /// sits at the size of the symbols beside it.
    private static let fill: CGFloat = 0.8

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / Self.bounds.width, rect.height / Self.bounds.height) * Self.fill
        let ox = rect.midX - Self.bounds.midX * scale
        let oy = rect.midY - Self.bounds.midY * scale
        var p = Path()
        for b in Self.blocks {
            p.addRect(CGRect(x: ox + b.minX * scale, y: oy + b.minY * scale,
                             width: b.width * scale, height: b.height * scale))
        }
        return p
    }
}
