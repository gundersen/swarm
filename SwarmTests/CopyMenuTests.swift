import Foundation
import ImageIO
import SwiftUI
import Testing
@testable import Swarm

/// What a right-click offers to copy in a message and in a tool step.
struct CopyMenuTests {
    @Test func aMessageOffersItsPathsAndCode() {
        let text = """
        Changed `Swarm/App/Main.swift:12` and /Users/me/app/README.md, then ran `npm run dev`.
        Run `npm run dev` again.
        ```sh
        rm -rf build
        ```
        """
        #expect(FileLinks.copyables(in: text) == [.path("Swarm/App/Main.swift"), .path("/Users/me/app/README.md"), .code("npm run dev")])
    }

    @Test func copyAsMenuIsMinimalAndIncludesShareWhenProvided() {
        #expect(FileLinks.copyables(in: "All done, nothing to copy.").isEmpty)
        let items = MessageCopy.items("All done.")
        #expect(items.map(\.title) == ["Copy", "Copy As"])
        #expect(items[1].children.map(\.title) == ["Plain Text", "Markdown"])

        let withImageAndShare = MessageCopy.items("Changed `App.swift`.",
                                                  copyAsImage: {},
                                                  shareAsImage: {},
                                                  shareAsMarkdown: {})
        #expect(withImageAndShare.map(\.title) == ["Copy", "Copy As", "Share"])
        #expect(withImageAndShare[1].children.map(\.title) == ["Plain Text", "Markdown", "Image"])
        #expect(withImageAndShare[2].children.map(\.title) == ["Image…", "Markdown…"])
    }

    @Test func richTextConvertsMarkdownForSlackAndFormattedApps() {
        let md = """
        ## Summary

        Built **fast** *kernels* with `foo_bar_baz` and ~~old~~ paths, plus [site](https://example.com/a) and [local](/tmp/a.md).

        - First item
          - Nested item
        - [x] Shipped

        > Quoted note

        ```swift
        let x = a < b && c > d
        ```

        | Model | Speed |
        | --- | ---: |
        | Gemma | 688 |
        """
        let html = RichTextCopy.htmlBody(from: md)
        #expect(html.contains("<h2><strong>Summary</strong></h2>"))
        #expect(html.contains("<strong>fast</strong>"))
        #expect(html.contains("<em>kernels</em>"))
        #expect(html.contains("<code>foo_bar_baz</code>"))
        #expect(html.contains("<s>old</s>"))
        #expect(html.contains("<a href=\"https://example.com/a\">site</a>"))
        // Local paths stay plain text rather than broken file links.
        #expect(!html.contains("/tmp/a.md"))
        #expect(html.contains("and local."))
        #expect(html.contains("<ul><li>First item<ul><li>Nested item</li></ul></li><li>☑ Shipped</li></ul>"))
        #expect(html.contains("<blockquote><p>Quoted note</p></blockquote>"))
        #expect(html.contains("<pre><code>let x = a &lt; b &amp;&amp; c &gt; d</code></pre>"))
        #expect(html.contains("<table><thead><tr><th>Model</th><th style=\"text-align:right\">Speed</th></tr></thead><tbody><tr><td>Gemma</td><td style=\"text-align:right\">688</td></tr></tbody></table>"))

        // Underscores inside identifiers outside backticks never become italics.
        #expect(RichTextCopy.renderInline("use hybrid_cuda_fast here") == "use hybrid_cuda_fast here")
    }

    @Test func tableTitleIncludesHeadingBoldOrColonLeadIn() throws {
        let md = """
        ### Latency by model

        | Model | Median |
        | --- | ---: |
        | Fast | 12ms |

        Here are the full numbers from the longer ten-run benchmark across every device we tested:

        | Device | Throughput |
        | --- | ---: |
        | Phone | 140/s |

        **Memory footprint**

        | Variant | Size |
        | --- | ---: |
        | Small | 18MB |

        This is a regular two-line paragraph explaining
        the context before another table.

        | Key | Value |
        | --- | --- |
        | Mode | Auto |

        ### Second key-value table

        | Key | Value |
        | --- | --- |
        | Theme | Dark |
        """
        let t1 = try #require(CopiedTable(markdown: "| Model | Median |\n| --- | ---: |\n| Fast | 12ms |"))
        let t2 = try #require(CopiedTable(markdown: "| Device | Throughput |\n| --- | ---: |\n| Phone | 140/s |"))
        let t3 = try #require(CopiedTable(markdown: "| Variant | Size |\n| --- | ---: |\n| Small | 18MB |"))
        let t4 = try #require(CopiedTable(markdown: "| Key | Value |\n| --- | --- |\n| Mode | Auto |"))
        let t5 = try #require(CopiedTable(markdown: "| Key | Value |\n| --- | --- |\n| Theme | Dark |"))

        #expect(CopiedTable.title(before: t1, in: md) == "Latency by model")
        #expect(CopiedTable.title(before: t2, in: md) == "Here are the full numbers from the longer ten-run benchmark across every device we tested:")
        #expect(CopiedTable.title(before: t3, in: md) == "Memory footprint")
        #expect(CopiedTable.title(before: t4, in: md) == nil)
        #expect(CopiedTable.title(before: t5, in: md) == "Second key-value table")
    }

