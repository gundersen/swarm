import SwiftUI
import Observation
import MarkdownUI
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Multi-select state for picking a series of messages in a conversation to copy or export.
@MainActor
@Observable
final class ThreadSelection {
    var isActive = false
    var selected: Set<String> = []
    /// The last individually toggled block, used as the start of a Shift-click range.
    var anchorID: String?
    #if os(iOS)
    /// Message opened in the partial text selection sheet (`Select Text…`).
    var textToSelect: SelectableMessageText?
    #endif

    var count: Int { selected.count }

    func begin(with id: String? = nil) {
        isActive = true
        if let id {
            selected = [id]
            anchorID = id
        } else {
            selected = []
            anchorID = nil
        }
    }

    func toggle(_ id: String, in blocks: [ChatBlock], extendingRange: Bool = false) {
        if extendingRange, let anchorID,
           let from = blocks.firstIndex(where: { $0.id == anchorID }),
           let to = blocks.firstIndex(where: { $0.id == id }) {
            let range = min(from, to)...max(from, to)
            for block in blocks[range] { selected.insert(block.id) }
            return
        }
        if selected.contains(id) {
            selected.remove(id)
        } else {
            selected.insert(id)
        }
        anchorID = id
    }

    func selectAll(in blocks: [ChatBlock]) {
        selected = Set(blocks.map(\.id))
        anchorID = blocks.last?.id
    }

    /// Applies a drag from `startID` to `endID` over `base` (the selection before the drag began).
    /// Rows inside the dragged range are added or removed while rows outside keep their `base` state,
    /// so pulling back mid-drag undoes an overshoot cleanly.
    func applyDrag(from startID: String, to endID: String, in blocks: [ChatBlock], base: Set<String>, adding: Bool) {
        guard let from = blocks.firstIndex(where: { $0.id == startID }),
              let to = blocks.firstIndex(where: { $0.id == endID }) else { return }
        let range = min(from, to)...max(from, to)
        var next = base
        for block in blocks[range] {
            if adding { next.insert(block.id) } else { next.remove(block.id) }
        }
        selected = next
    }

    func clear() {
        isActive = false
        selected = []
        anchorID = nil
    }

    /// The selected blocks in chronological thread order.
    func ordered(in blocks: [ChatBlock]) -> [ChatBlock] {
        blocks.filter { selected.contains($0.id) }
    }
}

/// Tracks row vertical bounds and active drag-to-select state without triggering SwiftUI redraws.
@MainActor
final class SelectionDragTracker {
    var frames: [String: ClosedRange<CGFloat>] = [:]
    var startID: String?
    var snapshot: Set<String> = []
    var adding = true
    var lastHoverID: String?

    func reset() {
        startID = nil
        snapshot = []
        adding = true
        lastHoverID = nil
    }

    /// Returns the block at vertical coordinate `y` in the selection coordinate space.
    /// During an active drag (`clamped == true`), points past the top or bottom snap to the edge block.
    func blockID(at y: CGFloat, in shown: [ChatBlock], clamped: Bool, tolerance: CGFloat = 16) -> String? {
        let positioned: [(id: String, range: ClosedRange<CGFloat>)] = shown.compactMap { block in
            guard let range = frames[block.id] else { return nil }
            return (block.id, range)
        }
        guard let first = positioned.first, let last = positioned.last else { return nil }
        if let hit = positioned.first(where: { $0.range.contains(y) }) {
            return hit.id
        }
        if y < first.range.lowerBound {
            return (clamped || first.range.lowerBound - y <= tolerance) ? first.id : nil
        }
        if y > last.range.upperBound {
            return (clamped || y - last.range.upperBound <= tolerance) ? last.id : nil
        }
        guard let nearest = positioned.min(by: { a, b in
            distance(from: y, to: a.range) < distance(from: y, to: b.range)
        }) else { return nil }
        return (clamped || distance(from: y, to: nearest.range) <= tolerance) ? nearest.id : nil
    }

