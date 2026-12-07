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
        let view = NSTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.openURL = openURL
        guard coordinator.source != source || coordinator.size != size || coordinator.finding != finding else { return }
        let rendered = NativeReplyMarkdown.render(source, size: size, finding: finding)
        let selections = view.selectedRanges.map {
            NSValue(range: NativeReplyMarkdown.selection($0.rangeValue, from: view.string, to: rendered.string))
        }
        view.textStorage?.setAttributedString(rendered)
        view.selectedRanges = selections
        coordinator.source = source
        coordinator.size = size
        coordinator.finding = finding
        view.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0,
              let container = view.textContainer, let layout = view.layoutManager else { return nil }
        container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(layout.usedRect(for: container).height))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var source: String?
        var size: CGFloat?
        var finding: String?
        var openURL: OpenURLAction
        init(openURL: OpenURLAction) { self.openURL = openURL }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL { openURL(url) }
            else if let value = link as? String, let url = URL(string: value) { openURL(url) }
            // All links go through the conversation's path and external URL policy.
            return true
        }
    }
}
