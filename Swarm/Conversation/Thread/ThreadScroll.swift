import SwiftUI

/// Where the thread is scrolled and how much of it is laid out, apart from the views: the list
/// writes the scroll state it measures, and only the view that shows a value reads it, so scrolling
/// redraws the scroll-to-bottom button or the loader, not every message.
@MainActor
@Observable
final class ThreadScroll {
    var position = ScrollPosition(edge: .bottom)
    /// How many blocks are laid out, counted from the recent end.
    var shownBlocks = ThreadScroll.blockPage
    /// While you're scrolled up, the first block laid out. Counted from the end alone, an
    /// arrival was drawn once before `shownBlocks` grew to take it in: the top block dropped
    /// out for that frame, and the whole thread jumped.
    private(set) var top: String?
    /// Whether the view is at the bottom, so new messages are followed.
    var atBottom = true
    /// True while the user is actively dragging or tracking the scroll view.
    var isInteracting = false
    /// How far the thread is pulled down past its top, to load what's above.
    var pulled: CGFloat = 0
    private(set) var loadingMore = false
    /// Set once you scroll yourself, so reaching the top asks for more.
    var scrolledByYou = false
    /// Whether the top of the list is on screen, so loading goes on until earlier messages fill it.
    var topVisible = false
    /// Older messages being prepended: they appear without the arrival fade.
    private(set) var prepending = false
    /// Off for the first load, so history appears at once instead of fading in.
    var animateArrivals = false
    /// Whether the unread line is on screen, and whether it has been, which retires its jump button.
    var unreadVisible = false
    var unreadSeen = false
    /// Whether the unread line is above what's on screen, rather than below it. Above when it
    /// isn't laid out, since only older blocks are left out.
    var unreadAbove = true

    /// Blocks laid out at a time: the stack isn't lazy, so a session switch lays out all of them.
    static let blockPage = 40
    /// How far to pull down past the top to load earlier messages.
    static let pullDistance: CGFloat = 70

    /// The blocks laid out: from the kept top block while scrolled up, else the recent end.
    func shown(_ blocks: [ChatBlock]) -> ArraySlice<ChatBlock> {
        if let top, let i = blocks.firstIndex(where: { $0.id == top }) { return blocks[i...] }
        return blocks.suffix(shownBlocks)
    }

    /// Keeps the first block laid out in place as blocks arrive, once you scroll up; nil
    /// follows the recent end again.
    func keepTop(_ blocks: [ChatBlock]?) {
        let id = blocks.flatMap { suffixTop($0) }
        if top != id { top = id }
    }

    private func suffixTop(_ blocks: [ChatBlock]) -> String? { blocks.suffix(shownBlocks).first?.id }

    /// Whether there's more above: blocks not laid out yet, or more of the transcript file.
    func hasEarlier(_ conversation: Conversation) -> Bool {
        shown(conversation.blocks).count < conversation.blocks.count || conversation.hasEarlier
    }

    /// Whether an incoming update at the end of the thread should scroll to the bottom.
    nonisolated static func shouldScrollToLatest(enabled: Bool, atBottom: Bool, interacting: Bool, loadingEarlier: Bool) -> Bool {
        enabled && !atBottom && !interacting && !loadingEarlier
    }

    func scrollToBottom() {
        withAnimation(Motion.gentle) { position.scrollTo(edge: .bottom) }
    }

    /// Lays the block out if it's above what's shown, then scrolls it to the middle.
    func jump(to id: String, in blocks: [ChatBlock], anchor: UnitPoint = .center) {
        if let i = blocks.firstIndex(where: { $0.id == id }), blocks.count - i > shownBlocks {
            shownBlocks = blocks.count - i + Self.blockPage / 4
            if top != nil { keepTop(blocks) }
        }
        Task { @MainActor in
            withAnimation(Motion.gentle) { position.scrollTo(id: id, anchor: anchor) }
        }
    }

    /// Lays out or reads the stretch above, keeping the first shown message in place.
    /// Only on request, so loading can't feed itself.
    func loadEarlier(_ conversation: Conversation) async {
        guard hasEarlier(conversation), !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        let first = shown(conversation.blocks).first?.id
        if conversation.blocks.count > shownBlocks {
            shownBlocks += Self.blockPage
        } else {
            let before = conversation.blocks.count
            prepending = true
            await conversation.loadEarlier()
            shownBlocks += conversation.blocks.count - before
        }
        if top != nil { keepTop(conversation.blocks) }
        if let first {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { position.scrollTo(id: first, anchor: .top) }
        }
        try? await Task.sleep(for: .milliseconds(300))
        prepending = false
        #if os(macOS)
        if topVisible, scrolledByYou, hasEarlier(conversation) { await loadEarlier(conversation) }
        #endif
    }

    /// Turns the arrival fade on once the first load has landed.
    func animateArrivalsSoon() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            animateArrivals = true
        }
    }
}
