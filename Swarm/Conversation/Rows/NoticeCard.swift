import SwiftUI

/// A warning or error the agent printed only to its terminal, such as a quota or rate limit.
struct NoticeCard: View {
    let notice: String
    let openTerminal: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
            HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.s)) {
                Image(systemName: "exclamationmark.triangle")
                    .font(ChatStyle.font(.subheadline, weight: .semibold))
                    .foregroundStyle(Theme.attention)
                Text(notice)
                    .font(ChatStyle.font(.subheadline))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled).selectableTextTint()
            }
            Button(action: openTerminal) {
                Label("Open Terminal", systemImage: "apple.terminal")
                    .font(ChatStyle.font(.footnote, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ChatStyle.space(Space.l))
        .background(Theme.surface, in: .rounded(Radius.l))
    }
}
