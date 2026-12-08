import SwiftUI
import AppKit

/// The composer's text field on the Mac: an NSTextView with the same interface as the iOS one.
/// Grows to `maxLines`, then scrolls; Return sends and Shift-Return makes a new line, or as the setting says.
/// In the expanded editor Return always makes a new line and Command-Return sends.
struct ComposerTextView: NSViewRepresentable {
    @Environment(\.imageDropHandler) private var imageDropHandler
    @Binding var text: String
    @Binding var focused: Bool
    var placeholder: String
    var font: NSFont
    var maxLines: Int = 8
    /// Takes all the height offered and scrolls inside it, for the expanded editor.
    var fillsHeight = false
    var onPasteImage: (PastedImage) -> Void
    var onSubmit: () -> Void = {}
    /// Claude's suggested reply, shown as the placeholder; Space or Tab in the empty field accepts it.
    var suggestion: String? = nil
    /// The text Tab completes the draft to: the first matching slash command.
    var completion: String? = nil
    /// The arrow keys and Return for a list shown over the field, such as slash commands. True when the list took the key.
    var onListKey: ((ComposerListKey) -> Bool)? = nil
    /// Read by the iOS field; the Mac's asks `onListKey` on every Return.
    var returnSends = false
    /// Gives the keyboard up to another editable field that has it, rather than taking it.
    var focusYields = false
    /// Ranges to mark, such as personal data, and their color.
    var marks: [NSRange] = []
    var markColor: NSColor = .systemYellow
    /// The app's light or dark mode. SwiftUI's color scheme inside Liquid Glass follows what's behind the glass.
    static var isDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// System colors resolved for the app's appearance and set as plain colors,
    /// so the text can't come out white on the white composer.
    fileprivate func colors() -> (text: NSColor, dim: NSColor, appearance: NSAppearance?) {
        let appearance = NSAppearance(named: Self.isDark ? .darkAqua : .aqua)
        var text = NSColor.black, dim = NSColor.gray
        appearance?.performAsCurrentDrawingAppearance {
            text = NSColor.labelColor.usingColorSpace(.sRGB) ?? text
            dim = NSColor.tertiaryLabelColor.usingColorSpace(.sRGB) ?? dim
        }
        return (text, dim, appearance)
    }

    fileprivate func highlight(_ view: NSTextView, after previous: String?) {
        guard let storage = view.textStorage else { return }
        let c = colors()
        view.appearance = c.appearance
        view.insertionPointColor = c.text
        view.textColor = c.text
        (view as? ComposerNSTextView)?.placeholderColor = c.dim
        MarkdownHighlighter.apply(to: storage, font: font, color: c.text, dim: c.dim, after: previous)
        for range in marks where NSMaxRange(range) <= storage.length {
            storage.addAttribute(.backgroundColor, value: markColor.withAlphaComponent(0.3), range: range)
        }
        view.typingAttributes = [.font: font, .foregroundColor: c.text]
    }

