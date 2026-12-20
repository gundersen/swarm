import SwiftUI
import UniformTypeIdentifiers

/// One block of the conversation, with what a long-press or right-click offers for it.
struct ThreadRow: View, Equatable {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isRegularWidth) private var isRegularWidth
    let block: ChatBlock
    let conversation: Conversation
    /// Images you sent, by path, so an agent reading one doesn't show it a second time.
    let sent: Set<String>
    let isPinned: Bool
    var isSelecting = false
    /// The thread's last row while the agent works: its running step and newest thought show in
    /// the row of what the agent does now, so not here as well.
    var live = false
    var onSelect: (() -> Void)? = nil
    var onSelectText: ((String) -> Void)? = nil

    nonisolated static func == (a: ThreadRow, b: ThreadRow) -> Bool {
        a.block == b.block && a.conversation === b.conversation && a.isPinned == b.isPinned
            && a.isSelecting == b.isSelecting && a.live == b.live
            && (a.needsSent(a.block) ? a.sent == b.sent : true)
    }

    private nonisolated func needsSent(_ block: ChatBlock) -> Bool {
        if case .tools = block.content { true } else { false }
    }

    var body: some View {
        switch block.content {
        case .user(let text, let images):
            UserBubble(text: text, images: images, host: conversation.host, segments: conversation.segments)
                .menu {
                    guard !isSelecting else { return [] }
                    return copyItems(text) + selectTextAction(text) + [pinAction(text)] + unreadAction + selectAction
                } preview: {
                    MessageMenuPreview(maxWidth: previewWidth, maxHeight: 280, background: Theme.surface,
                                       padding: 0, shrinkToFit: true) {
                        UserBubblePreview(text: text, images: images, host: conversation.host, segments: conversation.segments)
                    }
                }
        case .assistant(let text):
            AssistantText(text: text, linkified: block.linkified ?? text, images: block.assistantImages, conversation: conversation)
                .equatable()
                .environment(\.selectThreadBlock, isSelecting ? nil : onSelect)
                .menu {
                    guard !isSelecting else { return [] }
                    return copyItems(text) + selectTextAction(text) + [
                        MenuAction("Quote in Reply", symbol: "text.quote") {
                            conversation.replyWith = ReplyMaterial(kind: .quote(text))
                        },
                        pinAction(text),
                    ] + unreadAction + selectAction
                } preview: {
                    MessageMenuPreview(maxWidth: previewWidth, maxHeight: 320, background: Theme.canvas,
                                       padding: ChatStyle.space(Space.l)) {
                        AssistantText(text: text, linkified: block.linkified ?? text,
                                      images: block.assistantImages, conversation: conversation)
                    }
                }
        case .tools(let all):
            let calls = live ? StepsRow.settled(all) : all
            let images = ThreadMedia.tools(calls, sent: sent)
            if !calls.isEmpty {
            VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
                StepsRow(calls: calls)
                if !images.isEmpty {
                    ImageStrip(items: images, direction: .received, host: conversation.host,
                               onReply: { conversation.replyWith = ReplyMaterial(kind: .image($0, ext: $1, markUp: $2)) })
                }
            }
            .menu {
                guard !isSelecting else { return [] }
                return selectAction
            } preview: {
                MessageMenuPreview(maxWidth: previewWidth, maxHeight: 240, background: Theme.canvas,
                                   padding: ChatStyle.space(Space.m), shrinkToFit: true) {
                    StepsRow(calls: calls)
                }
            }
            }
        case .answers(let call):
            AnswersRow(questions: call.questions)
                .menu {
                    guard !isSelecting else { return [] }
                    let text = AnswersRow.text(call.questions)
                    return copyItems(text) + selectTextAction(text) + selectAction
                } preview: {
                    MessageMenuPreview(maxWidth: previewWidth, maxHeight: 320, background: Theme.surface, padding: 0) {
                        AnswersRow(questions: call.questions)
                    }
                }
        case .event(let text): EventLine(text: text)
        case .summary(let text):
            SummaryRow(text: text)
                .menu {
                    guard !isSelecting else { return [] }
                    return copyItems(text) + selectTextAction(text) + selectAction
                } preview: {
                    MessageMenuPreview(maxWidth: previewWidth, maxHeight: 320, background: Theme.canvas,
                                       padding: ChatStyle.space(Space.l)) {
                        SummaryRow(text: text)
                    }
                }
        case .skill(let name, let text):
            SummaryRow(text: text, title: "Skill: \(name)", symbol: "book.pages")
                .menu {
                    guard !isSelecting else { return [] }
                    return copyItems(text) + selectTextAction(text) + selectAction
                } preview: {
                    MessageMenuPreview(maxWidth: previewWidth, maxHeight: 320, background: Theme.canvas,
                                       padding: ChatStyle.space(Space.l)) {
                        SummaryRow(text: text, title: "Skill: \(name)", symbol: "book.pages")
                    }
                }
        case .report(let text, let from):
            SummaryRow(text: text, title: from.map { "Message from \($0)" } ?? "Report from an agent",
                       symbol: from == nil ? "person.2" : "bubble.left.and.text.bubble.right", prominent: true)
                .menu {
                    guard !isSelecting else { return [] }
                    return copyItems(text) + selectTextAction(text) + selectAction
                } preview: {
                    MessageMenuPreview(maxWidth: previewWidth, maxHeight: 320, background: Theme.canvas,
                                       padding: ChatStyle.space(Space.l)) {
                        SummaryRow(text: text, title: from.map { "Message from \($0)" } ?? "Report from an agent",
                                   symbol: from == nil ? "person.2" : "bubble.left.and.text.bubble.right", prominent: true)
                    }
                }
        }
    }

    private var previewWidth: CGFloat {
        isRegularWidth ? 480 : 340
    }

    private var fileStem: String {
        let base = conversation.session.name.replacingOccurrences(of: #"[^A-Za-z0-9._-]+"#, with: "-", options: .regularExpression)
        return base.isEmpty ? "message" : base
    }

    private func copyItems(_ text: String) -> [MenuAction] {
        let stem = fileStem
        return MessageCopy.items(
            text,
            copyAsImage: {
                if let png = ThreadExport.png(for: [block], host: conversation.host,
                                              segments: conversation.segments, colorScheme: colorScheme) {
                    Pasteboard.setImage(png, ext: "png")
                    Haptics.success()
                }
            },
            shareAsImage: {
                if let png = ThreadExport.png(for: [block], host: conversation.host,
                                              segments: conversation.segments, colorScheme: colorScheme) {
                    Haptics.tap()
                    ThreadExport.export(png, suggestedName: "\(stem).png", contentType: .png)
                }
            },
            shareAsMarkdown: {
                Haptics.tap()
                ThreadExport.export(Data(text.utf8), suggestedName: "\(stem).md", contentType: .plainText)
            }
        )
    }

    private var selectAction: [MenuAction] {
        guard let onSelect else { return [] }
        return [MenuAction("Select Messages…", symbol: "checkmark.circle", action: onSelect)]
    }

    private func selectTextAction(_ text: String) -> [MenuAction] {
        #if os(iOS)
        guard let onSelectText else { return [] }
        let plain = MessageCopy.plainText(text)
        guard !plain.isEmpty else { return [] }
        return [MenuAction("Select Text…", symbol: "text.cursor") { onSelectText(plain) }]
        #else
        return []
        #endif
    }

    /// Marks the session unread from this message on: it shows unread in the list, and opened
    /// again, the unread line starts here.
    private var unreadAction: [MenuAction] {
        guard let date = block.date else { return [] }
        let id = conversation.session.id
        return [MenuAction("Mark as Unread", symbol: "envelope.badge") {
            model.sessions.markUnread(id, from: date)
            Haptics.selection()
        }]
    }

    /// Pins or unpins the message, with where it came from.
    private func pinAction(_ text: String) -> MenuAction {
        let id = block.id
        if isPinned {
            return MenuAction("Unpin", symbol: "pin.slash") { model.pins.unpin(message: id) }
        }
        return MenuAction("Pin", symbol: "pin") {
            let session = conversation.session
            model.pins.pin(text, source: .init(session: session.name, host: session.host, folder: session.path,
                                               conversation: conversation.conversationID, message: id))
            Haptics.selection()
        }
    }
}

