import Testing
@testable import Swarm

struct MarkdownBlocksTests {
    private func runs(_ text: String) -> [MarkdownBlocks.Run] {
        MarkdownBlocks.textRuns(MarkdownBlocks.split(text, firstLine: 1))
    }

    @Test func textBlocksJoinIntoOneRun() {
        let found = runs("# Title\n\nFirst paragraph.\n\n- one\n- two\n\nLast paragraph.")
        #expect(found.count == 1)
        #expect(found[0].isImage == false)
        #expect(found[0].blocks.first?.text == "# Title" && found[0].blocks.last?.text == "Last paragraph.")
    }

    @Test func anImageSplitsTheRuns() {
        let found = runs("Before.\n\n![chart](chart.png)\n\nAfter.")
        #expect(found.map(\.isImage) == [false, true, false])
        #expect(found[1].blocks.first?.text.contains("![chart](chart.png)") == true)
    }

    @Test func runIDsAreTheirFirstLines() {
        let found = runs("Before.\n\n![chart](chart.png)\n\nAfter.")
        #expect(found.map(\.id) == [1, 3, 5])
    }
}