    private func distance(from y: CGFloat, to range: ClosedRange<CGFloat>) -> CGFloat {
        if y < range.lowerBound { return range.lowerBound - y }
        if y > range.upperBound { return y - range.upperBound }
        return 0
    }
}

/// Formats and renders selected conversation blocks for clipboard copy or file export.
enum ThreadExport {
    /// Clean Markdown for the selected blocks. Adds speaker headings when both user and agent
    /// messages are included; a single block exports its own text without extra labels.
    static func markdown(for blocks: [ChatBlock], agentName: String = "Assistant") -> String {
        let nonEmpty = blocks.compactMap { block -> (speaker: String?, body: String)? in
            switch block.content {
            case .user(let text, _):
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : ("You", t)
            case .assistant(let text):
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : (agentName, t)
            case .tools(let calls):
                let lines = calls.map { "- \($0.summary)" }.joined(separator: "\n")
                return lines.isEmpty ? nil : (nil, lines)
            case .answers(let call):
                let t = AnswersRow.text(call.questions).trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : (nil, t)
            case .event(let text):
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : (nil, "_\(t)_")
            case .summary(let text):
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : (nil, t)
            case .skill(let name, let text):
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : ("Skill: \(name)", t)
            case .report(let text, let from):
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : (from ?? "Report", t)
            }
        }
        guard nonEmpty.count > 1 else { return nonEmpty.first?.body ?? "" }
        let speakers = Set(nonEmpty.compactMap(\.speaker))
        let labelSpeakers = speakers.count > 1
        var lastSpeaker: String?
        return nonEmpty.map { entry in
            guard labelSpeakers, let speaker = entry.speaker else { return entry.body }
            if speaker == lastSpeaker { return entry.body }
            lastSpeaker = speaker
            return "**\(speaker)**\n\n\(entry.body)"
        }.joined(separator: "\n\n")
    }

    static func plainText(for blocks: [ChatBlock], agentName: String = "Assistant") -> String {
        MessageCopy.plainText(markdown(for: blocks, agentName: agentName))
    }

    /// Renders `blocks` onto the app's canvas as a crisp PNG, ready to paste or share.
    /// Widens past `width` when any block contains a wider Markdown table so columns never clip.
    @MainActor static func png(for blocks: [ChatBlock], host: Host,
                               segments: @escaping (String) -> [MessageSegment],
                               colorScheme: ColorScheme, width: CGFloat = 680) -> Data? {
        guard !blocks.isEmpty else { return nil }
        let exportWidth = max(width, widestTableWidth(in: blocks, textSize: ChatStyle.bodySize))
        let view = ThreadSnapshot(blocks: blocks, host: host, segments: segments, width: exportWidth)
            .environment(\.colorScheme, colorScheme)
        let renderer = ImageRenderer(content: view)
        #if os(iOS)
        renderer.scale = 3
        #else
        renderer.scale = 2
        #endif
        guard let image = renderer.cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    @MainActor private static func widestTableWidth(in blocks: [ChatBlock], textSize: CGFloat) -> CGFloat {
        var widest: CGFloat = 0
        for block in blocks {
            let markdown: String? = switch block.content {
            case .assistant(let text), .summary(let text), .skill(_, let text), .report(let text, _): text
            default: nil
            }
            guard let markdown, markdown.contains("|") else { continue }
            for table in CopiedTable.tables(in: markdown) {
                widest = max(widest, TableImage.measuredWidth(table, textSize: textSize))
            }
        }
        return widest
    }

    /// Saves or shares exported bytes (PNG or Markdown).
    @MainActor static func export(_ data: Data, suggestedName: String, contentType: UTType) {
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [contentType]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url, options: .atomic)
        }
        #else
        guard let url = TemporaryFiles.write(data, named: suggestedName, folder: "Exports") else { return }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard let window = scene?.keyWindow, var top = window.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = window
            popover.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(sheet, animated: true)
        #endif
    }
}

