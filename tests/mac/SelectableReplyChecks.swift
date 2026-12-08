import AppKit
import SwiftUI

@main struct SelectableReplyChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: SelectableReply(source: "**hello", size: 14, finding: nil))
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
        let text = textView(in: host)!
        precondition(text.isSelectable && !text.isEditable)
        text.setSelectedRange((text.string as NSString).range(of: "hello"))
        host.rootView = SelectableReply(source: "**hello world**\n\nAnother paragraph.\n\n```swift\nlet x = 1\n```", size: 14, finding: nil)
        settle()
        precondition(textView(in: host) === text)
        precondition((text.string as NSString).substring(with: text.selectedRange()) == "hello")
        let selection = NSRange(location: 0, length: (text.string as NSString).length)
        text.setSelectedRange(selection)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        precondition(text.writeSelection(to: board, types: text.writablePasteboardTypes))
        precondition(board.string(forType: .string)?.contains("Another paragraph.") == true)
        precondition(board.string(forType: .string)?.contains("let x = 1") == true)
        host.rootView = SelectableReply(source: "**hello world**\n\nAnother paragraph.\n\n```swift\nlet x = 1\n```", size: 20, finding: "Another")
        settle()
        precondition(text.selectedRange() == selection)
        precondition(text.frame.height > 30 && text.frame.width <= 600)
        // The text is laid out at the frame's width and fits inside the frame, settled and across resizes.
        func checkFits(_ tag: String) {
            let container = text.textContainer!, layout = text.layoutManager!
            layout.ensureLayout(for: container)
            let used = layout.usedRect(for: container)
            precondition(text.clipsToBounds, "\(tag): reply does not clip to its frame")
            precondition(abs(container.containerSize.width - text.frame.width) < 0.5,
                         "\(tag): laid out at \(container.containerSize.width), frame \(text.frame.width)")
            precondition(used.width <= text.frame.width + 0.5 && used.height <= text.frame.height + 0.5,
                         "\(tag): text \(used.size) overflows frame \(text.frame.size)")
            // The separately measured height matches the live layout, tables included.
            precondition(text.frame.height - used.height < 1.5,
                         "\(tag): frame \(text.frame.height) taller than text \(used.height)")
        }
        let long = (0..<12).map { "Paragraph \($0) with enough words in it to wrap across a narrow column of reply text." }
            .joined(separator: "\n\n")
        host.rootView = SelectableReply(source: long, size: 14, finding: nil)
        settle(); checkFits("wide")
        let wideHeight = text.frame.height
        host.frame = NSRect(x: 0, y: 0, width: 260, height: 300)
        settle(); checkFits("narrow")
        precondition(text.frame.height > wideHeight, "narrow column did not grow the reply")
        host.rootView = SelectableReply(source: long + "\n\nOne more streamed paragraph that also wraps.", size: 14, finding: nil)
        settle(); checkFits("streamed while narrow")
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 300)
        settle(); checkFits("wide again")
        precondition(text.frame.height < wideHeight + 60, "reply kept its narrow height after widening")
        let table = "Before the table.\n\n| Name | Value |\n| :--- | ---: |\n| alpha with a longer cell that wraps in a narrow column | 42 |\n| beta | 7 |\n\nAfter the table."
        host.rootView = SelectableReply(source: table, size: 14, finding: nil)
        settle(); checkFits("table wide")
        host.frame = NSRect(x: 0, y: 0, width: 260, height: 300)
        settle(); checkFits("table narrow")
        if CommandLine.arguments.count > 1 {
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
        }
        print("Selectable reply integration passed: stable native view, streaming selection, multi-paragraph/code copy, zoom, layout, text fits its frame across resizes, tables")
        withExtendedLifetime(window) {}
    }
}
