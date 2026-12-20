import AppKit
import SwiftUI

/// A reply on the Mac, as one native text view: a drag selects across its paragraphs, lists, code
/// and tables, where MarkdownUI's selectable text stopped at the end of each paragraph.
/// A right-click on a code block or table adds its own Copy items above the message's menu.
struct SelectableReply: View {
    /// The reply as the agent wrote it, where its tables are found for Copy Table.
    let text: String
    /// The reply with file paths turned into links, which is what shows.
    let linkified: String
    let finding: String?
    @State private var probe = NativeMarkdownProbe()
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SelectableMarkdown(pieces: [linkified], style: .chat, finding: finding, probe: probe)
            .macMenu {
                NativeMarkdownMenus.items(for: probe.hit(), source: text, textSize: ChatStyle.bodySize, colorScheme: colorScheme)
            }
    }
}

/// A run of a Markdown file's blocks on the Mac, as one native text view, so a drag selects across
/// paragraphs. A right-click offers the menu of the block under it, after Copy for a code block or table there.
struct SelectableDocument: View {
    /// The blocks' Markdown, one piece each.
    let pieces: [String]
    let style: NativeMarkdown.Style
    let baseURL: URL
    let textSize: CGFloat
    /// The menu of the block at an index in `pieces`.
    let blockItems: (Int) -> [MenuAction]
    @State private var probe = NativeMarkdownProbe()
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SelectableMarkdown(pieces: pieces, style: style, baseURL: baseURL, probe: probe)
            .macMenu {
                guard let hit = probe.hit(), pieces.indices.contains(hit.piece) else { return [] }
                return NativeMarkdownMenus.items(for: hit, source: pieces[hit.piece], textSize: textSize, colorScheme: colorScheme)
                    + blockItems(hit.piece)
            }
    }
}

extension NativeMarkdown.Style {
    /// Replies: the prose theme a size under documents, as `MarkdownUI.Theme.chat`.
    @MainActor static var chat: Self { app(body: ChatStyle.bodySize, headings: 0.55) }

    /// The app's colors and code font, at a body size.
    @MainActor static func app(body: CGFloat, headings: CGFloat) -> Self {
        let palette = Theme.palette
        return Self(body: body, headings: headings, codeFont: Theme.fontRegular,
                    link: Theme.platformColor(palette.link),
                    surface: Theme.platformColor(palette.surface),
                    rule: NSColor.labelColor.withAlphaComponent(palette.shades.hairline),
                    find: Theme.platformColor(palette.attention).withAlphaComponent(0.3),
                    selection: Theme.platformColor(palette.textSelection))
    }
}

enum NativeMarkdownMenus {
    /// Copy for the code block or table under a right-click; none elsewhere, where the menu around it applies.
    @MainActor static func items(for hit: NativeMarkdownHit?, source: String, textSize: CGFloat,
                                 colorScheme: ColorScheme) -> [MenuAction] {
        guard let hit else { return [] }
        if let code = hit.code {
            let shell = ["sh", "bash", "zsh", "shell", "console", "fish"].contains(hit.codeLanguage?.lowercased() ?? "")
            return [MenuAction(shell ? "Copy Command" : "Copy Code", symbol: "doc.on.doc") { Pasteboard.string = code }]
        }
        if let index = hit.table {
            let tables = CopiedTable.all(in: source)
            guard tables.indices.contains(index) else { return [] }
            let table = tables[index]
            return TableActions.items(table, title: CopiedTable.title(before: table, in: source),
                                      textSize: textSize, colorScheme: colorScheme)
        }
        return []
    }
}
