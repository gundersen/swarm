import Foundation
import Testing
@testable import Swarm

/// How a message's text is read before it shows: pasted blocks, file links and inline markdown.
struct MessageTextTests {
    // MARK: - Segments

    @Test func plainTextIsOneSegment() {
        #expect(MessageSegment.parse("  fix the build \n") == [.text("fix the build")])
        #expect(MessageSegment.parse("   ").isEmpty)
    }

    @Test func aPasteSplitsTheText() {
        let text = "look at this\n<pasted_content id=\"1\">\nline one\nline two\n</pasted_content id=\"1\">\nthanks"
        #expect(ClaudeTranscripts().segments(of: text) == [.text("look at this"), .pasted("line one\nline two"), .text("thanks")])
    }

    @Test func anAgentWithoutPasteTagsKeepsTheTagsAsText() {
        #expect(MessageSegment.parse("a <pasted_content>b</pasted_content>") == [.text("a <pasted_content>b</pasted_content>")])
    }

    @Test func anUnclosedPasteTakesTheRest() {
        #expect(ClaudeTranscripts().segments(of: "a <pasted_content>\nrest of it") == [.text("a"), .pasted("rest of it")])
    }

    // MARK: - File links

    @Test func aBarePathBecomesALinkWithoutItsLine() {
        let linked = FileLinks.linkify("See /Users/me/app/Main.swift:12 for it.")
        #expect(linked == "See [/Users/me/app/Main.swift:12](swarm-file:/Users/me/app/Main.swift) for it.")
    }

    @Test func aCodeSpanWithAFileIsLinkedWhole() {
        #expect(FileLinks.linkify("Open `Sources/App.swift` now") == "Open [`Sources/App.swift`](swarm-file:Sources/App.swift) now")
    }

    @Test func codeThatIsNotAFileStaysAsItIs() {
        #expect(FileLinks.linkify("Run `npm test` and `a b/c.swift`") == "Run `npm test` and `a b/c.swift`")
        #expect(FileLinks.linkify("Visit https://example.com/a.html") == "Visit https://example.com/a.html")
    }

    @Test func fencedCodeIsLeftAlone() {
        let text = "```\ncat /etc/hosts.txt\n```\n/tmp/x.log"
        #expect(FileLinks.linkify(text) == "```\ncat /etc/hosts.txt\n```\n[/tmp/x.log](swarm-file:/tmp/x.log)")
    }

    @Test func aLinkReadsBackAsItsPath() throws {
        let url = try #require(URL(string: "swarm-file:/Users/me/My%20Notes.md"))
        #expect(FileLinks.path(of: url) == "/Users/me/My Notes.md")
        #expect(FileLinks.path(of: try #require(URL(string: "https://example.com/a.md"))) == nil)
    }

    @Test func aFileURLInAReplyOpensAsItsPath() throws {
        let tmp = try #require(URL(string: "file:///var/folders/z5/abc/T/compare%20candidate.html"))
        #expect(FileLinks.path(of: tmp) == "/var/folders/z5/abc/T/compare candidate.html")
        #expect(FileLinks.path(of: try #require(URL(string: "file://localhost/tmp/a.md"))) == "/tmp/a.md")
        #expect(FileLinks.path(of: try #require(URL(string: "file:///tmp//x/../a.md"))) == "/tmp/a.md")
        // Another machine's file isn't on the session's host.
        #expect(FileLinks.path(of: try #require(URL(string: "file://server/share/a.md"))) == nil)
    }

    // MARK: - Inline markdown

    @Test func inlineMarkdownKeepsLineBreaksAndStyles() throws {
        let text = try #require(InlineMarkdown.attributed("**bold**\nnext line"))
        #expect(String(text.characters) == "bold\nnext line")
        let bold = text.runs.first { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
        #expect(bold.map { String(text[$0.range].characters) } == "bold")
    }

    @Test func findLightsUpEachMatch() throws {
        let text = try #require(InlineMarkdown.attributed("Café and cafe", finding: "cafe"))
        let lit = text.runs.filter { $0.backgroundColor != nil }.map { String(text[$0.range].characters) }
        #expect(lit == ["Café", "cafe"])
    }

    @Test func findInMarkdownSkipsCodeAndLinks() {
        let marked = FindMarks.mark(markdown: "fix `fix` [fix](https://fix.dev) fix", "fix")
        #expect(marked == "~~fix~~ `fix` [~~fix~~](https://fix.dev) ~~fix~~")
    }
}
