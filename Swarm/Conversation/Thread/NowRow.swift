import SwiftUI

/// What the agent is doing right now, under the thread while it works: the step or thought in
/// words, the command it runs or the end of its thought, and the turn's time, tokens and step.
/// When it goes quiet while thinking or writing, it says so and offers its terminal.
struct NowRow: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let activity = TurnActivity.make(blocks: conversation.blocks, status: conversation.status)
            let quiet = context.date.timeIntervalSince(max(conversation.movedAt, activity.since ?? .distantPast))
            if !activity.isStep, quiet >= TurnActivity.quietAfter {
                QuietCard(activity: activity, quiet: quiet, now: context.date, agent: conversation.agent.shortName,
                          showTerminal: { withAnimation(Motion.gentle) { model.chosenModes[conversation.session.id] = .terminal } },
                          interrupt: { Task { await conversation.press("Escape") } })
            } else {
                Live(activity: activity, now: context.date, agent: conversation.agent.shortName)
            }
        }
    }

    /// How far the lines under the title sit in: the icon's column and the gap after it, so
    /// they start where the title does at every text size.
    static var indent: CGFloat { iconWidth + ChatStyle.space(Space.s) }
    static var iconWidth: CGFloat { ChatStyle.size(16) }

    /// The meta line's parts after the turn's clock, which leads it: tokens and steps.
    static func facts(_ activity: TurnActivity, now: Date) -> [String] {
        var parts: [String] = []
        if let tokens = activity.tokens { parts.append(tokens) }
        if activity.isStep { parts.append("Step \(activity.steps)") } else if activity.steps > 0 {
            parts.append(activity.steps == 1 ? "1 step" : "\(activity.steps) steps")
        }
        return parts
    }

    private struct Live: View {
        let activity: TurnActivity
        let now: Date
        let agent: String
        /// The newest thought shows its last sentences; a tap shows all of it.
        @State private var showsWholeThought = false
        /// The least room under the facts for the command and the thought: the command over
        /// two lines of thought. Longer thoughts make it taller.
        static var detailHeight: CGFloat { ChatStyle.size(64) }
        /// The tallest the command and thought have been this turn: the room keeps it, so the
        /// thread above doesn't move up and down as they change.
        @State private var tallest: CGFloat = 0

        var body: some View {
            // One clock: the turn's, which only counts up; the phase's when the turn began
            // before the thread's loaded tail.
            let elapsed = (activity.turnStart ?? activity.since).map { TurnActivity.elapsed(now.timeIntervalSince($0)) }
            VStack(alignment: .leading, spacing: ChatStyle.space(5)) {
                HStack(spacing: ChatStyle.space(Space.s)) {
                    StatusIndicator(state: .working, size: ChatStyle.size(13), running: true)
                        .frame(width: NowRow.iconWidth)
                    Text(activity.title)
                        .font(ChatStyle.font(14, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .contentTransition(.opacity)
                        .animation(Motion.quick, value: activity.title)
                    Spacer(minLength: 0)
                }
                // The facts sit above what changes, and what changes keeps at least one height, so the
                // row doesn't jump as steps come and go. A tap on the thought opens it whole.
                Text(([elapsed].compactMap { $0 } + NowRow.facts(activity, now: now)).joined(separator: "  ·  "))
                    .font(ChatStyle.font(11.5))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1, reservesSpace: true)
                    .padding(.leading, NowRow.indent)
                VStack(alignment: .leading, spacing: ChatStyle.space(5)) {
                    if case .command(let line) = activity.detail {
                        Text(line)
                            .mono(ChatStyle.codeSize(12))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, ChatStyle.space(Space.s))
                            .padding(.vertical, ChatStyle.space(Space.xs))
                            .background(Theme.surface, in: RoundedRectangle.rounded(8))
                    }
                    if let thought = activity.thought {
                        Text(showsWholeThought ? thought.full : thought.preview)
                            .font(ChatStyle.font(13))
                            .foregroundStyle(.secondary)
                            .lineLimit(showsWholeThought ? nil : 12)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentShape(Rectangle())
                            .onTapGesture { withAnimation(Motion.quick) { showsWholeThought.toggle() } }
                    }
                }
                .padding(.leading, NowRow.indent)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tallest = max(tallest, $0) }
                .frame(maxWidth: .infinity, minHeight: max(Self.detailHeight, tallest), alignment: .topLeading)
                .onChange(of: showsWholeThought) { _, whole in if !whole { tallest = 0 } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(agent): \(activity.title)\(elapsed.map { ", \($0)" } ?? "")")
        }
    }

    /// The row gone quiet: the same layout, dimmed, with a clock for the spinner and quiet
    /// ways to look at the terminal or stop the agent.
    private struct QuietCard: View {
        let activity: TurnActivity
        let quiet: TimeInterval
        let now: Date
        let agent: String
        let showTerminal: () -> Void
        let interrupt: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: ChatStyle.space(5)) {
                HStack(spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: "clock")
                        .font(ChatStyle.font(12.5))
                        .frame(width: NowRow.iconWidth)
                    Text("Nothing new")
                        .font(ChatStyle.font(14, weight: .medium))
                        .lineLimit(1)
                    if let start = activity.turnStart ?? activity.since {
                        Text(TurnActivity.elapsed(now.timeIntervalSince(start)))
                            .font(ChatStyle.font(12.5))
                            .monospacedDigit()
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                Text("\(agent) was \(activity.phase == .writing ? "writing" : "thinking"). No tokens or output since \(now.addingTimeInterval(-quiet).formatted(date: .omitted, time: .standard)).")
                    .font(ChatStyle.font(13))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, NowRow.indent)
                HStack(spacing: ChatStyle.space(Space.l)) {
                    Button("Show Terminal", action: showTerminal)
                    Button("Interrupt", action: interrupt)
                }
                .buttonStyle(.plain)
                .font(ChatStyle.font(12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(minHeight: ChatStyle.size(28))
                .padding(.leading, NowRow.indent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.opacity)
        }
    }
}
