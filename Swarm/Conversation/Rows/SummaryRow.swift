import SwiftUI
import MarkdownUI

/// Folded text, one quiet line until opened: the summary a continued session starts from, or a skill's instructions.
struct SummaryRow: View {
    let text: String
    var title = "Continued from an earlier conversation"
    var symbol = "text.line.first.and.arrowtriangle.forward"
    /// Open, in the reply's own color: a message from another agent is written to be read,
    /// unlike a summary or a skill's instructions.
    var prominent = false
    @State private var open: Bool

    init(text: String, title: String = "Continued from an earlier conversation",
         symbol: String = "text.line.first.and.arrowtriangle.forward", prominent: Bool = false) {
        self.text = text
        self.title = title
        self.symbol = symbol
        self.prominent = prominent
        _open = State(initialValue: false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.m)) {
            Button {
                withAnimation(Motion.quick) { open.toggle() }
            } label: {
                HStack(spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: symbol)
                        .font(ChatStyle.font(12.5, weight: .regular))
                        .frame(width: ChatStyle.size(Size.stepIcon))
                    Text(title)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(ChatStyle.font(.caption2, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .font(ChatStyle.font(14))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                Markdown(MarkdownDepth.bounded(text))
                    .markdownTheme(.chat)
                    .markdownCodeSyntaxHighlighter(.swarm)
                    #if os(macOS)
                    .textSelection(.enabled).selectableTextTint()
                    #endif
                    .foregroundStyle(prominent ? .primary : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, ChatStyle.space(Space.xl) + ChatStyle.space(Space.xxs))
                    .transition(.opacity.combined(with: .offset(y: -4)))
            }
        }
    }

    /// First non-empty line, without Markdown markers, for a collapsed row's label.
    nonisolated static func preview(of text: String, fallback: String = "Thought") -> String {
        ToolCall.thoughtPreview(text, fallback: fallback)
    }
}
