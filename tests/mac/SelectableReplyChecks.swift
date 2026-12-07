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
        if CommandLine.arguments.count > 1 {
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
        }
        print("Selectable reply integration passed: stable native view, streaming selection, multi-paragraph/code copy, zoom, layout")
        withExtendedLifetime(window) {}
    }
}
