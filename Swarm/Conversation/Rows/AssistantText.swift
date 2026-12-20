import SwiftUI
import MarkdownUI

struct AssistantText: View, Equatable {
    let text: String
    let linkified: String
    let images: [String]
    let conversation: Conversation
    @Environment(\.findWord) private var findWord

    nonisolated static func == (a: AssistantText, b: AssistantText) -> Bool {
        a.text == b.text && a.linkified == b.linkified && a.images == b.images && a.conversation === b.conversation
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.m)) {
            #if os(macOS)
            // One native text view, so a drag selects across paragraphs; SwiftUI's stops at each one.
            SelectableReply(text: text, linkified: linkified, finding: findWord)
            #else
            Markdown(findWord.map { FindMarks.mark(markdown: linkified, $0) } ?? linkified)
                .markdownTheme(.chat)
                .environment(\.markdownSource, text)
                .markdownTextStyle(\.strikethrough) {
                    if findWord != nil { BackgroundColor(FindMarks.color) } else { StrikethroughStyle(.single) }
                }
                .markdownCodeSyntaxHighlighter(.swarm)
            #endif
            if !images.isEmpty {
                ImageStrip(paths: images, direction: .received, host: conversation.host,
                           onReply: { conversation.replyWith = ReplyMaterial(kind: .image($0, ext: $1, markUp: $2)) })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
