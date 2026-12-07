import AppKit

// Run with the renderer as a second input to swiftc; no app or SSH connection is needed.
@main struct NativeReplySmoke {
    @MainActor static func main() {
        _ = NSApplication.shared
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
        let rendered = NativeReplyMarkdown.render(source, size: 14, finding: "SECOND")
        let text = rendered.string as NSString
        precondition(text.contains("First bold sentence. Second sentence.\nNext"))
        precondition(text.contains("3.\tthird\n4.\tfourth\n•\tnested"))
        precondition(text.contains("let x = 1\n  let y = 2\n"))
        precondition(text.contains("Name\nValue\nalpha\n42\nAfter"))
        let file = text.range(of: "file")
        precondition(rendered.attribute(.link, at: file.location, effectiveRange: nil) as? URL == URL(string: "swarm-file:/tmp/example.swift"))
        let second = text.range(of: "Second")
        precondition(rendered.attribute(.backgroundColor, at: second.location, effectiveRange: nil) != nil)
        let value = text.range(of: "42")
        let style = rendered.attribute(.paragraphStyle, at: value.location, effectiveRange: nil) as! NSParagraphStyle
        precondition(style.alignment == .right && style.textBlocks.count == 1)
        let cell = style.textBlocks[0] as! NSTextTableBlock
        precondition(cell.startingRow == 1 && cell.startingColumn == 1)
        let view = NSTextView(usingTextLayoutManager: false)
        view.isVerticallyResizable = true
        view.textContainer!.widthTracksTextView = false
        view.textStorage!.setAttributedString(rendered)
        for width in [320.0, 700.0] {
            view.textContainer!.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
            view.layoutManager!.ensureLayout(for: view.textContainer!)
            let rect = view.layoutManager!.usedRect(for: view.textContainer!)
            print("layout", width, rect)
            precondition(rect.height > 100 && rect.height.isFinite)
        }
        let selected = NSRange(location: second.location, length: text.length - second.location)
        view.setSelectedRange(selected)
        precondition((view.string as NSString).substring(with: view.selectedRange()).contains("After the table."))
        let same = NativeReplyMarkdown.selection(selected, from: rendered.string, to: rendered.string)
        precondition(same == selected)
        let appended = NativeReplyMarkdown.selection(selected, from: rendered.string, to: rendered.string + " More.")
        precondition(appended == selected)
        let shifted = NativeReplyMarkdown.selection(NSRange(location: 4, length: 3), from: "abc xyz", to: "abc NEW xyz")
        precondition(shifted == NSRange(location: 8, length: 3))
        let formatted = NativeReplyMarkdown.selection(NSRange(location: 2, length: 5), from: "**hello", to: "hello world")
        precondition(formatted == NSRange(location: 0, length: 5))
        let oldStream = NativeReplyMarkdown.render("**hello", size: 14, finding: nil).string
        let newStream = NativeReplyMarkdown.render("**hello world**", size: 14, finding: nil).string
        let hello = (oldStream as NSString).range(of: "hello")
        let preserved = NativeReplyMarkdown.selection(hello, from: oldStream, to: newStream)
        precondition((newStream as NSString).substring(with: preserved) == "hello")
        let zoomed = NativeReplyMarkdown.render(source, size: 28, finding: nil)
        precondition((zoomed.attribute(.font, at: 0, effectiveRange: nil) as! NSFont).pointSize == 28)
        let empty = NativeReplyMarkdown.render("", size: 14, finding: "")
        precondition(empty.length == 0)
        // Capture only synthetic content; no real app window is opened or brought forward.
        if CommandLine.arguments.count > 1 {
            let window = NSWindow(contentRect: NSRect(x: -9000, y: 0, width: 720, height: 360), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            view.frame = NSRect(x: 0, y: 0, width: 720, height: 360)
            view.textContainer!.containerSize = NSSize(width: 700, height: CGFloat.greatestFiniteMagnitude)
            view.layoutManager!.ensureLayout(for: view.textContainer!)
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
            withExtendedLifetime(window) {}
        }
        print("Native reply smoke passed: structure, table layout, links, search, zoom, selection mapping.")
    }
}
