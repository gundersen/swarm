import SwiftUI

/// Questions the agent asked, once answered: each one's short header and the answer,
/// with the full question a tap away.
struct AnswersRow: View {
    let questions: [ToolCall.Question]
    @State private var open: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.m)) {
            ForEach(Array(questions.enumerated()), id: \.offset) { i, q in
                Button {
                    withAnimation(Motion.quick) { if open.contains(i) { open.remove(i) } else { open.insert(i) } }
                } label: { row(q, open: open.contains(i)) }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, ChatStyle.space(Space.m) + ChatStyle.space(Space.xxs))
        .padding(.vertical, ChatStyle.space(Space.m))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle.card)
    }

    private func row(_ q: ToolCall.Question, open: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.s)) {
            Image(systemName: q.answer == nil ? "minus.circle" : "checkmark.circle.fill")
                .font(ChatStyle.font(13))
                .foregroundStyle(q.answer == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Theme.accent))
            VStack(alignment: .leading, spacing: ChatStyle.space(Space.xxs)) {
                Text(q.header.isEmpty ? Self.short(q.text) : q.header)
                    .font(ChatStyle.font(.footnote))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(q.answer.map(Self.withoutRecommended) ?? "Not answered")
                    .font(ChatStyle.font(15, weight: .medium))
                    .foregroundStyle(q.answer == nil ? .tertiary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                if open {
                    InlineMarkdown(q.text)
                        .font(ChatStyle.font(14))
                        .foregroundStyle(.secondary)
                        .lineSpacing(ChatStyle.space(Space.xxs))
                        .fixedSize(horizontal: false, vertical: true)
                        #if os(macOS)
                        .textSelection(.enabled).selectableTextTint()
                        #endif
                        .padding(.top, ChatStyle.space(Space.xs))
                        .transition(.opacity)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    /// The tag Claude puts on its suggested choice, which the answer doesn't need.
    static func withoutRecommended(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s*\(Recommended\)\s*$"#, with: "", options: .regularExpression)
    }

    private static func short(_ s: String) -> String {
        String(s.split(separator: "\n").first ?? Substring(s))
    }

    /// The questions and answers as plain text, for Copy.
    static func text(_ questions: [ToolCall.Question]) -> String {
        questions.map { "\($0.text)\n\($0.answer.map(withoutRecommended) ?? "Not answered")" }.joined(separator: "\n\n")
    }
}
