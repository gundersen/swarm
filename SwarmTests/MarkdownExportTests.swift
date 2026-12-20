import Foundation
import ImageIO
import SwiftUI
import Testing
@testable import Swarm

@Suite("Markdown export")
struct MarkdownExportTests {
    @Test func imagePathsResolveRelativeEncodedAndHTMLImages() {
        let md = """
        # Benchmarks

        ![Chart](Charts/qwen4.png)
        ![Spaced](Charts/My%20Chart.png "Title")
        ![Angle](<Charts/Another Chart.png>)
        <img src="Charts/inline.webp" width="50%" alt="Inline">
        ![Duplicate](Charts/qwen4.png#width=300px)
        ![Remote](https://example.com/chart.png)

        ```markdown
        ![Ignored](Charts/not-rendered.png)
        ```
        """
        let base = URL(fileURLWithPath: "/tmp/docs/Strategy", isDirectory: true)
        let paths = MarkdownExport.imagePaths(in: md, baseURL: base)
        #expect(paths == [
            "/tmp/docs/Strategy/Charts/qwen4.png",
            "/tmp/docs/Strategy/Charts/My Chart.png",
            "/tmp/docs/Strategy/Charts/Another Chart.png",
            "/tmp/docs/Strategy/Charts/inline.webp",
        ])
    }

    @MainActor
    @Test func blockSelectionSupportsToggleRangeAndDragPullback() {
        let blocks = [
            MarkdownBlock(line: 1, text: "# Title", heading: 1),
            MarkdownBlock(line: 3, text: "First paragraph", heading: nil),
            MarkdownBlock(line: 5, text: "Second paragraph", heading: nil),
            MarkdownBlock(line: 7, text: "Third paragraph", heading: nil),
        ]
        let selection = MarkdownBlockSelection()
        selection.begin(with: 1)
        #expect(selection.isActive)
        #expect(selection.selected == [1])

        selection.toggle(5, in: blocks, extendingRange: true)
        #expect(selection.ordered(in: blocks).map(\.id) == [1, 3, 5])

        let base = selection.selected
        selection.applyDrag(from: 5, to: 7, in: blocks, base: base, adding: true)
        #expect(selection.selected == [1, 3, 5, 7])

        // Pulling back mid-drag restores block 7 to its pre-drag state.
        selection.applyDrag(from: 5, to: 5, in: blocks, base: base, adding: true)
        #expect(selection.selected == [1, 3, 5])

        #expect(MarkdownExport.markdown(for: selection.ordered(in: blocks)) == """
        # Title

        First paragraph

        Second paragraph
        """)

        selection.clear()
        #expect(!selection.isActive)
        #expect(selection.selected.isEmpty)
    }

    @MainActor
    @Test func pngRendersValidImageAndWidensForWideTables() {
        let wideTable = """
        ## GPU Throughput

        | Model | Quantization | RTX 5090 B=1 | RTX 5090 B=64 | B200 NVFP4 B=1 | B200 NVFP4 B=64 | Apple M4 Max |
        | --- | --- | ---: | ---: | ---: | ---: | ---: |
        | Gemma 4 E2B | NL4 | 688 tok/s | 17,818 tok/s | 910 tok/s | 28,400 tok/s | 245 tok/s |
        """
        let png = MarkdownExport.png(
            markdown: wideTable,
            textSize: 16,
            colorScheme: .light,
            width: 400
        )
        #expect(png != nil)
        guard let png else { return }
        #expect(png.starts(with: [0x89, 0x50, 0x4E, 0x47]))

        let source = CGImageSourceCreateWithData(png as CFData, nil)
        let props = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
        let pixelWidth = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        #if os(iOS)
        let scale = 3
        #else
        let scale = 2
        #endif
        // Output widens past the 400pt nominal width to fit the wide table cleanly.
        #expect(pixelWidth > 400 * scale)
    }

    @Test func previewShareFilenamePreservesOrAddsExtension() {
        #expect(MarkdownPreviewImage.shareFilename(title: "chart.png") == "chart.png")
        #expect(MarkdownPreviewImage.shareFilename(title: "photo.webp") == "photo.webp")
        #expect(MarkdownPreviewImage.shareFilename(title: "diagram") == "diagram.png")
        #expect(MarkdownPreviewImage.shareFilename(title: "   ") == "image.png")
    }
}
