import SwiftUI

/// The loader over an empty thread while the transcript is read.
/// Always there and faded out, not added and taken away: taken away while the panel or the
/// document animated, the loader sometimes stayed behind, in the middle of the messages.
struct ThreadLoading: View {
    let conversation: Conversation

    var body: some View {
        let loads = conversation.loading && conversation.items.isEmpty
        Loading(size: .small, running: loads)
            .opacity(loads ? 1 : 0)
            .animation(Motion.quick, value: loads)
            .allowsHitTesting(false)
            .accessibilityHidden(!loads)
    }
}

/// What an empty thread says: why it couldn't be read, or that nothing has been said yet.
/// A view of its own, since it reads the session list through the waiting card's check.
struct ThreadEmptyState: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation

    var body: some View {
        if conversation.loading && conversation.items.isEmpty {
            EmptyView()
        } else if conversation.error != nil, conversation.items.isEmpty, conversation.signIn == nil {
            EmptyConversation(reason: conversation.error) {
                withAnimation(Motion.gentle) { model.chosenModes[conversation.session.id] = .terminal }
            }
            .transition(.opacity)
        } else if conversation.items.isEmpty, conversation.pending.isEmpty, conversation.prompt == nil,
                  conversation.signIn == nil, !conversation.working, !WaitingSlot.shows(conversation, in: model) {
            NewConversation(agent: conversation.agent.shortName)
                .transition(.opacity)
        }
    }
}

/// Back to the newest message, while the thread is scrolled up from it.
struct ScrollToBottomButton: View {
    let conversation: Conversation
    let scroll: ThreadScroll

    var body: some View {
        Group {
            if !scroll.atBottom && !conversation.items.isEmpty {
                Button {
                    Haptics.tap()
                    scroll.scrollToBottom()
                } label: {
                    Image(systemName: "arrow.down")
                        .font(ChatStyle.font(17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: ChatStyle.control, height: ChatStyle.control)
                        .background(Theme.elevated, in: Circle())
                        .floatingShadow()
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Scroll to Bottom")
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(.bottom, ChatStyle.space(Space.m))
        .animation(Motion.quick, value: scroll.atBottom)
    }
}

/// The top of the list while there's more above: pull to load on iOS; on the Mac, scroll up or click.
/// A view of its own, so the pull's every point redraws only it.
struct EarlierHint: View {
    let conversation: Conversation
    let scroll: ThreadScroll

    var body: some View {
        Group {
            #if os(iOS)
            let loading = scroll.loadingMore
            let reveal = loading ? 1 : min(scroll.pulled / ThreadScroll.pullDistance, 1)
            let shown = (scroll.hasEarlier(conversation) || loading) && reveal > 0
            Loading(size: .small, running: shown)
                .opacity(shown ? reveal : 0)
                .scaleEffect(0.6 + 0.4 * reveal)
                // In the space the pull opens above the thread, then in line while it loads.
                .frame(height: loading ? ChatStyle.space(Space.xl) : 1, alignment: .bottom)
                .offset(y: loading ? 0 : -scroll.pulled / 2)
                .animation(Motion.quick, value: loading)
            #else
            if scroll.loadingMore {
                Loading(size: .small)
            } else {
                Button {
                    scroll.scrolledByYou = true
                    Task { await scroll.loadEarlier(conversation) }
                } label: {
                    Label("Earlier Messages", systemImage: "arrow.clockwise")
                        .font(ChatStyle.font(.footnote))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, ChatStyle.space(Space.m))
                        .padding(.vertical, ChatStyle.space(Space.xs))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Load earlier messages")
            }
            #endif
        }
        .frame(maxWidth: .infinity)
        #if os(macOS)
        .onScrollVisibilityChange(threshold: 0.5) { visible in
            scroll.topVisible = visible
            if visible && scroll.scrolledByYou { Task { await scroll.loadEarlier(conversation) } }
        }
        #endif
    }
}
