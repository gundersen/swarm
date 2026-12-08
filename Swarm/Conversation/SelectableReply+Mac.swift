import AppKit
import SwiftUI

struct SelectableReply: NSViewRepresentable {
    let source: String
    let size: CGFloat
    let finding: String?
    @Environment(\.openURL) private var openURL

    func makeCoordinator() -> Coordinator { Coordinator(openURL: openURL) }

    func makeNSView(context: Context) -> NSTextView {
        // Native NSTextTable blocks and their measured heights use the same TextKit 1 layout.
        let view = ReplyTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        // SwiftUI alone sets the frame; the text is laid out at exactly that width and never drawn outside it.
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.clipsToBounds = true
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.openURL = openURL
        let content = Coordinator.Content(source: source, size: size, finding: finding)
        guard coordinator.shown != content else { return }
        let rendered = coordinator.rendered(content)
        let selections = view.selectedRanges.map {
            NSValue(range: NativeReplyMarkdown.selection($0.rangeValue, from: view.string, to: rendered.string))
        }
        view.textStorage?.setAttributedString(rendered)
        view.selectedRanges = selections
        coordinator.shown = content
        view.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let content = Coordinator.Content(source: source, size: size, finding: finding)
        return CGSize(width: width, height: context.coordinator.height(of: content, width: width))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        struct Content: Hashable {
            let source: String
            let size: CGFloat
            let finding: String?
        }

        var shown: Content?
        var openURL: OpenURLAction
        private var cachedRender: (content: Content, text: NSAttributedString)?
        private var heights: [CGFloat: CGFloat] = [:]
        private var heightsContent: Content?
        // Measuring uses its own TextKit 1 stack, so a width SwiftUI only asks about never re-lays out the live view.
        private let storage = NSTextStorage()
        private let layout = NSLayoutManager()
        private let container = NSTextContainer(size: NSSize(width: 1, height: CGFloat.greatestFiniteMagnitude))
        private var measuredContent: Content?

        init(openURL: OpenURLAction) {
            self.openURL = openURL
            super.init()
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            storage.addLayoutManager(layout)
        }

        func rendered(_ content: Content) -> NSAttributedString {
            if let cachedRender, cachedRender.content == content { return cachedRender.text }
            let text = NativeReplyMarkdown.render(content.source, size: content.size, finding: content.finding)
            cachedRender = (content, text)
            return text
        }

        func height(of content: Content, width: CGFloat) -> CGFloat {
            if heightsContent != content || heights.count > 64 { heights = [:]; heightsContent = content }
            if let height = heights[width] { return height }
            if measuredContent != content {
                storage.setAttributedString(rendered(content))
                measuredContent = content
            }
            container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
            layout.ensureLayout(for: container)
            let height = ceil(layout.usedRect(for: container).height)
            heights[width] = height
            return height
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL { openURL(url) }
            else if let value = link as? String, let url = URL(string: value) { openURL(url) }
            // All links go through the conversation's path and external URL policy.
            return true
        }
    }
}

/// Keeps the reply's text laid out at the width of the frame SwiftUI gives it.
final class ReplyTextView: NSTextView {
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard let container = textContainer, container.containerSize.width != newSize.width else { return }
        container.containerSize = NSSize(width: newSize.width, height: .greatestFiniteMagnitude)
    }
}
