import SwiftUI
import MarkdownUI
import ImageIO
import UniformTypeIdentifiers

extension EnvironmentValues {
    /// The full Markdown document or message containing the current view, so `TableMenu`
    /// can pick up a heading or title line right above a table.
    @Entry var markdownSource: String? = nil
    /// Starts thread multi-select with the enclosing conversation block, when inside a thread.
    @Entry var selectThreadBlock: (() -> Void)? = nil
    /// Starts block multi-select with the enclosing Markdown block, when inside a Markdown preview.
    @Entry var selectMarkdownBlock: (() -> Void)? = nil
}

extension View {
    /// Right-click or long-press a Markdown table to copy it as aligned text or as a picture.
    /// `textSize` is the table's body text size, so a copied picture matches it.
    func tableMenu(_ content: MarkdownContent, textSize: CGFloat) -> some View {
        modifier(TableMenu(content: content, textSize: textSize))
    }
}

private struct TableMenu: ViewModifier {
    let content: MarkdownContent
    let textSize: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.markdownSource) private var markdownSource
    @Environment(\.selectThreadBlock) private var selectThreadBlock
    @Environment(\.selectMarkdownBlock) private var selectMarkdownBlock

    func body(content view: Content) -> some View {
        view.menu {
            guard let table = CopiedTable(markdown: content.renderMarkdown()) else { return [] }
            let title = markdownSource.flatMap { CopiedTable.title(before: table, in: $0) }
            var actions = TableActions.items(table, title: title, textSize: textSize, colorScheme: colorScheme)
            #if !os(macOS)
            if let selectThreadBlock {
                actions.append(MenuAction("Select Messages…", symbol: "checkmark.circle", action: selectThreadBlock))
            } else if let selectMarkdownBlock {
                actions.append(MenuAction("Select…", symbol: "checkmark.circle", action: selectMarkdownBlock))
            }
            #endif
            return actions
        } preview: {
            TableMenuPreview(content: content, markdownSource: markdownSource, textSize: textSize)
        }
    }
}

/// What a table's menu offers: Copy Table, and its picture copied or shared, with the title over it when there is one.
/// Shared by MarkdownUI's tables and the Mac's selectable replies.
enum TableActions {
    @MainActor static func items(_ table: CopiedTable, title: String?, textSize: CGFloat, colorScheme: ColorScheme) -> [MenuAction] {
        var actions = [MenuAction("Copy Table", symbol: "tablecells") { Pasteboard.setTable(table) }]
        if let title {
            actions.append(MenuAction("Copy Image", symbol: "photo") { copyImage(table, title: nil, textSize: textSize, colorScheme: colorScheme) })
            actions.append(MenuAction("Copy Image with Header", symbol: "photo") { copyImage(table, title: title, textSize: textSize, colorScheme: colorScheme) })
            actions.append(MenuAction("Share Image", symbol: "square.and.arrow.up", children: [
                MenuAction("Without Header…", symbol: "photo") { shareImage(table, title: nil, suggestedTitle: title, textSize: textSize, colorScheme: colorScheme) },
                MenuAction("With Header…", symbol: "photo") { shareImage(table, title: title, suggestedTitle: title, textSize: textSize, colorScheme: colorScheme) },
            ]))
        } else {
            actions.append(MenuAction("Copy Image", symbol: "photo") { copyImage(table, title: nil, textSize: textSize, colorScheme: colorScheme) })
            actions.append(MenuAction("Share Image…", symbol: "square.and.arrow.up") {
                shareImage(table, title: nil, suggestedTitle: nil, textSize: textSize, colorScheme: colorScheme)
            })
        }
        return actions
    }

    @MainActor private static func copyImage(_ table: CopiedTable, title: String?, textSize: CGFloat, colorScheme: ColorScheme) {
        if let png = TableImage.png(table, title: title, textSize: textSize, colorScheme: colorScheme) {
            Pasteboard.setImage(png, ext: "png")
            Haptics.success()
        }
    }

    @MainActor private static func shareImage(_ table: CopiedTable, title: String?, suggestedTitle: String?, textSize: CGFloat, colorScheme: ColorScheme) {
        if let png = TableImage.png(table, title: title, textSize: textSize, colorScheme: colorScheme) {
            Haptics.tap()
            let stem = (suggestedTitle ?? "table")
                .replacingOccurrences(of: #"[^A-Za-z0-9._-]+"#, with: "-", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            ThreadExport.export(png, suggestedName: "\(stem.isEmpty ? "table" : stem).png", contentType: .png)
        }
    }
}

private struct TableMenuPreview: View {
    let content: MarkdownContent
    let markdownSource: String?
    let textSize: CGFloat

