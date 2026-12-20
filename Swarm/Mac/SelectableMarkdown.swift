import AppKit
import SwiftUI

/// Rendered Markdown in one native text view, so a drag selects across paragraphs. Selection
/// survives the text changing under it, as a reply does while it streams. Uses AppKit and SwiftUI
/// only, so `tests/mac` can compile it alone.
struct SelectableMarkdown: NSViewRepresentable {
    let pieces: [String]
    let style: NativeMarkdown.Style
    var baseURL: URL? = nil
    var finding: String? = nil
    /// Tells a right-click menu what's under the pointer.
    var probe: NativeMarkdownProbe? = nil
    @Environment(\.openURL) private var openURL

    func makeCoordinator() -> Coordinator { Coordinator(openURL: openURL) }

    func makeNSView(context: Context) -> NSTextView {
        // NSTextTable and NSTextBlock lay out in TextKit 1 only, which the measuring stack uses too.
        let view = MarkdownTextView(usingTextLayoutManager: false)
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
        probe?.view = view
        if let selection = style.selection { view.selectedTextAttributes[.backgroundColor] = selection }
        let content = Coordinator.Content(pieces: pieces, style: style, baseURL: baseURL, finding: finding)
        guard coordinator.shown != content else { return }
        let rendered = coordinator.rendered(content)
        let selections = view.selectedRanges.map {
            NSValue(range: NativeMarkdown.selection($0.rangeValue, from: view.string, to: rendered.string))
        }
        view.textStorage?.setAttributedString(rendered)
        view.selectedRanges = selections
        coordinator.shown = content
        view.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let content = Coordinator.Content(pieces: pieces, style: style, baseURL: baseURL, finding: finding)
        return CGSize(width: width, height: context.coordinator.height(of: content, width: width))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        struct Content: Hashable {
            let pieces: [String]
            let style: NativeMarkdown.Style
            let baseURL: URL?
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
            let text = NativeMarkdown.render(content.pieces, style: content.style, baseURL: content.baseURL, finding: content.finding)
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
            // All links go through the view's own handler and its external URL policy.
            return true
        }
    }
}

/// Keeps the text laid out at the width of the frame SwiftUI gives it.
final class MarkdownTextView: NSTextView {
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard let container = textContainer, container.containerSize.width != newSize.width else { return }
        container.containerSize = NSSize(width: newSize.width, height: .greatestFiniteMagnitude)
    }
}

/// What a right-click landed on in a `SelectableMarkdown`.
struct NativeMarkdownHit: Equatable {
    /// The index of the piece, in the view's `pieces`.
    let piece: Int
    let code: String?
    let codeLanguage: String?
    /// Which table of its piece, from 0.
    let table: Int?
}

/// Finds what's under the pointer, for a right-click menu built while the click is handled.
@MainActor final class NativeMarkdownProbe {
    weak var view: NSTextView?

    func hit(for event: NSEvent? = NSApp.currentEvent) -> NativeMarkdownHit? {
        guard let view, let event, event.window != nil, event.window === view.window,
              let storage = view.textStorage, storage.length > 0 else { return nil }
        let point = view.convert(event.locationInWindow, from: nil)
        guard view.bounds.contains(point), let layout = view.layoutManager, let container = view.textContainer else { return nil }
        // The character drawn under the point, not the caret position nearest it.
        let glyph = layout.glyphIndex(for: point, in: container)
        let index = min(layout.characterIndexForGlyph(at: glyph), storage.length - 1)
        let attributes = storage.attributes(at: index, effectiveRange: nil)
        guard let piece = attributes[NativeMarkdown.piece] as? Int else { return nil }
        return NativeMarkdownHit(piece: piece,
                                 code: attributes[NativeMarkdown.code] as? String,
                                 codeLanguage: attributes[NativeMarkdown.codeLanguage] as? String,
                                 table: attributes[NativeMarkdown.table] as? Int)
    }
}
