import SwiftUI
import DesertAntUI

/// Swarm's loading indicator: the Desert Ant mark with the brand's chase lighting one cell at a time.
/// With Reduce Motion, the mark pulses in place instead.
struct Loading: View {
    enum Size { case mini, small, medium, large }
    var size: Size = .medium
    var label: String?
    /// Off, the mark stops lighting cells, for a loader kept in place while it's faded out.
    var running = true

    var body: some View {
        VStack(spacing: Space.m) {
            MarkChase(running: running)
                .frame(width: width, height: width * 23 / 21)
                .foregroundStyle(.secondary)
                .accessibilityLabel(label ?? "Loading")
            if let label {
                Text(label).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    /// The glyph's width, kept small so the mark reads as a hint that work is underway.
    private var width: CGFloat {
        switch size {
        case .mini: 9
        case .small: 12
        case .medium: 16
        case .large: 22
        }
    }
}

/// The mark's seven cells lit in turn like the brand's `chase` loader: one lap in 1.54s.
struct MarkChase: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var running = true

    /// When each cell lights, as a fraction of the lap: the brand loader's delays divided by the 1.54s lap.
    private static let delay: [Double] = [0.66, 0, 1.32, 0.22, 1.10, 0.44, 0.88].map { $0 / 1.54 }
    private static let lap = 1.54

    var body: some View {
        TimelineView(.animation(paused: !running)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            Canvas { gc, size in
                let cells = DA.MarkGeometry.cells
                let box = cells.dropFirst().reduce(cells[0]) { $0.union($1) }
                let sx = size.width / box.width, sy = size.height / box.height
                for (i, c) in cells.enumerated() {
                    let rect = CGRect(x: (c.minX - box.minX) * sx, y: (c.minY - box.minY) * sy,
                                      width: c.width * sx, height: c.height * sy)
                    gc.opacity = opacity(cell: i, at: t)
                    gc.fill(Path(rect), with: .foreground)
                }
            }
        }
        .accessibilityElement()
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func opacity(cell i: Int, at t: Double) -> Double {
        if reduceMotion { return 0.45 + 0.35 * (0.5 + 0.5 * sin(t * 2 * .pi / 2.4)) }
        var k = (t / Self.lap - Self.delay[i]).truncatingRemainder(dividingBy: 1)
        if k < 0 { k += 1 }
        let low = 0.22
        if k < 0.08 { return low + (1 - low) * ease(k / 0.08) }
        if k < 0.4 { return 1 - (1 - low) * ease((k - 0.08) / 0.32) }
        return low
    }

    private func ease(_ x: Double) -> Double { x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2 }
}