/// Static snapshot of selected thread blocks for `ImageRenderer` (avoids scroll containers and
/// uses `TableImage` for Markdown tables so borders draw cleanly in a single render pass).
private struct ThreadSnapshot: View {
    let blocks: [ChatBlock]
    let host: Host
    let segments: (String) -> [MessageSegment]
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.xl)) {
            ForEach(blocks) { block in
                row(block)
            }
        }
        .frame(width: width, alignment: .leading)
        .padding(ChatStyle.space(Space.xl))
        .background(Theme.canvas)
    }

    @ViewBuilder private func row(_ block: ChatBlock) -> some View {
        switch block.content {
        case .user(let text, let images):
            UserBubble(text: text, images: images, host: host, segments: segments)
        case .assistant(let text):
            Markdown(MarkdownDepth.bounded(text))
                .markdownTheme(.exportChat)
                .markdownCodeSyntaxHighlighter(.swarm)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .tools(let calls):
            StepsRow(calls: calls)
        case .answers(let call):
            AnswersRow(questions: call.questions)
        case .event(let text):
            EventLine(text: text)
        case .summary(let text):
            SummaryRow(text: text)
        case .skill(let name, let text):
            SummaryRow(text: text, title: "Skill: \(name)", symbol: "book.pages")
        case .report(let text, let from):
            SummaryRow(text: text, title: from.map { "Message from \($0)" } ?? "Report from an agent",
                       symbol: from == nil ? "person.2" : "bubble.left.and.text.bubble.right", prominent: true)
        }
    }
}

private extension MarkdownUI.Theme {
    @MainActor static var exportChat: MarkdownUI.Theme {
        exportProse(body: ChatStyle.bodySize, headings: 0.55)
    }
}