/// Bounded, opaque rounded card shown when long-pressing a message or Markdown block on iPhone
/// and iPad, so transparent or tall content never floats awkwardly over chrome.
struct MessageMenuPreview<Content: View>: View {
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    let background: Color
    var padding: CGFloat = 0
    var shrinkToFit = false
    @State private var overflows = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        CappedHeight(max: maxHeight) {
            Group {
                if shrinkToFit {
                    CappedWidth(max: maxWidth - padding * 2) {
                        content()
                    }
                } else {
                    content()
                        .frame(width: maxWidth - padding * 2, alignment: .leading)
                }
            }
            .padding(padding)
            .onGeometryChange(for: Bool.self) { $0.size.height > maxHeight } action: { overflows = $0 }
        }
        .clipped()
        .overlay(alignment: .bottom) {
            if overflows {
                LinearGradient(colors: [background.opacity(0), background],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 44)
                    .allowsHitTesting(false)
            }
        }
        .background(background)
    }
}

/// Tight user bubble content for the iOS/iPadOS long-press preview, without the row's full-width spacer.
private struct UserBubblePreview: View {
    let text: String
    var images: [Data] = []
    var host: Host? = nil
    var segments: (String) -> [MessageSegment] = { MessageSegment.parse($0) }

    var body: some View {
        let paths = MediaItem.paths(in: text)
        let words = MessageBody.withoutPaths(text, paths)
        let media = ThreadMedia.user(text: text, images: images)
        VStack(alignment: .trailing, spacing: ChatStyle.space(Space.s)) {
            if !media.isEmpty {
                ImageStrip(items: media, direction: .sent, host: host)
            }
            if !words.isEmpty {
                MessageBody(segments: segments(words))
                    .padding(.horizontal, ChatStyle.space(Space.m) + ChatStyle.space(Space.xxs))
                    .padding(.vertical, ChatStyle.space(Space.sm))
            }
        }
    }
}

/// Sizes to its child's natural height up to `max`, and caps strictly at `max` on the first pass.
private struct CappedHeight: Layout {
    var max: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let natural = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: natural.width, height: min(natural.height, max))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let child = subviews.first else { return }
        let natural = child.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        child.place(at: bounds.origin, anchor: .topLeading,
                    proposal: ProposedViewSize(width: bounds.width, height: natural.height))
    }
}
