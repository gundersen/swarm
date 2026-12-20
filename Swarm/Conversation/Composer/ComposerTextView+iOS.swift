import SwiftUI
import UIKit

/// The composer's text field: a UITextView, because SwiftUI's TextField can't take a pasted image.
/// Grows to `maxLines`, then scrolls; Return makes a new line, or sends a slash command.
struct ComposerTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    var placeholder: String
    var font: UIFont
    var maxLines: Int = 8
    /// Takes all the height offered and scrolls inside it, for the expanded editor.
    var fillsHeight = false
    var onPasteImage: (PastedImage) -> Void
    /// Command-Return from a hardware keyboard.
    var onSubmit: () -> Void = {}
    /// Claude's suggested reply, shown as the placeholder; a swipe right, Space or Tab in the empty field accepts it.
    var suggestion: String? = nil
    /// The text Tab completes the draft to: the first matching slash command.
    var completion: String? = nil
    /// The arrow keys and Return for a list shown over the field, such as slash commands. True when the list took the key.
    var onListKey: ((ComposerListKey) -> Bool)? = nil
    /// The draft is one of the agent's commands, so Return sends it.
    var returnSends = false
    /// Plain Return sends (Shift-Return inserts a new line on a hardware keyboard).
    var sendWithReturn = false
    /// Ranges to mark, such as personal data, and their color.
    var marks: [NSRange] = []
    var markColor: UIColor = .systemYellow

    fileprivate func highlight(_ view: UITextView, after previous: String?) {
        MarkdownHighlighter.apply(to: view.textStorage, font: font, color: .label, dim: .tertiaryLabel, after: previous)
        for range in marks where NSMaxRange(range) <= view.textStorage.length {
            view.textStorage.addAttribute(.backgroundColor, value: markColor.withAlphaComponent(0.3), range: range)
        }
        view.typingAttributes = [.font: font, .foregroundColor: UIColor.label]
    }

    func makeUIView(context: Context) -> ComposerUITextView {
        let view = ComposerUITextView()
        view.delegate = context.coordinator
        view.font = font
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.autocorrectionType = .default
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.adjustsFontForContentSizeCategory = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.placeholder.text = placeholder
        view.placeholder.font = font
        view.onPasteImage = onPasteImage
        view.onSubmit = onSubmit
        view.suggestion = suggestion
        view.completion = completion
        view.onListKey = onListKey
        view.returnSends = returnSends
        view.sendWithReturn = sendWithReturn
        view.returnKeyType = sendWithReturn ? .send : .default
        view.text = text
        view.updatePlaceholder()
        context.coordinator.restyle(view)
        if fillsHeight { view.isScrollEnabled = true }
        return view
    }

    func updateUIView(_ view: ComposerUITextView, context: Context) {
        context.coordinator.parent = self
        view.onPasteImage = onPasteImage
        if view.placeholder.text != placeholder { view.placeholder.text = placeholder }
        view.onSubmit = onSubmit
        view.suggestion = suggestion
        view.completion = completion
        view.onListKey = onListKey
        view.returnSends = returnSends
        view.sendWithReturn = sendWithReturn
        let desiredReturnKey: UIReturnKeyType = sendWithReturn ? .send : .default
        if view.returnKeyType != desiredReturnKey {
            view.returnKeyType = desiredReturnKey
            if view.isFirstResponder { view.reloadInputViews() }
        }
        // The text size changed: restyle what's typed, and the placeholder.
        let resized = view.font != font
        if resized {
            view.font = font
            view.placeholder.font = font
        }
        if view.text != text {
            view.text = text
            view.updatePlaceholder()
            context.coordinator.marks = marks
            context.coordinator.restyle(view)
        } else if context.coordinator.marks != marks || resized {
            context.coordinator.marks = marks
            context.coordinator.restyle(view)
        }
        if focused, !view.isFirstResponder, view.window != nil {
            DispatchQueue.main.async { view.becomeFirstResponder() }
        } else if !focused, view.isFirstResponder {
            DispatchQueue.main.async { view.resignFirstResponder() }
        }
    }

    /// Height between one line and `maxLines`, or the placeholder's height when empty.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: ComposerUITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 300
        if fillsHeight {
            return CGSize(width: width, height: proposal.height ?? 300)
        }
        var fitted = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        if view.text.isEmpty, !view.placeholder.isHidden {
            fitted = max(fitted, view.placeholder.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        }
        let line = font.lineHeight
        let maxHeight = ceil(line * CGFloat(maxLines))
        let height = min(max(fitted, ceil(line)), maxHeight)
        let scrolls = fitted > maxHeight
        if view.isScrollEnabled != scrolls {
            DispatchQueue.main.async { view.isScrollEnabled = scrolls }
        }
        return CGSize(width: width, height: height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextView
        var marks: [NSRange] = []
        /// The text as last styled, so a keystroke restyles only the paragraphs it changed.
        private var styled: String?
        init(_ parent: ComposerTextView) { self.parent = parent }

        /// Styles the text again: all of it, or with `edited` only what changed since last time.
        func restyle(_ view: UITextView, edited: Bool = false) {
            parent.highlight(view, after: edited ? styled : nil)
            styled = view.text
        }

        /// Restyling relays out the text, so it scrolls back to the cursor, or typing past a
        /// long code block goes on out of sight.
        func textViewDidChange(_ view: UITextView) {
            parent.text = view.text
            (view as? ComposerUITextView)?.updatePlaceholder()
            if view.markedTextRange == nil { restyle(view, edited: true) }
            view.invalidateIntrinsicContentSize()
            DispatchQueue.main.async { view.scrollRangeToVisible(view.selectedRange) }
        }

        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == " ", let view = view as? ComposerUITextView, view.acceptSuggestion() { return false }
            if text == "\n" {
                // The keyboard's Return on a slash command sends or completes it.
                if (parent.returnSends || parent.completion != nil), parent.onListKey?(.pick) == true { return false }
                if ComposerDraft.shouldSubmitOnReturn(sendWithReturn: parent.sendWithReturn, hasModifier: false, hasMarkedText: view.markedTextRange != nil) {
                    parent.onSubmit()
                    return false
                }
            }
            return true
        }

        func textViewDidBeginEditing(_ view: UITextView) {
            if !parent.focused { parent.focused = true }
        }

        func textViewDidEndEditing(_ view: UITextView) {
            if parent.focused { parent.focused = false }
        }
    }
}