    /// Uses TextKit 1 from the start: sizing asks for the layout manager, which flips a live
    /// TextKit 2 view to TextKit 1 and can stop its typed text from drawing.
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = PlainScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = fillsHeight
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let view = ComposerNSTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        context.coordinator.view = view
        view.font = font
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.placeholder = placeholder
        view.onPasteImage = onPasteImage
        view.onImageDrop = imageDropHandler
        view.onSubmit = onSubmit
        view.suggestion = suggestion
        view.completion = completion
        view.onListKey = onListKey
        view.returnMakesNewLine = fillsHeight
        view.string = text
        context.coordinator.restyle(view)
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? ComposerNSTextView else { return }
        context.coordinator.parent = self
        view.onPasteImage = onPasteImage
        view.onImageDrop = imageDropHandler
        if view.placeholder != placeholder { view.placeholder = placeholder }
        view.onSubmit = onSubmit
        view.suggestion = suggestion
        view.completion = completion
        view.onListKey = onListKey
        // The text size changed: restyle what's typed, and the placeholder it draws in the view's font.
        let resized = view.font != font
        if resized { view.font = font }
        if view.string != text || resized || context.coordinator.dark != Self.isDark || context.coordinator.marks != marks {
            context.coordinator.dark = Self.isDark
            context.coordinator.marks = marks
            if view.string != text { view.string = text }
            context.coordinator.restyle(view)
            view.needsDisplay = true
        }
        let isFirst = view.window?.firstResponder === view
        if focused, !isFirst, view.window != nil {
            let yields = focusYields
            DispatchQueue.main.async {
                guard let window = view.window, window.firstResponder !== view else { return }
                // When the session opened, another field may have had the keyboard, such as Find, a
                // file's editor or another pane's composer: leave it there, and drop the request so a
                // later update doesn't retry it.
                if yields, let other = window.firstResponder as? NSTextView, other.isEditable {
                    focused = false
                    return
                }
                window.makeFirstResponder(view)
            }
        } else if !focused, isFirst {
            DispatchQueue.main.async { view.window?.makeFirstResponder(nil) }
        }
    }

    /// Height between one line and `maxLines`, measured on a capped copy: sizing the live container to
    /// trial widths hid the text, and full layout of long pastes stalled typing. The scroller changes after layout.
    /// SwiftUI asks several times a keystroke with the same text and width, so the last measure is kept.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        let width = proposal.width ?? 300
        if fillsHeight { return CGSize(width: width, height: proposal.height ?? 300) }
        guard let view = scroll.documentView as? NSTextView, let text = view.textStorage else { return nil }
        let placeholder = view.string.isEmpty ? (view as? ComposerNSTextView)?.placeholder ?? "" : ""
        let key = Measure(text: view.string, width: width, font: font, placeholder: placeholder)
        let measure: Measured
        if let last = context.coordinator.measured, last.key == key {
            measure = last
        } else {
            measure = Self.measure(text, key)
            context.coordinator.measured = measure
        }
        let height = min(max(measure.fitted, measure.line), measure.line * CGFloat(maxLines))
        let scrolls = measure.fitted > height + 0.5
        if scroll.hasVerticalScroller != scrolls {
            DispatchQueue.main.async { scroll.hasVerticalScroller = scrolls }
        }
        return CGSize(width: width, height: height)
    }

    /// What a height was measured for.
    struct Measure: Equatable {
        let text: String
        let width: CGFloat
        let font: NSFont
        /// Shown while the text is empty, and two lines of it at most count.
        let placeholder: String
    }

    struct Measured {
        let key: Measure
        let fitted: CGFloat
        let line: CGFloat
    }

    private static func measure(_ text: NSTextStorage, _ key: Measure) -> Measured {
        let enough = min(text.length, 8_000)
        let storage = NSTextStorage(attributedString: text.attributedSubstring(from: NSRange(location: 0, length: enough)))
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: max(key.width, 1), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        let line = ceil(layout.defaultLineHeight(for: key.font))
        var fitted = ceil(layout.usedRect(for: container).height)
        if !key.placeholder.isEmpty {
            let box = (key.placeholder as NSString).boundingRect(
                with: CGSize(width: key.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin], attributes: [.font: key.font])
            fitted = max(fitted, min(ceil(box.height), line * 2))
        }
        return Measured(key: key, fitted: fitted, line: line)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView
        var dark: Bool?
        var marks: [NSRange] = []
        weak var view: NSTextView?
        private var watch: NSKeyValueObservation?
        /// The text as last styled, so a keystroke restyles only the paragraphs it changed.
        private var styled: String?
        /// The last height measured, and what for.
        var measured: Measured?
        init(_ parent: ComposerTextView) {
            self.parent = parent
            super.init()
            watch = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
                DispatchQueue.main.async {
                    guard let self, let view = self.view else { return }
                    self.dark = ComposerTextView.isDark
                    self.restyle(view)
                    view.needsDisplay = true
                }
            }
        }

        /// Styles the text again: all of it, or with `edited` only what changed since last time.
        func restyle(_ view: NSTextView, edited: Bool = false) {
            parent.highlight(view, after: edited ? styled : nil)
            styled = view.string
        }

        /// Restyling relays out the text after the view scrolled to the cursor, so it scrolls
        /// there again, or typing past a long code block goes on out of sight.
        func textDidChange(_ note: Notification) {
            guard let view = note.object as? NSTextView else { return }
            parent.text = view.string
            if !view.hasMarkedText() { restyle(view, edited: true) }
            view.enclosingScrollView?.invalidateIntrinsicContentSize()
            DispatchQueue.main.async { view.scrollRangeToVisible(view.selectedRange()) }
        }

        func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
            if text == " ", let view = view as? ComposerNSTextView, view.acceptSuggestion() { return false }
            return true
        }

        func textDidBeginEditing(_ note: Notification) {
            if !parent.focused { parent.focused = true }
        }

        func textDidEndEditing(_ note: Notification) {
            if parent.focused { parent.focused = false }
        }
    }
}
