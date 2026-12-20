import SwiftUI
import MarkdownUI

extension MarkdownUI.Theme {
    /// Markdown files in the files panel: the prose style at reading size, a size down on the Mac.
    #if os(macOS)
    @MainActor static let swarm: MarkdownUI.Theme = prose(body: 14, headings: 1, wideTables: false)
    #else
    @MainActor static let swarm: MarkdownUI.Theme = prose(body: 16, headings: 1, wideTables: false)
    #endif
    /// Presenter mode: large enough to read as notes on a call or across a shared screen.
    @MainActor static let presenter: MarkdownUI.Theme = prose(body: TextPane.presenterSize, headings: 1, wideTables: false)
    /// A table cell in a copied picture of the table, at the size the table shows at.
    @MainActor static func tableImage(textSize: CGFloat) -> MarkdownUI.Theme {
        if let theme = tableImageThemes[textSize] { return theme }
        // A cell is a paragraph here, spaced as a table cell rather than as body text.
        let theme = prose(body: textSize, headings: 1, wideTables: false)
            .paragraph { $0.label.relativeLineSpacing(.em(0.3)) }
        tableImageThemes[textSize] = theme
        return theme
    }

    /// Static prose theme for `ImageRenderer` snapshots (conversations and Markdown previews):
    /// replaces horizontal scroll containers on code blocks and uses `TableImage` so table
    /// borders draw cleanly in a single render pass.
    @MainActor static func exportProse(body: CGFloat, headings: CGFloat) -> MarkdownUI.Theme {
        prose(body: body, headings: headings, wideTables: false)
            .codeBlock { configuration in
                let language = configuration.language?.trimmingCharacters(in: .whitespaces) ?? ""
                let hasLanguage = !language.isEmpty
                VStack(alignment: .leading, spacing: 0) {
                    if hasLanguage {
                        Text(language.uppercased())
                            .font(.system(size: (body * 0.66).rounded(), weight: .semibold))
                            .tracking(body * 0.04)
                            .foregroundStyle(.tertiary)
                            .relativePadding(.horizontal, length: .em(1.2))
                            .relativePadding(.top, length: .em(0.85))
                    }
                    configuration.label
                        .fixedSize(horizontal: false, vertical: true)
                        .relativeLineSpacing(.em(0.38))
                        .markdownTextStyle {
                            FontFamily(.custom(Theme.fontRegular))
                            FontSize(.em(0.84))
                        }
                        .relativePadding(.horizontal, length: .em(1.2))
                        .relativePadding(.top, length: .em(hasLanguage ? 0.45 : 1))
                        .relativePadding(.bottom, length: .em(1))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface, in: RoundedRectangle.rounded(Radius.s + 2))
                .overlay {
                    RoundedRectangle.rounded(Radius.s + 2)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                }
                .relativePadding(.bottom, length: .em(0.9))
                .markdownMargin(top: .em(1.4), bottom: .em(0.9))
            }
            .table { configuration in
                Group {
                    if let table = CopiedTable(markdown: configuration.content.renderMarkdown()) {
                        TableImage(table: table, textSize: body, padding: 0)
                    } else {
                        configuration.label
                    }
                }
                .markdownMargin(top: .em(1.2), bottom: .em(1.6))
            }
    }

    @MainActor private static var tableImageThemes: [CGFloat: MarkdownUI.Theme] = [:]

