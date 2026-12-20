import AppKit
import UniformTypeIdentifiers

/// A scroll view without vibrancy: inside Liquid Glass, vibrant dark text blends away on light glass.
final class PlainScrollView: NSScrollView {
    override var allowsVibrancy: Bool { false }
}

/// The composer's NSTextView: pastes and takes dropped images, takes dropped files and folders as paths,
/// takes Claude's suggestion, sends on Command-Return, and works the slash-command list.
final class ComposerNSTextView: NSTextView {
    private enum KeyCode {
        static let returnKeys: Set<UInt16> = [36, 76]
    }

    var onPasteImage: ((PastedImage) -> Void)?
    /// Takes a drag holding promised images, such as the screenshot thumbnail; true when it did.
    var onImageDrop: ((NSPasteboard) -> Bool)?
    var onSubmit: (() -> Void)?
    var suggestion: String?
    var completion: String?
    var onListKey: ((ComposerListKey) -> Bool)?
    /// Plain Return sends; Shift-Return inserts a new line.
    var sendWithReturn = false
    /// Focus the reply field when this window becomes key or the view enters a key window.
    var autoFocus = false {
        didSet {
            if autoFocus && !oldValue { scheduleAutoFocus() }
        }
    }
    nonisolated(unsafe) private var keyWindowObserver: NSObjectProtocol?

    override var allowsVibrancy: Bool { false }

    /// Up, Down and Return go to a list shown over the field before they move the cursor or break the line.
    override func moveUp(_ sender: Any?) { if onListKey?(.up) != true { super.moveUp(sender) } }
    override func moveDown(_ sender: Any?) { if onListKey?(.down) != true { super.moveDown(sender) } }
    override func insertNewline(_ sender: Any?) {
        if onListKey?(.pick) == true { return }
        let mods = NSApp.currentEvent?.modifierFlags.intersection([.shift, .option, .control, .command]) ?? []
        if ComposerDraft.shouldSubmitOnReturn(sendWithReturn: sendWithReturn, hasModifier: !mods.isEmpty, hasMarkedText: hasMarkedText()) {
            onSubmit?()
            return
        }
        super.insertNewline(sender)
    }

    /// Makes the suggestion the text, with the cursor at its end.
    func acceptSuggestion() -> Bool {
        guard string.isEmpty, let suggestion, !suggestion.isEmpty else { return false }
        string = suggestion
        setSelectedRange(NSRange(location: (suggestion as NSString).length, length: 0))
        didChangeText()
        return true
    }

    /// Tab completes a slash command or takes Claude's suggestion, as in Claude Code.
    override func insertTab(_ sender: Any?) {
        if let completion, !string.isEmpty {
            string = completion
            setSelectedRange(NSRange(location: (completion as NSString).length, length: 0))
            didChangeText()
            return
        }
        if acceptSuggestion() { return }
        super.insertTab(sender)
    }