    var body: some View {
        if let table = CopiedTable(markdown: content.renderMarkdown()) {
            TableImage(table: table, title: markdownSource.flatMap { CopiedTable.title(before: table, in: $0) }, textSize: textSize)
        }
    }
}

/// A table drawn on its own as it shows in the app, at its size, on the canvas with room around it. A grid,
/// not MarkdownUI's table, whose lines between rows need a second layout pass a renderer doesn't make.
struct TableImage: View {
    let table: CopiedTable
    var title: String? = nil
    let textSize: CGFloat
    var padding: CGFloat? = nil

    var body: some View {
        let last = table.sources.count - 1
        VStack(alignment: .leading, spacing: textSize * 0.85) {
            if let title, !title.isEmpty {
                CappedWidth(max: max(estimatedWidth, textSize * 24)) {
                    Markdown(title)
                        .markdownTheme(.tableImage(textSize: textSize))
                        .markdownTextStyle {
                            FontWeight(.semibold)
                            FontSize(.em(1.05))
                        }
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(table.sources.indices, id: \.self) { row in
                    GridRow {
                        ForEach(table.alignments.indices, id: \.self) { column in
                            cell(table.sources[row][column], header: row == 0, alignment: table.alignments[column])
                        }
                    }
                    if row < last {
                        Theme.hairline.frame(height: 1).gridCellUnsizedAxes(.horizontal)
                    }
                }
            }
            .fixedSize()
        }
        .padding(padding ?? textSize * 1.5)
        .background(Theme.canvas)
    }

    /// Rough natural width of the grid so a long title wraps cleanly to the table's width.
    private var estimatedWidth: CGFloat {
        table.alignments.indices.reduce(CGFloat(0)) { total, col in
            let chars = table.rows.map { $0[col].count }.max() ?? 0
            return total + min(CGFloat(chars) * textSize * 0.56, textSize * 17) + textSize * 1.6
        }
    }

    /// A cell as the app draws one: wrapping past 17 ems, as `MarkdownUI.Theme.prose` does.
    private func cell(_ source: String, header: Bool, alignment: CopiedTable.Alignment) -> some View {
        CappedWidth(max: textSize * 17) {
            Markdown(source)
                .markdownTheme(.tableImage(textSize: textSize))
                .markdownTextStyle {
                    if header { FontWeight(.semibold); FontSize(.em(0.9)) }
                }
                .fixedSize(horizontal: false, vertical: true)
        }
            .padding(.vertical, textSize * 0.55)
            .padding(.horizontal, textSize * 0.8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment.frame)
            .background(header ? Theme.surface : Color.clear)
    }

    /// The table as PNG bytes, at the screen's sharpness, in the appearance it shows in.
    @MainActor static func png(_ table: CopiedTable, title: String? = nil, textSize: CGFloat, colorScheme: ColorScheme) -> Data? {
        let renderer = ImageRenderer(content: TableImage(table: table, title: title, textSize: textSize).environment(\.colorScheme, colorScheme))
        #if os(iOS)
        renderer.scale = 3
        #else
        renderer.scale = 2
        #endif
        guard let image = renderer.cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// The rendered width in points of `table` without outer padding, so message snapshots widen to fit wide tables.
    @MainActor static func measuredWidth(_ table: CopiedTable, textSize: CGFloat) -> CGFloat {
        let renderer = ImageRenderer(content: TableImage(table: table, textSize: textSize, padding: 0))
        renderer.scale = 1
        return CGFloat(renderer.cgImage?.width ?? 0)
    }
}

private extension CopiedTable.Alignment {
    var frame: SwiftUI.Alignment {
        switch self {
        case .leading: .topLeading
        case .center: .top
        case .trailing: .topTrailing
        }
    }
}

extension Pasteboard {
    /// A table as aligned text, with tab-separated rows alongside for apps that paste into cells.
    static func setTable(_ table: CopiedTable) {
        #if os(iOS)
        UIPasteboard.general.setItems([[
            UTType.utf8PlainText.identifier: table.text,
            UTType.utf8TabSeparatedText.identifier: table.tabSeparated,
        ]])
        #else
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(table.text, forType: .string)
        pb.setString(table.tabSeparated, forType: NSPasteboard.PasteboardType(UTType.utf8TabSeparatedText.identifier))
        #endif
    }
}