    @Test @MainActor func threadSelectionTogglesRangesAndExportsInOrder() {
        let blocks = [
            ChatBlock(id: "1", content: .user("Check latency", [])),
            ChatBlock(id: "2", content: .tools([ToolCall(id: "t1", name: "Bash", category: .command, summary: "Run bench", detail: "bench")])),
            ChatBlock(id: "3", content: .assistant("Median is 12ms.")),
            ChatBlock(id: "4", content: .assistant("All tests pass.")),
        ]
        let sel = ThreadSelection()
        sel.begin(with: "1")
        #expect(sel.isActive && sel.selected == ["1"])

        // Shift-click range from 1 to 3 selects 1, 2, 3.
        sel.toggle("3", in: blocks, extendingRange: true)
        #expect(sel.ordered(in: blocks).map(\.id) == ["1", "2", "3"])

        // Single block exports without speaker prefix; multi-speaker adds speaker labels.
        let single = ThreadExport.markdown(for: [blocks[2]], agentName: "Claude")
        #expect(single == "Median is 12ms.")

        let multi = ThreadExport.markdown(for: [blocks[0], blocks[2], blocks[3]], agentName: "Claude")
        #expect(multi == "**You**\n\nCheck latency\n\n**Claude**\n\nMedian is 12ms.\n\nAll tests pass.")

        sel.clear()
        #expect(!sel.isActive && sel.selected.isEmpty)
    }

    @Test @MainActor func dragSelectionSweepsReversesAndTracksRowBounds() {
        let blocks = [
            ChatBlock(id: "1", content: .user("One", [])),
            ChatBlock(id: "2", content: .assistant("Two")),
            ChatBlock(id: "3", content: .assistant("Three")),
            ChatBlock(id: "4", content: .assistant("Four")),
        ]
        let sel = ThreadSelection()
        sel.begin(with: "1")

        // Dragging down from 2 to 4 adds 2..4 on top of base {"1"}.
        let base = sel.selected
        sel.applyDrag(from: "2", to: "4", in: blocks, base: base, adding: true)
        #expect(sel.selected == ["1", "2", "3", "4"])

        // Pulling back to 3 before releasing undoes 4 cleanly.
        sel.applyDrag(from: "2", to: "3", in: blocks, base: base, adding: true)
        #expect(sel.selected == ["1", "2", "3"])

        // Starting a drag on a selected row deselects the dragged range.
        let base2 = sel.selected
        sel.applyDrag(from: "2", to: "3", in: blocks, base: base2, adding: false)
        #expect(sel.selected == ["1"])

        // Hit-testing resolves rows, gaps, and edge clamping during drags.
        let tracker = SelectionDragTracker()
        tracker.frames = ["1": 0...40, "2": 60...100, "3": 120...160]
        let shown = Array(blocks.prefix(3))
        #expect(tracker.blockID(at: 20, in: shown, clamped: false) == "1")
        #expect(tracker.blockID(at: 52, in: shown, clamped: false, tolerance: 10) == "2")
        #expect(tracker.blockID(at: -40, in: shown, clamped: false, tolerance: 10) == nil)
        #expect(tracker.blockID(at: -40, in: shown, clamped: true) == "1")
        #expect(tracker.blockID(at: 240, in: shown, clamped: true) == "3")
    }

    @Test func longValuesAreCutInTheMiddle() {
        let path = "/Users/me/Developer/project/Sources/Feature/Deeply/Nested/File.swift"
        let short = MessageCopy.shortened(path)
        #expect(short.count == 50 && short.hasPrefix("/Users/me/") && short.hasSuffix("Nested/File.swift"))
        #expect(MessageCopy.shortened("one\ntwo") == "one…")
    }

    @Test func aStepOffersWhatItRan() {
        let command = ToolCall(id: "1", name: "Bash", category: .command, summary: "List", detail: "ls -la", result: "a\nb")
        #expect(command.copyItems.map(\.title) == ["Copy Command", "Copy Output"])
        let read = ToolCall(id: "2", name: "Read", category: .read, summary: "Read a.swift", detail: "/x/a.swift")
        #expect(read.copyItems.map(\.title) == ["Copy Path", "Copy Name"])
    }

    @Test @MainActor func wideTableImageAndThreadExportKeepFullTableWidth() throws {
        let wideTableMarkdown = """
        ### Studio benchmark

        | Runtime | Model Size | Prefill 160 | Prefill 1,000 | Decode @ 160 | Decode @ 1,000 | vs Baseline Q4_0 (Decode) |
        | --- | ---: | ---: | ---: | ---: | ---: | ---: |
        | Fast Engine L (abc1234) | 27.6 GB (20.2 GPU) | 1,565.1 | 2,297.3 | 127.6 | 124.2 | +59% / +56% |
        | Baseline Q4_0 (Metal, -fa 1) | 32.0 GB | 1,059.8 | 1,611.8 | 80.2 | 79.8 | baseline |

        Footer note below the table.
        """
        let extracted = CopiedTable.tables(in: """
        ```md
        | Ignored | Code |
        | --- | --- |
        | 1 | 2 |
        ```

        \(wideTableMarkdown)
        """)
        #expect(extracted.count == 1)
        let table = try #require(extracted.first)
        #expect(table.rows.count == 3)
        #expect(table.alignments.count == 7)

        let tableData = try #require(TableImage.png(table, title: "Studio benchmark", textSize: 16, colorScheme: .light))
        let tableSize = try #require(pngPixelSize(tableData))
        #if os(iOS)
        let scale: CGFloat = 3
        #else
        let scale: CGFloat = 2
        #endif
        let tableWidthPt = CGFloat(tableSize.width) / scale
        #expect(tableWidthPt > 760)

        let block = ChatBlock(id: "wide-1", content: .assistant(wideTableMarkdown))
        let host = Host(name: "studio", address: "studio.local", user: "me", port: 22)
        let threadData = try #require(ThreadExport.png(for: [block], host: host, segments: { MessageSegment.parse($0) }, colorScheme: .light))
        let threadSize = try #require(pngPixelSize(threadData))
        let threadWidthPt = CGFloat(threadSize.width) / scale
        #expect(threadWidthPt >= tableWidthPt - 20)
    }

    private func pngPixelSize(_ data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }
}
