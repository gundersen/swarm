import SwiftUI
import MarkdownUI

struct AssistantText: View {
    let text: String
    let conversation: Conversation
    @Environment(\.findWord) private var findWord

    var body: some View {
        let images = ThreadMedia.assistantPaths(text)
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.m)) {
            #if os(macOS)
            SelectableReply(source: FileLinks.linkify(text), size: ChatStyle.bodySize, finding: findWord)
            #else
            Markdown(findWord.map { FindMarks.mark(markdown: FileLinks.linkify(text), $0) } ?? FileLinks.linkify(text))
                .markdownTheme(.chat)
                .markdownTextStyle(\.strikethrough) {
                    if findWord != nil { BackgroundColor(FindMarks.color) } else { StrikethroughStyle(.single) }
                }
                .markdownCodeSyntaxHighlighter(.swarm)
                .textSelection(.enabled).selectableTextTint()
            #endif
            if !images.isEmpty {
                ImageStrip(paths: images, direction: .received, host: conversation.host,
                           onReply: { conversation.replyWith = ReplyMaterial(kind: .image($0, ext: $1, markUp: $2)) })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
