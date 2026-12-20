import SwiftUI

struct PromptCard: View {
    let prompt: AgentPrompt
    /// An answer is on its way: choices wait, so a second tap can't send keys twice.
    var busy = false
    let choose: (AgentPrompt.Option) -> Void
    let cancel: () -> Void
    /// Back to the question before, when several are asked together.
    var back: (() -> Void)? = nil
    /// Submits text typed into the free-text row.
    var answer: ((AgentPrompt.Option, String) -> Void)? = nil
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.l)) {
            if let folder = prompt.folder {
                HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: "folder")
                        .foregroundStyle(Theme.attention)
                    VStack(alignment: .leading, spacing: ChatStyle.space(Space.xxs)) {
                        Text("Outside the session folder")
                            .font(ChatStyle.font(.footnote, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(folder)
                            .mono(ChatStyle.size(13))
                            .textSelection(.enabled).selectableTextTint()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(ChatStyle.space(Space.m))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.attention.opacity(0.08), in: RoundedRectangle.card)
            }
            if let title = prompt.context.first {
                VStack(alignment: .leading, spacing: ChatStyle.space(Space.xs)) {
                    Text(title)
                        .font(ChatStyle.font(.footnote, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if prompt.context.count > 1 {
                        Text(prompt.context.dropFirst().joined(separator: "\n"))
                            .mono(ChatStyle.size(12))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled).selectableTextTint()
                            .padding(ChatStyle.space(Space.m))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.elevated, in: RoundedRectangle.card)
                    }
                }
            }
            if prompt.answers.isEmpty {
                InlineMarkdown(prompt.question)
                    .font(ChatStyle.font(17))
                    .lineSpacing(ChatStyle.space(Space.xxs))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled).selectableTextTint()
            } else {
                review
            }

            VStack(spacing: ChatStyle.space(Space.s)) {
                ForEach(Array(prompt.options.enumerated()), id: \.offset) { index, option in
                    if option.isFreeText, answer != nil {
                        field(option)
                    } else {
                        Button {
                            Haptics.confirm()
                            choose(option)
                        } label: { row(option, recommended: index == (prompt.selected ?? 0)) }
                            .buttonStyle(RowPressStyle())
                    }
                }
            }

            if prompt.canCancel || (prompt.canGoBack && back != nil) {
                HStack(spacing: ChatStyle.space(Space.xl)) {
                    if prompt.canGoBack, let back {
                        Button("Back", systemImage: "chevron.left") {
                            Haptics.tap()
                            back()
                        }
                    }
                    if prompt.canCancel {
                        Button("Cancel") {
                            Haptics.tap()
                            cancel()
                        }
                    }
                }
                .font(ChatStyle.font(.footnote, weight: .medium))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.top, -ChatStyle.space(Space.xs))
            }
        }
        .padding(.top, ChatStyle.space(Space.xs))
        .disabled(busy)
        .opacity(busy ? 0.55 : 1)
        .animation(Motion.quick, value: busy)
    }

    /// The free-text row: a field to type your own answer, sent with Return.
    private func field(_ option: AgentPrompt.Option) -> some View {
        // Centered: a vertical text field's baseline doesn't line up with the key's.
        HStack(alignment: .center, spacing: ChatStyle.space(Space.m)) {
            Text(option.key)
                .font(ChatStyle.font(13, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .frame(width: ChatStyle.size(22), height: ChatStyle.size(22))
                .background(Theme.fill, in: Circle())
            TextField("Type something", text: $draft, axis: .vertical)
                .font(ChatStyle.font(16, weight: .medium))
                .textFieldStyle(.plain)
                .focused($fieldFocused)
                .onSubmit(submit)
            if !draft.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Send", systemImage: "arrow.up.circle.fill") {
                    Haptics.confirm()
                    submit()
                }
                    .labelStyle(.iconOnly)
                    .font(ChatStyle.font(20))
                    .foregroundStyle(Theme.accent)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, ChatStyle.space(Space.m) + ChatStyle.space(Space.xxs))
        .padding(.vertical, ChatStyle.space(Space.m))
        .background(Theme.elevated, in: RoundedRectangle.card)
        .overlay {
            RoundedRectangle.card
                .strokeBorder(fieldFocused ? Theme.accent.opacity(0.55) : Color.primary.opacity(scheme == .dark ? 0.1 : 0.07),
                              lineWidth: fieldFocused ? 1 : 0.5)
        }
        .contentShape(RoundedRectangle.card)
        .onTapGesture { fieldFocused = true }
        .onAppear { if draft.isEmpty, let typed = option.typed { draft = typed } }
    }

    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let option = prompt.options.first(where: \.isFreeText) else { return }
        answer?(option, text)
        draft = ""
    }

    /// One choice: its key, the label, and what it means underneath.
    /// Each question asked, quiet, with the answer given under it.
    private var review: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.m)) {
            Text(prompt.question)
                .font(ChatStyle.font(17, weight: .semibold))
            ForEach(Array(prompt.answers.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: ChatStyle.space(Space.xxs)) {
                    InlineMarkdown(item.question)
                        .font(ChatStyle.font(.subheadline))
                        .foregroundStyle(.secondary)
                    InlineMarkdown(item.answer)
                        .font(ChatStyle.font(17))
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .lineSpacing(ChatStyle.space(Space.xxs))
        .textSelection(.enabled).selectableTextTint()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func keyLabel(for key: String) -> String {
        if key.hasPrefix("C-"), key.count == 3 { return "⌃" + key.dropFirst(2).uppercased() }
        if key.hasPrefix("M-"), key.count == 3 { return "⌥" + key.dropFirst(2).uppercased() }
        return key
    }

    private func row(_ option: AgentPrompt.Option, recommended: Bool) -> some View {
        let badge = Self.keyLabel(for: option.key)
        return HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.m)) {
            Text(badge)
                .font(ChatStyle.font(13, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, badge.count > 1 ? 6 : 0)
                .frame(minWidth: ChatStyle.size(22), minHeight: ChatStyle.size(22))
                .background(Theme.fill, in: Capsule())
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 6 }
            VStack(alignment: .leading, spacing: ChatStyle.space(Space.xs)) {
                // The outline marks Claude's suggestion, so its "(Recommended)" tag goes.
                HStack(spacing: ChatStyle.space(Space.xs)) {
                    Text(AnswersRow.withoutRecommended(option.label))
                        .font(ChatStyle.font(16, weight: .medium))
                        .foregroundStyle(.primary)
                    if option.isCurrent {
                        Image(systemName: "checkmark")
                            .font(ChatStyle.font(13, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .accessibilityLabel("Current")
                    }
                }
                if let detail = option.detail {
                    Text(detail)
                        .font(ChatStyle.font(14))
                        .foregroundStyle(.secondary)
                        .lineSpacing(ChatStyle.space(Space.xxs))
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ChatStyle.space(Space.m) + ChatStyle.space(Space.xxs))
        .padding(.vertical, ChatStyle.space(Space.m))
        .background(Theme.elevated, in: RoundedRectangle.card)
        .overlay {
            RoundedRectangle.card
                .strokeBorder(recommended ? Theme.accent.opacity(0.55) : Color.primary.opacity(scheme == .dark ? 0.1 : 0.07),
                              lineWidth: recommended ? 1 : 0.5)
        }
        .contentShape(RoundedRectangle.card)
    }
}