/// Bottom action bar shown in place of the composer while selecting messages in the thread.
struct ThreadSelectionBar: View {
    let conversation: Conversation
    let selection: ThreadSelection
    let crease: CreaseFit
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isRegularWidth) private var isRegularWidth
    @State private var copiedLabel: String?

    private var chosen: [ChatBlock] { selection.ordered(in: conversation.blocks) }
    private var hasSelection: Bool { !selection.selected.isEmpty }
    private var allSelected: Bool { !conversation.blocks.isEmpty && selection.selected.count == conversation.blocks.count }
    private var fileStem: String {
        let base = conversation.session.name.replacingOccurrences(of: #"[^A-Za-z0-9._-]+"#, with: "-", options: .regularExpression)
        return base.isEmpty ? "conversation" : base
    }

    var body: some View {
        GlassEffectContainer(spacing: Space.s) {
            HStack(spacing: Space.s) {
                HStack(spacing: Space.s) {
                    Text(copiedLabel ?? (hasSelection ? "\(selection.count) selected" : "Select messages"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(copiedLabel != nil ? Theme.accent : .primary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .contentTransition(.opacity)

                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(width: 1, height: 14)

                    Button(allSelected ? "None" : "All") {
                        withAnimation(Motion.quick) {
                            if allSelected { selection.selected = [] } else { selection.selectAll(in: conversation.blocks) }
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .disabled(conversation.blocks.isEmpty)
                }
                .padding(.horizontal, Space.l)
                .frame(height: 38)
                .glassEffect(.regular.interactive(), in: .capsule)

                Spacer(minLength: Space.s)

                // A menu ignores the glass button style on the Mac, so its label carries the glass.
                Menu {
                    Button("Rich Text", systemImage: "doc.richtext") { copyRichText() }
                    Button("Plain Text", systemImage: "doc.plaintext") { copyText() }
                    Button("Markdown", systemImage: "text.document") { copyMarkdown() }
                    Button("Image", systemImage: "photo") { copyImage() }
                } label: {
                    glassMenuLabel(title: "Copy", symbol: "doc.on.doc")
                }
                .accessibilityLabel("Copy")
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(hasSelection ? 1 : 0.45)
                .disabled(!hasSelection)

                Menu {
                    Button("Image…", systemImage: "photo") { exportImage() }
                    Button("Markdown…", systemImage: "text.document") { exportMarkdown() }
                } label: {
                    glassMenuLabel(title: "Share", symbol: "square.and.arrow.up")
                }
                .accessibilityLabel("Share")
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(hasSelection ? 1 : 0.45)
                .disabled(!hasSelection)

                Button {
                    withAnimation(Motion.quick) { selection.clear() }
                } label: {
                    Text("Done")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, Space.l)
                        .frame(height: 38)
                        .contentShape(.capsule)
                        .glassEffect(.regular.tint(Theme.accent).interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
        }
        .frame(maxWidth: ChatStyle.space(Space.readable) + Space.xl * 2)
        .padding(.horizontal, Space.m)
        .padding(.bottom, max(crease.lift, Space.m))
        .animation(Motion.quick, value: copiedLabel)
        #if os(macOS)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            LinearGradient(stops: [.init(color: Theme.canvas.opacity(0), location: 0),
                                   .init(color: Theme.canvas, location: 0.5),
                                   .init(color: Theme.canvas, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .padding(.top, -Space.xl)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
        #endif
    }

    private func glassMenuLabel(title: String, symbol: String) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: symbol)
            if isRegularWidth { Text(title) }
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, isRegularWidth ? Space.m : Space.sm)
        .frame(height: 38)
        .contentShape(.capsule)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func flash(_ message: String) {
        copiedLabel = message
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if copiedLabel == message { copiedLabel = nil }
        }
    }

    private func copyRichText() {
        Pasteboard.setMarkdownRichText(ThreadExport.markdown(for: chosen, agentName: conversation.agent.shortName))
        Haptics.success()
        flash("Copied rich text")
    }

    private func copyText() {
        Pasteboard.string = ThreadExport.plainText(for: chosen, agentName: conversation.agent.shortName)
        Haptics.success()
        flash("Copied plain text")
    }

    private func copyMarkdown() {
        Pasteboard.string = ThreadExport.markdown(for: chosen, agentName: conversation.agent.shortName)
        Haptics.success()
        flash("Copied Markdown")
    }

    private func copyImage() {
        guard let png = ThreadExport.png(for: chosen, host: conversation.host,
                                         segments: conversation.segments, colorScheme: colorScheme) else { return }
        Pasteboard.setImage(png, ext: "png")
        Haptics.success()
        flash("Copied image")
    }

    private func exportImage() {
        guard let png = ThreadExport.png(for: chosen, host: conversation.host,
                                         segments: conversation.segments, colorScheme: colorScheme) else { return }
        Haptics.tap()
        ThreadExport.export(png, suggestedName: "\(fileStem).png", contentType: .png)
    }

    private func exportMarkdown() {
        let md = ThreadExport.markdown(for: chosen, agentName: conversation.agent.shortName)
        Haptics.tap()
        ThreadExport.export(Data(md.utf8), suggestedName: "\(fileStem).md", contentType: .plainText)
    }
}

#if os(iOS)
struct SelectableMessageText: Identifiable {
    let id = UUID()
    let text: String
}

/// Native `UITextView` sheet for selecting any word, sentence, or passage from a message on iPhone and iPad.
struct SelectTextSheet: View {
    let message: SelectableMessageText
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SelectableTextView(text: message.text)
                .ignoresSafeArea(edges: .bottom)
                .canvasBackground()
                .navigationTitle("Select Text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Copy All", systemImage: "doc.on.doc") {
                            Pasteboard.string = message.text
                            Haptics.success()
                            dismiss()
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

private struct SelectableTextView: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.alwaysBounceVertical = true
        view.backgroundColor = .clear
        view.tintColor = UIColor(Theme.textSelection)
        view.textContainerInset = UIEdgeInsets(top: 16, left: 20, bottom: 28, right: 20)
        view.textContainer.lineFragmentPadding = 0
        view.adjustsFontForContentSizeCategory = true
        apply(text, to: view)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { apply(text, to: view) }
    }

    private func apply(_ text: String, to view: UITextView) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.paragraphSpacing = 8
        view.attributedText = NSAttributedString(
            string: text,
            attributes: [
                .font: UIFont.preferredFont(forTextStyle: .body),
                .foregroundColor: UIColor.label,
                .paragraphStyle: style,
            ]
        )
    }
}
#endif
