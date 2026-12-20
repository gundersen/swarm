import SwiftUI

/// The small mark next to a session: a thin spinning ring while working, a pulsing dot when it needs you, nothing when idle.
struct StatusIndicator: View {
    let state: AgentState
    var size: CGFloat = 14
    /// False while laid out but hidden, so nothing animates out of sight.
    var running = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch state {
            case .working:
                WorkingRing(size: size, running: running)
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
            case .needsYou:
                if running && !reduceMotion {
                    Circle()
                        .fill(Theme.attention)
                        .frame(width: size * 0.6, height: size * 0.6)
                        .phaseAnimator([1.0, 0.55]) { dot, phase in dot.opacity(phase) } animation: { _ in
                            .easeInOut(duration: 1.1)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.4)))
                } else {
                    Circle()
                        .fill(Theme.attention)
                        .frame(width: size * 0.6, height: size * 0.6)
                }
            case .idle, .none:
                EmptyView()
            }
        }
        .frame(width: size, height: size)
        .animation(Motion.quick, value: state)
        .accessibilityLabel(state.label)
    }
}

/// A thin partial arc turning once a second.
private struct WorkingRing: View {
    let size: CGFloat
    let running: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The angle comes from the clock, not a repeating animation: a repeating rotation started
    /// again while one still ran added up, and the ring spun faster each time the badge came back.
    /// Paused while hidden, so it costs nothing out of sight.
    var body: some View {
        TimelineView(.animation(paused: !running || reduceMotion)) { context in
            let angle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.18), lineWidth: 1.6)
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(Color.secondary, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .rotationEffect(.degrees(angle))
            }
        }
        .frame(width: size, height: size)
    }
}

/// A word next to the indicator, for places with room: "Working", "Needs you", or what the agent is doing now.
struct StatusBadge: View {
    let state: AgentState
    var detail: String? = nil
    var running = true
    var body: some View {
        if state == .needsYou || state == .working {
            let label = state == .working ? (detail.flatMap { $0.isEmpty ? nil : $0 } ?? state.label) : state.label
            HStack(spacing: Space.xs + 2) {
                StatusIndicator(state: state, size: 12, running: running)
                Text(label)
                    .monospacedDigit()
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .animation(running ? Motion.quick : nil, value: label)
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(state == .needsYou ? Theme.attention : .secondary)
            .transition(Motion.appear)
        }
    }
}
