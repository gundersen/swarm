import SwiftUI

/// Where the messages that arrived since you last looked begin.
/// Quiet on purpose: a faint line and a small label, there to find your place, not to call for attention.
struct UnreadLine: View {
    @Environment(\.displayScale) private var scale

    var body: some View {
        HStack(spacing: ChatStyle.space(Space.s)) {
            line
            Text("New")
                .font(ChatStyle.font(.caption2, weight: .medium))
                .foregroundStyle(.secondary)
            line
        }
        .padding(.vertical, ChatStyle.space(Space.xxs))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("New messages start here")
    }

    /// One pixel, a step firmer than a hairline so it reads as a mark rather than a divider.
    private var line: some View { Color.primary.opacity(0.16).frame(height: 1 / scale) }
}

/// Over the top of the thread while the unread line is out of sight: a button to it, pointing
/// the way it is.
/// A view of its own, since it reads the read marks and whether the line is on screen.
struct UnreadJumpOverlay: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation
    let scroll: ThreadScroll
    let find: ThreadFind

    var body: some View {
        let unread = Self.unread(in: conversation, model: model)
        ZStack {
            if let unread, !scroll.unreadVisible, !scroll.unreadSeen, !find.shown {
                UnreadJump(count: unread.count, above: scroll.unreadAbove) {
                    Haptics.tap()
                    scroll.unreadSeen = true
                    scroll.jump(to: unread.id, in: conversation.blocks, anchor: UnitPoint(x: 0.5, y: 0.15))
                }
                .padding(.top, Space.s)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Motion.gentle, value: unread == nil || scroll.unreadVisible || scroll.unreadSeen || find.shown)
        .onChange(of: unread?.id) { scroll.unreadSeen = false }
    }

    /// The first block that arrived since the session was last read, when it opened unread,
    /// and how many messages came from there on.
    static func unread(in conversation: Conversation, model: AppModel) -> (id: String, count: Int)? {
        guard let readTo = model.sessions.marks.readUpTo[conversation.session.id] else { return nil }
        return conversation.unread(after: readTo)
    }
}

/// Scrolls to the unread line while it's out of sight: up when it's above, down when it's below.
private struct UnreadJump: View {
    let count: Int
    let above: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(count == 1 ? "1 New Message" : "\(count) New Messages", systemImage: above ? "arrow.up" : "arrow.down")
                .font(ChatStyle.font(.subheadline, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, ChatStyle.space(Space.m))
                .padding(.vertical, ChatStyle.space(Space.s))
                .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .help("Jump to the first unread message")
    }
}
