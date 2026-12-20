import AppKit
import SwiftUI

// Checks the Mac's selectable Markdown in a real, offscreen window; no app, SSH or settings involved.
// Run from the repository root:
//   swiftc -swift-version 6 -parse-as-library Swarm/Mac/NativeMarkdown.swift Swarm/Mac/SelectableMarkdown.swift \
//     tests/mac/SelectableMarkdownChecks.swift -o .build/selectable-markdown-checks && .build/selectable-markdown-checks
@main struct SelectableMarkdownChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        let style = NativeMarkdown.Style(body: 14)
        func reply(_ source: String, size: CGFloat = 14, finding: String? = nil) -> SelectableMarkdown {
            SelectableMarkdown(pieces: [source], style: NativeMarkdown.Style(body: size), finding: finding)
        }

        // Rendering: blocks stay apart, list markers and code survive, links and find marks apply.
        let source = """
        First **bold** sentence. Second sentence.

        Next [file](swarm-file:/tmp/example.swift) and *italic* and ~~old~~.

        3. third
        4. fourth
           - nested

        ```swift
        let x = 1
          let y = 2
        ```

        | Name | Value |
        | :--- | ---: |
        | alpha | 42 |

        After the table.
        """
        let rendered = NativeMarkdown.render([source], style: style, finding: "SECOND")
        let text = rendered.string as NSString
        precondition(text.contains("First bold sentence. Second sentence.\nNext"))
        precondition(text.contains("3.\tthird\n4.\tfourth\n◦\tnested"), "list markers: \(text)")
        precondition(text.contains("let x = 1\n  let y = 2\n"))
        precondition(text.contains("Name\nValue\nalpha\n42\nAfter"))
        let file = text.range(of: "file")
        precondition(rendered.attribute(.link, at: file.location, effectiveRange: nil) as? URL == URL(string: "swarm-file:/tmp/example.swift"))
        let second = text.range(of: "Second")
        precondition(rendered.attribute(.backgroundColor, at: second.location, effectiveRange: nil) != nil)
        let code = text.range(of: "let y")
        precondition(rendered.attribute(NativeMarkdown.code, at: code.location, effectiveRange: nil) as? String == "let x = 1\n  let y = 2")
        precondition(rendered.attribute(NativeMarkdown.codeLanguage, at: code.location, effectiveRange: nil) as? String == "swift")
        let value = text.range(of: "42")
        precondition(rendered.attribute(NativeMarkdown.table, at: value.location, effectiveRange: nil) as? Int == 0)
        let cellStyle = rendered.attribute(.paragraphStyle, at: value.location, effectiveRange: nil) as! NSParagraphStyle
        precondition(cellStyle.alignment == .right && cellStyle.textBlocks.count == 1)
        let cell = cellStyle.textBlocks[0] as! NSTextTableBlock
        precondition(cell.startingRow == 1 && cell.startingColumn == 1)
        precondition(NativeMarkdown.render([""], style: style, finding: "").length == 0)

        // Pieces are numbered, and a relative link resolves against the base.
        let pieces = NativeMarkdown.render(["# Title", "See [notes](My%20Note.md)."], style: style,
                                           baseURL: URL(fileURLWithPath: "/docs/", isDirectory: true))
        let notes = (pieces.string as NSString).range(of: "notes")
        precondition(pieces.attribute(NativeMarkdown.piece, at: 0, effectiveRange: nil) as? Int == 0)
        precondition(pieces.attribute(NativeMarkdown.piece, at: notes.location, effectiveRange: nil) as? Int == 1)
        let link = pieces.attribute(.link, at: notes.location, effectiveRange: nil) as? URL
        precondition(link?.isFileURL == true && link?.path == "/docs/My Note.md", "link: \(String(describing: link))")

        // Selection mapping while a reply streams.
        let selected = NSRange(location: second.location, length: text.length - second.location)
        precondition(NativeMarkdown.selection(selected, from: rendered.string, to: rendered.string) == selected)
        precondition(NativeMarkdown.selection(selected, from: rendered.string, to: rendered.string + " More.") == selected)
        precondition(NativeMarkdown.selection(NSRange(location: 4, length: 3), from: "abc xyz", to: "abc NEW xyz") == NSRange(location: 8, length: 3))
        let oldStream = NativeMarkdown.render(["**hello"], style: style).string
        let newStream = NativeMarkdown.render(["**hello world**"], style: style).string
        let preserved = NativeMarkdown.selection((oldStream as NSString).range(of: "hello"), from: oldStream, to: newStream)
        precondition((newStream as NSString).substring(with: preserved) == "hello")

        // The live view: one text view across updates, selection kept, copy across paragraphs.
        let host = NSHostingView(rootView: reply("**hello"))
        let window = NSWindow(contentRect: NSRect(x: -9000, y: 0, width: 600, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
        func settle() { host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date.now.addingTimeInterval(0.1)); host.layoutSubtreeIfNeeded() }
        func textView(in view: NSView) -> NSTextView? {
            if let text = view as? NSTextView { return text }
            return view.subviews.lazy.compactMap { textView(in: $0) }.first
        }
        settle()
        let view = textView(in: host)!
        precondition(view.isSelectable && !view.isEditable)
        view.setSelectedRange((view.string as NSString).range(of: "hello"))
        let streamed = "**hello world**\n\nAnother paragraph.\n\n- a bullet\n- another\n\n```swift\nlet x = 1\n```"
        host.rootView = reply(streamed)
        settle()
        precondition(textView(in: host) === view)
        precondition((view.string as NSString).substring(with: view.selectedRange()) == "hello")
        let all = NSRange(location: 0, length: (view.string as NSString).length)
        view.setSelectedRange(all)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        precondition(view.writeSelection(to: board, types: view.writablePasteboardTypes))
        let copied = board.string(forType: .string) ?? ""
        precondition(copied.contains("hello world") && copied.contains("Another paragraph.")
                     && copied.contains("another") && copied.contains("let x = 1"), "copied: \(copied)")
        host.rootView = reply(streamed, size: 20, finding: "Another")
        settle()
        precondition(view.selectedRange() == all)

        // The text is laid out at the frame's width and fits inside the frame, settled and across
        // resizes, and the separately measured height matches the live layout, tables included.
        func checkFits(_ tag: String) {
            let container = view.textContainer!, layout = view.layoutManager!
            layout.ensureLayout(for: container)
            let used = layout.usedRect(for: container)
            precondition(view.clipsToBounds, "\(tag): reply does not clip to its frame")
            precondition(abs(container.containerSize.width - view.frame.width) < 0.5,
                         "\(tag): laid out at \(container.containerSize.width), frame \(view.frame.width)")
            precondition(used.width <= view.frame.width + 0.5 && used.height <= view.frame.height + 0.5,
                         "\(tag): text \(used.size) overflows frame \(view.frame.size)")
            precondition(view.frame.height - used.height < 1.5,
                         "\(tag): frame \(view.frame.height) taller than text \(used.height)")
        }
        let long = (0..<12).map { "Paragraph \($0) with enough words in it to wrap across a narrow column of reply text." }
            .joined(separator: "\n\n")
        host.rootView = reply(long)
        settle(); checkFits("wide")
        let wideHeight = view.frame.height
        host.frame = NSRect(x: 0, y: 0, width: 260, height: 300)
        settle(); checkFits("narrow")
        precondition(view.frame.height > wideHeight, "narrow column did not grow the reply")
        host.rootView = reply(long + "\n\nOne more streamed paragraph that also wraps.")
        settle(); checkFits("streamed while narrow")
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
        settle(); checkFits("wide again")
        precondition(view.frame.height < wideHeight + 60, "reply kept its narrow height after widening")
        let table = "Before the table.\n\n| Name | Value |\n| :--- | ---: |\n| alpha with a longer cell that wraps in a narrow column | 42 |\n| beta | 7 |\n\nAfter the table."
        host.rootView = reply(table)
        settle(); checkFits("table wide")
        host.frame = NSRect(x: 0, y: 0, width: 260, height: 300)
        settle(); checkFits("table narrow")
        let mixed = "# Heading\n\nText.\n\n> A quote\n> over two lines.\n\n```\ncode\n```\n\n1. one\n2. two\n\nEnd."
        host.rootView = reply(mixed)
        settle(); checkFits("quote, code and list")

        if CommandLine.arguments.count > 1 {
            host.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
            host.rootView = reply(source)
            settle()
            view.setSelectedRange(NSRange(location: 0, length: 0))
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
        }
        print("Selectable Markdown checks passed: rendering, pieces, links, streaming selection, copy across paragraphs, layout fits its frame, tables")
        withExtendedLifetime(window) {}
    }
}
