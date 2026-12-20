import SwiftUI
import Testing
import MarkdownUI
@testable import Swarm

/// Paragraphs MarkdownUI draws stay small enough for SwiftUI to lay out on an iPhone.
@MainActor
struct MarkdownDepthTests {
    /// An agent's runaway reply the shape of the one that crashed the app: hundreds of messages it
    /// made up, line after line, with no blank line between them.
    static func runaway(messages: Int = 240) -> String {
        (0..<messages).map { i in
            """
            <SYSTEM_MESSAGE>
            [Message] timestamp=2026-12-17T21:\(i % 60):00Z sender=agent/task-\(i) priority=MESSAGE_PRIORITY_HIGH content=Watchdog: check `kv_cache` and `idx_k` on **Metal**, [CUDA](https://example.com/cuda) & Vulkan (iteration \(i))
            </SYSTEM_MESSAGE>
            """
        }.joined(separator: "\n")
    }

    /// Each paragraph's cost, a paragraph being lines between blank ones outside a fence.
    static func paragraphCosts(_ markdown: String) -> [Int] {
        markdown.components(separatedBy: "\n\n").map { p in
            p.split(separator: "\n").reduce(0) { $0 + MarkdownDepth.cost($1) }
        }
    }

    @Test func anOrdinaryReplyIsLeftAlone() {
        #expect(MarkdownDepth.bounded(MarkdownRenderTests.sample) == MarkdownRenderTests.sample)
        let list = (1...40).map { "- step \($0): run `make` and check **the log**" }.joined(separator: "\n")
        #expect(MarkdownDepth.bounded(list) == list)
    }

    @Test func aRunawayParagraphIsCutIntoSmallOnes() {
        let text = Self.runaway()
        #expect(Self.paragraphCosts(text).max()! > 2_000)
        let bounded = MarkdownDepth.bounded(text)
        #expect(Self.paragraphCosts(bounded).max()! <= MarkdownDepth.budget)
        // Only blank lines go in: the words stay as they were.
        #expect(bounded.replacingOccurrences(of: "\n\n", with: "\n") == text)
    }

    @Test func aFencedBlockStaysWhole() {
        let code = (1...300).map { "let x_\($0) = a[\($0)] * b[\($0)] // `\($0)`" }.joined(separator: "\n")
        let text = "Here it is:\n\n```swift\n\(code)\n```\n\nDone."
        #expect(MarkdownDepth.bounded(text) == text)
    }

    @Test func aTableIsNotCut() {
        let rows = (1...120).map { "| `row_\($0)` | **\($0)** | [x](https://example.com/\($0)) |" }.joined(separator: "\n")
        let text = "| name | n | link |\n|---|---|---|\n" + rows
        #expect(MarkdownDepth.bounded(text) == text)
    }

    @Test func aHugeLineIsSplitAtSpaces() {
        let line = (1...200).map { "`code_\($0)`" }.joined(separator: " ")
        let bounded = MarkdownDepth.bounded(line)
        let costs = Self.paragraphCosts(bounded)
        #expect(costs.count > 1)
        #expect(costs.max()! <= MarkdownDepth.budget + 10)
        #expect(bounded.replacingOccurrences(of: "\n\n", with: " ") == line)
    }

    @Test func anIndentedContinuationKeepsItsIndent() {
        let line = "    " + (1...200).map { "`c_\($0)`" }.joined(separator: " ")
        // Four spaces in is code after a blank line, so it isn't cut.
        #expect(MarkdownDepth.bounded(line) == line)
        let item = "- first\n  " + (1...200).map { "`c_\($0)`" }.joined(separator: " ")
        let parts = MarkdownDepth.bounded(item).components(separatedBy: "\n\n")
        #expect(parts.count > 1)
        #expect(parts.dropFirst().allSatisfy { $0.hasPrefix("  `") })
    }

    /// Lays a runaway reply out with the chat theme, in a window as the app does. The 240 messages
    /// that crashed an iPhone fit the simulator's larger stack; 1,500 overflow it without the bound.
    @Test func aRunawayReplyLaysOut() {
        let text = MarkdownDepth.bounded(FileLinks.linkify(Self.runaway(messages: 1_500)))
        let view = Markdown(text)
            .markdownTheme(.chat)
            .markdownCodeSyntaxHighlighter(.swarm)
            .frame(width: 350, alignment: .leading)
        let host = UIHostingController(rootView: view)
        let size = host.sizeThatFits(in: CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude))
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 390, height: min(size.height, 2_000))))
        window.rootViewController = host
        window.isHidden = false
        host.view.layoutIfNeeded()
        #expect(size.height > 1_000)
        window.isHidden = true
    }
}
