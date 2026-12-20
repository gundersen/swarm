import Foundation
import Testing
@testable import Swarm

/// Scrolled up, the thread keeps the blocks above you laid out as new ones arrive below.
@MainActor
struct ThreadScrollTests {
    private static func blocks(_ n: Int) -> [ChatBlock] {
        (0..<n).map { ChatBlock(id: "b\($0)", content: .assistant("Message \($0)")) }
    }

    @Test func anArrivalKeepsTheTopBlockWhileScrolledUp() {
        let scroll = ThreadScroll()
        let page = ThreadScroll.blockPage
        let before = Self.blocks(page + 10)
        scroll.keepTop(before)
        let top = scroll.shown(before).first?.id

        // Drawn before `shownBlocks` grows to take the arrival in.
        let after = Self.blocks(page + 11)
        #expect(scroll.shown(after).first?.id == top)
        #expect(scroll.shown(after).count == page + 1)
    }

    @Test func atTheEndTheRecentPageShows() {
        let scroll = ThreadScroll()
        let page = ThreadScroll.blockPage
        scroll.keepTop(Self.blocks(page + 10))
        scroll.keepTop(nil)
        #expect(scroll.shown(Self.blocks(page + 11)).first?.id == "b11")
    }

    @Test func aShortThreadShowsTheTitleNotTheEarlierHint() {
        let scroll = ThreadScroll()
        let page = ThreadScroll.blockPage
        scroll.keepTop(Self.blocks(page))
        #expect(scroll.shown(Self.blocks(page + 1)).count == page + 1)
    }

    @Test func scrollToLatestOnlyTriggersWhenEnabledScrolledUpAndIdle() {
        #expect(!ThreadScroll.shouldScrollToLatest(enabled: false, atBottom: false, interacting: false, loadingEarlier: false))
        #expect(ThreadScroll.shouldScrollToLatest(enabled: true, atBottom: false, interacting: false, loadingEarlier: false))
        #expect(!ThreadScroll.shouldScrollToLatest(enabled: true, atBottom: true, interacting: false, loadingEarlier: false))
        #expect(!ThreadScroll.shouldScrollToLatest(enabled: true, atBottom: false, interacting: true, loadingEarlier: false))
        #expect(!ThreadScroll.shouldScrollToLatest(enabled: true, atBottom: false, interacting: false, loadingEarlier: true))
    }
}
