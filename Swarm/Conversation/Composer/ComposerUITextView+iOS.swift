import UIKit

/// The composer's UITextView: pastes images, takes Claude's suggestion, and works the slash-command list from a hardware keyboard.
final class ComposerUITextView: UITextView {
    var onPasteImage: ((PastedImage) -> Void)?
    var onSubmit: (() -> Void)?
    var suggestion: String? { didSet { updateSwipeEnabled() } }
    var completion: String?
    var onListKey: ((ComposerListKey) -> Bool)?
    var returnSends = false
    var sendWithReturn = false

    /// Command-Return sends, as in Messages and Mail on iPad; Tab takes Claude's suggestion.
    /// With a hardware keyboard and the slash-command list showing, the arrows work it and Return
    /// completes; Return sends a command typed in full, or any message when `sendWithReturn` is on.
    override var keyCommands: [UIKeyCommand]? {
        let send = UIKeyCommand(title: "Send", action: #selector(submit), input: "\r", modifierFlags: .command)
        send.wantsPriorityOverSystemBehavior = true
        var commands = [send]
        if (text.isEmpty && suggestion != nil) || completion != nil {
            let take = UIKeyCommand(title: "Use Suggestion", action: #selector(takeSuggestion), input: "\t")
            take.wantsPriorityOverSystemBehavior = true
            commands.append(take)
        }
        if sendWithReturn {
            let newline = UIKeyCommand(input: "\r", modifierFlags: .shift, action: #selector(insertNewlineKey))
            newline.wantsPriorityOverSystemBehavior = true
            commands.append(newline)
            let plainReturn = UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(plainReturnKey))
            plainReturn.wantsPriorityOverSystemBehavior = true
            commands.append(plainReturn)
        }
        if onListKey != nil {
            var keys: [(String, Selector)] = []
            if completion != nil { keys += [(UIKeyCommand.inputUpArrow, #selector(listUp)), (UIKeyCommand.inputDownArrow, #selector(listDown))] }
            if !sendWithReturn, completion != nil || returnSends { keys.append(("\r", #selector(listPick))) }
            for (input, action) in keys {
                let command = UIKeyCommand(input: input, modifierFlags: [], action: action)
                command.wantsPriorityOverSystemBehavior = true
                commands.append(command)
            }
        }
        return commands + (super.keyCommands ?? [])
    }

    @objc private func listUp() { _ = onListKey?(.up) }
    @objc private func listDown() { _ = onListKey?(.down) }
    @objc private func listPick() { if onListKey?(.pick) != true { insertText("\n") } }
    @objc private func insertNewlineKey() { insertText("\n") }
    @objc private func plainReturnKey() {
        if markedTextRange != nil { insertText("\n"); return }
        if onListKey?(.pick) == true { return }
        onSubmit?()
    }

    @objc private func takeSuggestion() {
        if let completion, !text.isEmpty {
            text = completion
            selectedRange = NSRange(location: (completion as NSString).length, length: 0)
            delegate?.textViewDidChange?(self)
            return
        }
        _ = acceptSuggestion()
    }

    /// Makes the suggestion the text, with the cursor at its end.
    func acceptSuggestion() -> Bool {
        guard text.isEmpty, let suggestion, !suggestion.isEmpty else { return false }
        text = suggestion
        selectedRange = NSRange(location: (suggestion as NSString).length, length: 0)
        delegate?.textViewDidChange?(self)
        UISelectionFeedbackGenerator().selectionChanged()
        return true
    }

    @objc private func swiped() {
        if acceptSuggestion(), !isFirstResponder { becomeFirstResponder() }
    }

    @objc private func submit() { onSubmit?() }
    let placeholder = UILabel()
    private let suggestionSwipe = UISwipeGestureRecognizer()

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholder.textColor = .placeholderText
        placeholder.numberOfLines = 2
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholder)
        suggestionSwipe.addTarget(self, action: #selector(swiped))
        suggestionSwipe.direction = .right
        suggestionSwipe.cancelsTouchesInView = false
        suggestionSwipe.isEnabled = false
        addGestureRecognizer(suggestionSwipe)
        NSLayoutConstraint.activate([
            placeholder.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholder.topAnchor.constraint(equalTo: topAnchor),
            placeholder.widthAnchor.constraint(equalTo: frameLayoutGuide.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func updatePlaceholder() {
        placeholder.isHidden = !text.isEmpty
        updateSwipeEnabled()
    }

    private func updateSwipeEnabled() {
        suggestionSwipe.isEnabled = text.isEmpty && !(suggestion?.isEmpty ?? true)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), UIPasteboard.general.hasImages { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    /// Pastes an image with no text alongside (like a screenshot) as an attachment, everything else as text.
    override func paste(_ sender: Any?) {
        if Pasteboard.prefersImage, let image = PastedImage.fromPasteboard(), let onPasteImage {
            onPasteImage(image)
            return
        }
        super.paste(sender)
    }
}
