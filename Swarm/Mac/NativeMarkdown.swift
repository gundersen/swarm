import AppKit

/// Markdown as one attributed string for one native text view, so a drag on the Mac selects
/// across paragraphs, lists, code and tables. SwiftUI's selectable text stops at the edge of each
/// MarkdownUI block. Styles are set here, after the app's prose theme, so the look doesn't depend
/// on how a text view reads Markdown intents. Uses AppKit only, so `tests/mac` can compile it alone.
enum NativeMarkdown {
    struct Style: Hashable {
        var body: CGFloat
        /// How far headings grow past the body: 1 in documents, less in a reply.
        var headings: CGFloat = 1
        var codeFont: String? = nil
        var text: NSColor = .labelColor
        var secondary: NSColor = .secondaryLabelColor
        var link: NSColor = .linkColor
        var surface: NSColor = .quaternaryLabelColor
        var rule: NSColor = .separatorColor
        var find: NSColor = NSColor.systemYellow.withAlphaComponent(0.3)
        /// Behind selected text; the system's when nil.
        var selection: NSColor? = nil
    }

    /// The index of the piece a character came from, in `render`'s `pieces`.
    static let piece = NSAttributedString.Key("SwarmMarkdownPiece")
    /// On every character of a code block: the block's code, for Copy Code.
    static let code = NSAttributedString.Key("SwarmMarkdownCode")
    /// The code block's language, when it names one.
    static let codeLanguage = NSAttributedString.Key("SwarmMarkdownCodeLanguage")
    /// On every character of a table: which table of its piece it is, from 0, for Copy Table.
    static let table = NSAttributedString.Key("SwarmMarkdownTable")

    /// One paragraph, list item paragraph, table cell or code block, as the parser hands them over.
    private struct Unit {
        var range: NSRange
        var heading: Int?
        var code = false
        /// The table, list and quote it's in, as parser identities kept apart by piece.
        var table: Int?
        var list: Int?
        var quote: Int?
    }