    /// Command-Return sends; plain Return is a new line.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           KeyCode.returnKeys.contains(event.keyCode), window?.firstResponder === self {
            onSubmit?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    var placeholder = "" { didSet { needsDisplay = true } }
    var placeholderColor = NSColor.placeholderTextColor { didSet { needsDisplay = true } }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok, let delegate = delegate as? ComposerTextView.Coordinator, !delegate.parent.focused {
            delegate.parent.focused = true
        }
        if ok { watchDocumentKeys() }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok, let delegate = delegate as? ComposerTextView.Coordinator, delegate.parent.focused {
            delegate.parent.focused = false
        }
        if ok { stopWatchingDocumentKeys() }
        return ok
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let keyWindowObserver {
            NotificationCenter.default.removeObserver(keyWindowObserver)
            self.keyWindowObserver = nil
        }
        guard let window else {
            stopWatchingDocumentKeys()
            return
        }
        keyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleAutoFocus() }
        }
        scheduleAutoFocus()
    }

    deinit {
        if let keyWindowObserver { NotificationCenter.default.removeObserver(keyWindowObserver) }
    }

    private func scheduleAutoFocus() {
        guard autoFocus else { return }
        DispatchQueue.main.async { [weak self] in self?.focusIfAppropriate() }
    }

    /// Focuses the composer when returning to the window or opening a conversation, without
    /// stealing focus from another active text input (find bar, command panel, file editor, sheet).
    private func focusIfAppropriate() {
        guard autoFocus, let window, window.isKeyWindow, window.attachedSheet == nil,
              !isHiddenOrHasHiddenAncestor else { return }
        if window.firstResponder is NSTextView || window.firstResponder is NSTextField { return }
        window.makeFirstResponder(self)
    }

    // MARK: - ⌘↑ and ⌘↓

    private var documentKeys: Any?

    /// ⌘↑ and ⌘↓ go to the top and the end of the text, and select to there with Shift, while
    /// the field has the cursor. Caught before shortcuts: the files panel's ⌘↑ for the enclosing
    /// folder took them otherwise.
    private func watchDocumentKeys() {
        guard documentKeys == nil else { return }
        documentKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            nonisolated(unsafe) let event = event
            // Local monitors run on the main thread.
            let handled = MainActor.assumeIsolated { self?.documentKey(event) ?? false }
            return handled ? nil : event
        }
    }

    private func stopWatchingDocumentKeys() {
        if let documentKeys { NSEvent.removeMonitor(documentKeys) }
        documentKeys = nil
    }

    private func documentKey(_ event: NSEvent) -> Bool {
        guard event.window === window, window?.firstResponder === self, [125, 126].contains(event.keyCode) else { return false }
        let up = event.keyCode == 126
        switch event.modifierFlags.intersection([.command, .shift, .option, .control]) {
        case .command:
            up ? moveToBeginningOfDocument(nil) : moveToEndOfDocument(nil)
        case [.command, .shift]:
            up ? moveToBeginningOfDocumentAndModifySelection(nil) : moveToEndOfDocumentAndModifySelection(nil)
        default:
            return false
        }
        return true
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font ?? .systemFont(ofSize: NSFont.systemFontSize),
            .foregroundColor: placeholderColor,
        ]
        let width = bounds.width - textContainerInset.width * 2
        let line = (font ?? .systemFont(ofSize: NSFont.systemFontSize)).boundingRectForFont.height
        (placeholder as NSString).draw(
            with: NSRect(x: textContainerInset.width, y: textContainerInset.height, width: width, height: ceil(line * 2)),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
    }

    /// Pastes an image with no text alongside (like a screenshot) as an attachment, everything else as text.
    override func paste(_ sender: Any?) {
        if Pasteboard.prefersImage, let image = PastedImage.fromPasteboard(), let onPasteImage {
            onPasteImage(image)
            return
        }
        super.paste(sender)
    }

    // MARK: - Drops

    private static let imageTypes: [NSPasteboard.PasteboardType] = [.png, .tiff, NSPasteboard.PasteboardType(UTType.jpeg.identifier),
                                                                    NSPasteboard.PasteboardType(UTType.heic.identifier)]

    /// Files, folders and images, besides the text NSTextView takes.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + [.fileURL] + Self.imageTypes + MacImageDrop.promiseTypes
    }

    private static func takesDrop(_ pb: NSPasteboard) -> Bool {
        pb.availableType(from: [.fileURL] + imageTypes + MacImageDrop.promiseTypes) != nil
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let op = super.draggingEntered(sender)
        return Self.takesDrop(sender.draggingPasteboard) ? .copy : op
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let op = super.draggingUpdated(sender)
        return Self.takesDrop(sender.draggingPasteboard) ? .copy : op
    }

    /// A dropped image, as a file or from an app, becomes an attachment; any other file or a
    /// folder goes in as its path where it was dropped.
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        // A promised file arrives later, so the composer's model takes it and holds Send until it lands.
        if MacImageDrop.hasPromises(pb), let onImageDrop {
            let accepted = onImageDrop(pb)
            let paths = ComposerDrop.read(pb).paths
            if !paths.isEmpty {
                window?.makeFirstResponder(self)
                insertPaths(paths, at: characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil)))
            }
            return accepted || !paths.isEmpty
        }
        guard Self.takesDrop(pb) else { return super.performDragOperation(sender) }
        let (images, paths) = ComposerDrop.read(pb)
        guard !images.isEmpty || !paths.isEmpty else { return false }
        images.forEach { onPasteImage?($0) }
        if !paths.isEmpty {
            window?.makeFirstResponder(self)
            let at = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
            insertPaths(paths, at: at)
        }
        return true
    }

    /// The paths at `at`, a space either side where they'd run into the text.
    func insertPaths(_ paths: [String], at: Int) {
        let text = string as NSString
        let at = min(max(at, 0), text.length)
        var insert = ComposerDraft.droppedPaths(paths)
        if at > 0, !text.substring(with: NSRange(location: at - 1, length: 1)).allSatisfy(\.isWhitespace) { insert = " " + insert }
        if at < text.length {
            if !text.substring(with: NSRange(location: at, length: 1)).allSatisfy(\.isWhitespace) { insert += " " }
        } else {
            insert += " "
        }
        setSelectedRange(NSRange(location: at, length: 0))
        insertText(insert, replacementRange: NSRange(location: at, length: 0))
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), Pasteboard.hasImages { return true }
        return super.validateUserInterfaceItem(item)
    }
}

/// What's dropped on the composer: image files and images become attachments, other files and
/// folders their paths.
enum ComposerDrop {
    static func read(_ pb: NSPasteboard) -> (images: [PastedImage], paths: [String]) {
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if urls.isEmpty {
            guard let (data, ext) = Pasteboard.image(in: pb) else { return ([], []) }
            return ([PastedImage(data: data, ext: ext, preview: NSImage(data: data))], [])
        }
        var images: [PastedImage] = [], paths: [String] = []
        for url in urls {
            if let image = image(at: url) { images.append(image) } else { paths.append(url.path) }
        }
        return (images, paths)
    }

    /// An image file's bytes, as long as it's a kind the agent reads; others go in as a path.
    static func image(at url: URL) -> PastedImage? {
        guard let type = UTType(filenameExtension: url.pathExtension),
              [UTType.png, .jpeg, .heic, .gif, .webP, .tiff].contains(where: type.conforms(to:)),
              let data = try? Data(contentsOf: url) else { return nil }
        if type.conforms(to: .tiff) {
            guard let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]) else { return nil }
            return PastedImage(data: png, ext: "png", preview: NSImage(data: png))
        }
        return PastedImage(data: data, ext: type.preferredFilenameExtension ?? url.pathExtension.lowercased(), preview: NSImage(data: data))
    }
}
