import SwiftUI

/// Antigravity's arch mark, drawn in the surrounding text color.
struct AntigravityMark: View {
    var size: CGFloat = 12

    var body: some View {
        Arch()
            .fill(.foreground)
            .frame(width: size, height: size)
            .accessibilityLabel("Antigravity")
    }
}

extension AntigravityMark {
    /// The mark as an image for toolbar buttons, so the whole button takes taps.
    nonisolated static func image(size: CGFloat) -> Image {
        Image(size: CGSize(width: size, height: size)) { context in
            context.fill(Arch().path(in: CGRect(x: 0, y: 0, width: size, height: size)), with: .foreground)
        }
    }
}

private struct Arch: Shape {
    func path(in rect: CGRect) -> Path {
        // Coordinates from the official 600x600 mark, inset slightly so the outer curves stay clear of the bounds.
        let side = min(rect.width, rect.height)
        let scale = side / 620
        let ox = rect.midX - 301 * scale
        let oy = rect.midY - 304 * scale
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * scale, y: oy + y * scale) }

        var p = Path()
        p.move(to: pt(543.8, 563.8))
        p.addCurve(to: pt(581.5, 526.1), control1: pt(577.3, 588.9), control2: pt(627.5, 572.2))
        p.addCurve(to: pt(300.9, 23.6), control1: pt(443.3, 392.1), control2: pt(472.6, 23.6))
        p.addCurve(to: pt(20.4, 526.1), control1: pt(129.2, 23.6), control2: pt(158.5, 392.1))
        p.addCurve(to: pt(58.0, 563.8), control1: pt(-30.0, 576.4), control2: pt(24.6, 589.0))
        p.addCurve(to: pt(300.8, 320.9), control1: pt(187.8, 475.8), control2: pt(179.4, 320.9))
        p.addCurve(to: pt(543.8, 563.8), control1: pt(422.2, 320.9), control2: pt(413.8, 475.9))
        p.closeSubpath()
        return p
    }
}