    /// The app's Markdown typography for documents and replies, after the Desertant Obsidian theme.
    /// Every space is in ems, so the theme keeps its proportions at any size.
    /// `headings` scales how far headings grow past the body, smaller in a chat reply.
    @MainActor static func prose(body: CGFloat, headings: CGFloat, wideTables: Bool) -> MarkdownUI.Theme {
        func grow(_ size: CGFloat) -> CGFloat { 1 + (size - 1) * headings }
        let link = Theme.link
        let rule = Theme.hairline
        let edge = Theme.hairline

        var theme = MarkdownUI.Theme()
            .text {
                ForegroundColor(.primary)
                FontSize(body)
            }
            .code {
                FontFamily(.custom(Theme.fontRegular))
                FontSize(.em(0.88))
                BackgroundColor(Theme.surface)
            }
            .strong { FontWeight(.semibold) }
            .emphasis { FontStyle(.italic) }
            .strikethrough { StrikethroughStyle(.single) }
            .link { ForegroundColor(link) }
            .paragraph { configuration in
                configuration.label
                    .fixedSize(horizontal: false, vertical: true)
                    .relativeLineSpacing(.em(0.36))
                    .markdownMargin(top: .em(0), bottom: .em(1.1))
            }
        theme = theme
            .heading1 { configuration in
                configuration.label
                    .relativeLineSpacing(.em(0.08))
                    .markdownMargin(top: .em(1.9), bottom: .em(0.75))
                    .markdownTextStyle { FontWeight(.semibold); FontSize(.em(grow(1.6))); TextTracking(body * grow(1.6) * -0.018) }
            }
            .heading2 { configuration in
                configuration.label
                    .relativeLineSpacing(.em(0.1))
                    .markdownMargin(top: .em(2.1), bottom: .em(0.65))
                    .markdownTextStyle { FontWeight(.semibold); FontSize(.em(grow(1.3))); TextTracking(body * grow(1.3) * -0.01) }
            }
            .heading3 { configuration in
                configuration.label
                    .relativeLineSpacing(.em(0.15))
                    .markdownMargin(top: .em(1.8), bottom: .em(0.55))
                    .markdownTextStyle { FontWeight(.semibold); FontSize(.em(grow(1.1))); TextTracking(body * grow(1.1) * -0.004) }
            }
        theme = theme
            .heading4 { configuration in
                configuration.label
                    .markdownMargin(top: .em(1.6), bottom: .em(0.45))
                    .markdownTextStyle { FontWeight(.semibold) }
            }
            .heading5 { configuration in
                configuration.label
                    .markdownMargin(top: .em(1.1), bottom: .em(0.25))
                    .markdownTextStyle {
                        FontWeight(.semibold); FontSize(.em(0.9)); FontCapsVariant(.lowercaseSmallCaps)
                        TextTracking(body * 0.065); ForegroundColor(.secondary)
                    }
            }
            .heading6 { configuration in
                configuration.label
                    .markdownMargin(top: .em(1), bottom: .em(0.25))
                    .markdownTextStyle {
                        FontWeight(.semibold); FontSize(.em(0.85)); FontCapsVariant(.lowercaseSmallCaps)
                        TextTracking(body * 0.075); ForegroundColor(Color.secondary.opacity(0.75))
                    }
            }
        theme = theme
            .list { configuration in
                configuration.label
                    .markdownMargin(top: .em(0.4), bottom: .em(1.5))
            }
            .listItem { configuration in
                // Items further apart than a wrapped item's lines, so each reads as one.
                configuration.label
                    .relativeLineSpacing(.em(0.3))
                    .markdownMargin(top: .em(0.6))
            }
            .bulletedListMarker { configuration in
                bullet(level: configuration.listLevel, body: body)
            }
            .numberedListMarker { configuration in
                Text("\(configuration.itemNumber).")
                    .monospacedDigit()
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
                    .relativeFrame(minWidth: .em(1.15), alignment: .trailing)
                    .relativePadding(.trailing, length: .em(0.15))
            }
            .taskListMarker { configuration in
                Image(systemName: configuration.isCompleted ? "checkmark.square.fill" : "square")
                    .foregroundStyle(configuration.isCompleted ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                    .imageScale(.small)
                    .relativeFrame(minWidth: .em(1.15), alignment: .trailing)
                    .relativePadding(.trailing, length: .em(0.15))
            }
        theme = theme
            .blockquote { configuration in
                quote(configuration.label)
            }
        theme = theme
            .codeBlock { configuration in
                let language = configuration.language?.trimmingCharacters(in: .whitespaces) ?? ""
                let hasLanguage = !language.isEmpty
                VStack(alignment: .leading, spacing: 0) {
                    if hasLanguage {
                        Text(language.uppercased())
                            .font(.system(size: (body * 0.66).rounded(), weight: .semibold))
                            .tracking(body * 0.04)
                            .foregroundStyle(.tertiary)
                            .relativePadding(.horizontal, length: .em(1.2))
                            .relativePadding(.top, length: .em(0.85))
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        configuration.label
                            .fixedSize(horizontal: false, vertical: true)
                            .relativeLineSpacing(.em(0.38))
                            .markdownTextStyle {
                                FontFamily(.custom(Theme.fontRegular))
                                FontSize(.em(0.84))
                            }
                            .relativePadding(.horizontal, length: .em(1.2))
                            .relativePadding(.top, length: .em(hasLanguage ? 0.45 : 1))
                            .relativePadding(.bottom, length: .em(1))
                    }
                }
                .background(Theme.surface, in: RoundedRectangle.rounded(Radius.s + 2))
                .overlay {
                    RoundedRectangle.rounded(Radius.s + 2)
                        .strokeBorder(edge, lineWidth: 0.5)
                }
                .copiesOnTap(configuration.content)
                .macMenu {
                    let shell = ["sh", "bash", "zsh", "shell", "console", "fish"].contains(language.lowercased())
                    return [MenuAction(shell ? "Copy Command" : "Copy Code", symbol: "doc.on.doc") {
                        Pasteboard.string = configuration.content.trimmingTrailingNewlines
                    }]
                }
                // Padding, not only a margin: inside a list item the margin under a block is dropped.
                .relativePadding(.bottom, length: .em(0.9))
                .markdownMargin(top: .em(1.4), bottom: .em(0.9))
            }
        theme = theme
            .table { configuration in
                #if os(macOS)
                let table = styledTable(configuration.label, rule: rule)
                    .tableMenu(configuration.content, textSize: body)
                Group {
                    if wideTables {
                        WideTable { table }
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            table.padding(Space.s)
                        }
                        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                        .padding(-Space.s)
                    }
                }
                .markdownMargin(top: .em(1.4), bottom: .em(1.9))
                #else
                let table = styledTable(configuration.label, rule: rule)
                Group {
                    if wideTables {
                        WideTable(menuContent: configuration.content, menuTextSize: body) { table }
                    } else {
                        ZStack(alignment: .leading) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                table.padding(Space.s)
                            }
                            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                        }
                        .contentShape(Rectangle())
                        .tableMenu(configuration.content, textSize: body)
                        .padding(-Space.s)
                    }
                }
                .markdownMargin(top: .em(1.4), bottom: .em(1.9))
                #endif
            }
            .tableCell { configuration in
                CappedWidth(max: body * 17) {
                    configuration.label
                        .markdownTextStyle {
                            if configuration.row == 0 { FontWeight(.semibold); FontSize(.em(0.9)) }
                        }
                        .relativeLineSpacing(.em(0.3))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .relativePadding(.vertical, length: .em(0.6))
                .relativePadding(.horizontal, length: .em(0.85))
            }
        theme = theme
            .thematicBreak {
                Rectangle()
                    .fill(rule)
                    .frame(height: 1)
                    .markdownMargin(top: .em(3), bottom: .em(3))
            }
            .image { configuration in
                configuration.label
                    .clipShape(RoundedRectangle.rounded(Radius.s + 2))
                    .markdownMargin(top: .em(0.5), bottom: .em(1.2))
            }
        return theme
    }

    /// A dot in the accent at the top level, a ring below it, then a dash.
    @MainActor @ViewBuilder private static func bullet(level: Int, body: CGFloat) -> some View {
        let mark: Text = switch level {
        case 1: Text("●").font(.system(size: body * 0.36)).foregroundColor(Color.secondary.opacity(0.7))
        case 2: Text("○").font(.system(size: body * 0.42, weight: .bold)).foregroundColor(Color.secondary.opacity(0.55))
        default: Text("–").foregroundColor(Color.secondary.opacity(0.6))
        }
        // Centered in a column as wide as a number's, so bulleted and numbered text line up.
        mark
            .relativeFrame(minWidth: .em(1.15), alignment: .center)
            .relativePadding(.trailing, length: .em(0.15))
    }

    /// An accent bar on a faint accent card, rounded on the right.
    @MainActor private static func quote(_ label: some View) -> some View {
        label
            .relativeLineSpacing(.em(0.32))
            .relativePadding(.vertical, length: .em(0.9))
            .relativePadding(.horizontal, length: .em(1.2))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.03))
            .overlay(alignment: .leading) { Color.primary.opacity(0.18).frame(width: 3) }
            .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: Radius.s + 2, topTrailingRadius: Radius.s + 2, style: .continuous))
            .fixedSize(horizontal: false, vertical: true)
            .markdownMargin(top: .em(1.4), bottom: .em(1.9))
    }

    /// Rules between rows only, and a tinted header row.
    @MainActor private static func styledTable(_ label: some View, rule: Color) -> some View {
        label
            .fixedSize(horizontal: true, vertical: true)
            .markdownTableBorderStyle(.init(.horizontalBorders, color: rule))
            .markdownTableBackgroundStyle(.init { row, _ in row == 0 ? Theme.surface : Color.clear })
    }
}