    /// Each piece is parsed on its own and joined in order: a document's blocks, so a right-click
    /// can tell which block it's on, or a reply as one piece. Relative links resolve against `baseURL`.
    static func render(_ pieces: [String], style: Style, baseURL: URL? = nil, finding: String? = nil) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var units: [Unit] = []
        for (index, source) in pieces.enumerated() {
            append(source, index: index, style: style, baseURL: baseURL, to: result, units: &units)
        }
        space(units, in: result, style: style)
        if let finding, !finding.isEmpty {
            let text = result.string as NSString
            var rest = NSRange(location: 0, length: text.length)
            while rest.length > 0 {
                let match = text.range(of: finding, options: [.caseInsensitive, .diacriticInsensitive], range: rest)
                if match.location == NSNotFound { break }
                result.addAttribute(.backgroundColor, value: style.find, range: match)
                rest = NSRange(location: NSMaxRange(match), length: text.length - NSMaxRange(match))
            }
        }
        return result
    }

    private static func append(_ source: String, index: Int, style: Style, baseURL: URL?,
                               to result: NSMutableAttributedString, units: inout [Unit]) {
        let size = style.body
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: source, options: options, baseURL: baseURL) else {
            separate(result)
            let start = result.length
            result.append(NSAttributedString(string: source, attributes: [
                .font: NSFont.systemFont(ofSize: size), .foregroundColor: style.text, Self.piece: index]))
            units.append(Unit(range: NSRange(location: start, length: result.length - start)))
            return
        }
        // Parser identities count from the start of each piece, so they're kept apart by piece.
        func scoped(_ identity: Int) -> Int { index << 32 | identity }
        var previousBlock: Int?
        var seenItems = Set<Int>()
        var tables: [Int: (table: NSTextTable, ordinal: Int)] = [:]
        var quotes: [Int: NSTextBlock] = [:]
        var paragraph = NSMutableParagraphStyle()
        var blockFont = NSFont.systemFont(ofSize: size)
        var blockColor = style.text
        var unit = Unit(range: NSRange(location: result.length, length: 0))
        var codeLanguage: String?
        var tableOrdinal: Int?

        func finish() {
            guard previousBlock != nil else { return }
            unit.range.length = result.length - unit.range.location
            if unit.code, unit.range.length > 0 {
                let code = (result.string as NSString).substring(with: unit.range)
                    .trimmingCharacters(in: .newlines)
                result.addAttribute(Self.code, value: code, range: unit.range)
                if let codeLanguage { result.addAttribute(Self.codeLanguage, value: codeLanguage, range: unit.range) }
            }
            units.append(unit)
        }

        for run in parsed.runs {
            let components = run.presentationIntent?.components ?? []
            let block = components.first?.identity ?? 0
            if previousBlock != block {
                finish()
                separate(result)
                previousBlock = block
                unit = Unit(range: NSRange(location: result.length, length: 0))
                codeLanguage = nil
                tableOrdinal = nil
                paragraph = NSMutableParagraphStyle()
                paragraph.lineSpacing = size * 0.36
                blockFont = NSFont.systemFont(ofSize: size)
                blockColor = style.text
                var item: (id: Int, number: Int)?
                var ordered = false
                var listDepth = 0
                var column: Int?
                var row = 0
                var header = false
                var table: (table: NSTextTable, ordinal: Int)?
                var alignment: NSTextAlignment = .natural
                var codeBlock: NSTextBlock?
                // Innermost first, so the outermost quote and list are the last seen.
                var quoteBlocks: [NSTextBlock] = []
                for component in components {
                    switch component.kind {
                    case .header(let level):
                        unit.heading = level
                        let grow = 1 + (headingScale(level) - 1) * style.headings
                        blockFont = NSFont.systemFont(ofSize: size * grow, weight: .semibold)
                        paragraph.lineSpacing = size * 0.1
                        if level >= 5 { blockColor = style.secondary }
                    case .codeBlock(let language):
                        unit.code = true
                        codeLanguage = language?.trimmingCharacters(in: .whitespaces)
                        if codeLanguage?.isEmpty == true { codeLanguage = nil }
                        blockFont = monospaced(style, size: size * 0.84)
                        paragraph.lineSpacing = size * 0.84 * 0.38
                        let card = NSTextBlock()
                        // A block with no width set draws nothing: as wide as the column.
                        card.setValue(100, type: .percentageValueType, for: .width)
                        card.backgroundColor = style.surface
                        card.setWidth(0.5, type: .absoluteValueType, for: .border)
                        card.setBorderColor(style.rule)
                        card.setWidth(size, type: .absoluteValueType, for: .padding)
                        card.setWidth(size * 0.7, type: .absoluteValueType, for: .padding, edge: .minY)
                        card.setWidth(size * 0.7, type: .absoluteValueType, for: .padding, edge: .maxY)
                        codeBlock = card
                    case .blockQuote:
                        unit.quote = scoped(component.identity)
                        let quote = quotes[component.identity] ?? {
                            let bar = NSTextBlock()
                            bar.setValue(100, type: .percentageValueType, for: .width)
                            bar.backgroundColor = style.text.withAlphaComponent(0.03)
                            bar.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
                            bar.setBorderColor(style.text.withAlphaComponent(0.18), for: .minX)
                            bar.setWidth(size * 1.2, type: .absoluteValueType, for: .padding, edge: .minX)
                            bar.setWidth(size * 1.2, type: .absoluteValueType, for: .padding, edge: .maxX)
                            bar.setWidth(size * 0.5, type: .absoluteValueType, for: .padding, edge: .minY)
                            bar.setWidth(size * 0.5, type: .absoluteValueType, for: .padding, edge: .maxY)
                            quotes[component.identity] = bar
                            return bar
                        }()
                        quoteBlocks.append(quote)
                    case .listItem(let number):
                        if item == nil { item = (component.identity, number) }
                    case .orderedList:
                        if listDepth == 0 { ordered = true }
                        listDepth += 1
                        unit.list = scoped(component.identity)
                    case .unorderedList:
                        listDepth += 1
                        unit.list = scoped(component.identity)
                    case .tableCell(let index): column = index
                    case .tableRow(let index): row = index
                    case .tableHeaderRow: header = true
                    case .table(let columns):
                        if let existing = tables[component.identity] {
                            table = existing
                        } else {
                            let created = NSTextTable()
                            created.numberOfColumns = columns.count
                            created.layoutAlgorithm = .automaticLayoutAlgorithm
                            created.collapsesBorders = true
                            created.setValue(100, type: .percentageValueType, for: .width)
                            table = (created, tables.count)
                            tables[component.identity] = table
                        }
                        unit.table = scoped(component.identity)
                        tableOrdinal = table?.ordinal
                        if let column, columns.indices.contains(column) {
                            switch columns[column].alignment {
                            case .center: alignment = .center
                            case .right: alignment = .right
                            default: break
                            }
                        }
                    default: break
                    }
                }
                var blocks: [NSTextBlock] = quoteBlocks.reversed()
                if let codeBlock { blocks.append(codeBlock) }
                if let table, let column {
                    let cell = NSTextTableBlock(table: table.table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
                    cell.setWidth(size * 0.45, type: .absoluteValueType, for: .padding)
                    cell.setWidth(size * 0.7, type: .absoluteValueType, for: .padding, edge: .minX)
                    cell.setWidth(size * 0.7, type: .absoluteValueType, for: .padding, edge: .maxX)
                    // Rules between rows only, and a tinted header row, as the theme draws tables.
                    cell.setWidth(0.5, type: .absoluteValueType, for: .border, edge: .maxY)
                    cell.setBorderColor(style.rule, for: .maxY)
                    if header {
                        cell.backgroundColor = style.surface
                        blockFont = NSFont.systemFont(ofSize: size * 0.9, weight: .semibold)
                    }
                    blocks.append(cell)
                    paragraph.alignment = alignment
                    paragraph.lineSpacing = size * 0.3
                }
                paragraph.textBlocks = blocks
                if let item {
                    paragraph.headIndent = CGFloat(listDepth) * size * 1.6
                    paragraph.firstLineHeadIndent = paragraph.headIndent
                    paragraph.tabStops = [NSTextTab(textAlignment: .left, location: paragraph.headIndent)]
                    if seenItems.insert(item.id).inserted {
                        paragraph.firstLineHeadIndent = max(0, paragraph.headIndent - size * 1.4)
                        let marker = ordered ? "\(item.number).\t" : bullet(depth: listDepth) + "\t"
                        result.append(NSAttributedString(string: marker, attributes: [
                            .font: ordered ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium) : blockFont,
                            .foregroundColor: style.secondary, .paragraphStyle: paragraph, Self.piece: index]))
                    }
                }
            }
            var font = blockFont
            let inline = run.inlinePresentationIntent
            if inline?.contains(.code) == true { font = monospaced(style, size: blockFont.pointSize * 0.88) }
            if inline?.contains(.stronglyEmphasized) == true { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
            if inline?.contains(.emphasized) == true { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: blockColor, .paragraphStyle: paragraph, Self.piece: index,
            ]
            if let ordinal = tableOrdinal { attributes[Self.table] = ordinal }
            if inline?.contains(.code) == true, !unit.code { attributes[.backgroundColor] = style.surface }
            if inline?.contains(.strikethrough) == true { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link {
                attributes[.link] = link
                attributes[.foregroundColor] = style.link
            }
            result.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attributes))
        }
        finish()
        // Each cell needs its own paragraph terminator, including the last cell of a table.
        if !paragraph.textBlocks.isEmpty, !result.string.hasSuffix("\n") {
            result.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: paragraph, .font: blockFont, Self.piece: index]))
        }
    }

    /// The parser joins blocks without separators. Inline runs within one block stay joined.
    private static func separate(_ result: NSMutableAttributedString) {
        guard result.length > 0, !result.string.hasSuffix("\n") else { return }
        result.append(NSAttributedString(string: "\n", attributes: result.attributes(at: result.length - 1, effectiveRange: nil)))
    }

    /// The theme's space between blocks, in ems of the body: one paragraph setting per gap, since
    /// spacing in a text view adds up where the theme's margins collapse to the larger.
    private static func space(_ units: [Unit], in result: NSMutableAttributedString, style: Style) {
        let size = style.body
        let tops: [CGFloat] = [1.9, 2.1, 1.8, 1.6, 1.1, 1]
        let bottoms: [CGFloat] = [0.75, 0.65, 0.55, 0.45, 0.25, 0.25]
        func grow(_ level: Int) -> CGFloat { 1 + (headingScale(level) - 1) * style.headings }
        func top(_ unit: Unit) -> CGFloat { unit.heading.map { tops[$0 - 1] * grow($0) } ?? 0 }
        func bottom(_ unit: Unit) -> CGFloat { unit.heading.map { bottoms[$0 - 1] * grow($0) } ?? 1.1 }
        let text = result.string as NSString
        for (previous, next) in zip(units, units.dropFirst()) {
            if let table = previous.table, table == next.table, previous.list == next.list { continue }
            let ems: CGFloat = if let list = previous.list, list == next.list { 0.35 }
                else if let quote = previous.quote, quote == next.quote { 0.6 }
                else { max(bottom(previous), top(next)) }
            let gap = ems * size
            guard previous.range.length > 0, next.range.location < text.length else { continue }
            let last = text.paragraphRange(for: NSRange(location: max(NSMaxRange(previous.range) - 1, previous.range.location), length: 0))
            let first = text.paragraphRange(for: NSRange(location: next.range.location, length: 0))
            // Spacing set inside a code block, quote or table cell lands inside its box: the gap
            // goes on the plain paragraph beside it instead.
            if !hasBlocks(result, at: last.location) {
                restyle(result, last) { $0.paragraphSpacing = gap }
            } else if !hasBlocks(result, at: first.location) {
                restyle(result, first) { $0.paragraphSpacingBefore = gap }
            } else if let block = outerBlock(result, at: last.location) {
                block.setWidth(gap, type: .absoluteValueType, for: .margin, edge: .maxY)
            } else if let block = outerBlock(result, at: first.location) {
                block.setWidth(gap, type: .absoluteValueType, for: .margin, edge: .minY)
            }
        }
    }

    /// The code block or quote around a paragraph; never a table cell, whose margin would open a gap inside its table.
    private static func outerBlock(_ text: NSAttributedString, at location: Int) -> NSTextBlock? {
        guard let block = (text.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle)?
            .textBlocks.first, !(block is NSTextTableBlock) else { return nil }
        return block
    }

    private static func hasBlocks(_ text: NSAttributedString, at location: Int) -> Bool {
        guard location < text.length,
              let style = text.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle
        else { return false }
        return !style.textBlocks.isEmpty
    }

    private static func restyle(_ text: NSMutableAttributedString, _ range: NSRange, _ change: (NSMutableParagraphStyle) -> Void) {
        var styles: [(NSRange, NSParagraphStyle)] = []
        text.enumerateAttribute(.paragraphStyle, in: range) { value, at, _ in
            if let style = value as? NSParagraphStyle { styles.append((at, style)) }
        }
        for (at, style) in styles {
            guard let copy = style.mutableCopy() as? NSMutableParagraphStyle else { continue }
            change(copy)
            text.addAttribute(.paragraphStyle, value: copy, range: at)
        }
    }

    /// The theme's heading sizes, in ems of the body.
    private static func headingScale(_ level: Int) -> CGFloat {
        [1.6, 1.3, 1.1, 1, 0.9, 0.85][min(max(level, 1), 6) - 1]
    }

    private static func monospaced(_ style: Style, size: CGFloat) -> NSFont {
        style.codeFont.flatMap { NSFont(name: $0, size: size) } ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// A dot at the top level, a ring below it, then a dash, as the theme marks lists.
    private static func bullet(depth: Int) -> String {
        switch depth {
        case ...1: "•"
        case 2: "◦"
        default: "–"
        }
    }

    /// Keep endpoints anchored when streaming reparses Markdown before or after a selection.
    static func selection(_ range: NSRange, from old: String, to new: String) -> NSRange {
        let a = Array(old.utf16), b = Array(new.utf16)
        var prefix = 0
        while prefix < min(a.count, b.count), a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < min(a.count, b.count) - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        let lower = min(range.location, a.count)
        let upper = min(NSMaxRange(range), a.count)
        if upper <= prefix { return NSRange(location: lower, length: upper - lower) }
        if lower >= a.count - suffix {
            return NSRange(location: lower + b.count - a.count, length: upper - lower)
        }
        // Closing Markdown can remove delimiters at the start while appending words at the
        // end. Prefix/suffix offsets alone lose the unchanged text between those edits.
        let changes = b.difference(from: a)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in changes {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        let oldPositions = a.indices.filter { !removed.contains($0) }
        let newPositions = b.indices.filter { !inserted.contains($0) }
        let survivors = zip(oldPositions, newPositions)
        let selected = survivors.filter { $0.0 >= lower && $0.0 < upper }
        if let first = selected.first, let last = selected.last {
            // A character diff may align the final "o" in "hello" to the one in a newly
            // appended "world". Prefer the intact selected text near its mapped start.
            let needle = (old as NSString).substring(with: NSRange(location: lower, length: upper - lower))
            let text = new as NSString
            var rest = NSRange(location: 0, length: text.length)
            var nearest: NSRange?
            while rest.length > 0, !needle.isEmpty {
                let match = text.range(of: needle, range: rest)
                if match.location == NSNotFound { break }
                if nearest.map({ abs(match.location - first.1) < abs($0.location - first.1) }) ?? true { nearest = match }
                rest = NSRange(location: NSMaxRange(match), length: text.length - NSMaxRange(match))
            }
            if let nearest { return nearest }
            return NSRange(location: first.1, length: last.1 - first.1 + 1)
        }
        let caret = survivors.first(where: { $0.0 >= lower })?.1 ?? b.count
        return NSRange(location: caret, length: 0)
    }
}

