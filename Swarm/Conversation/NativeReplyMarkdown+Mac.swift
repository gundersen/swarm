import AppKit

/// Converts semantic blocks into one text storage, including native table cells.
/// Explicit styles avoid depending on a text view's interpretation of Markdown intents.
enum NativeReplyMarkdown {
    static func render(_ source: String, size: CGFloat, finding: String?) -> NSAttributedString {
        guard let parsed = try? AttributedString(markdown: source, options: .init(
            interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)) else {
            return NSAttributedString(string: source, attributes: [.font: NSFont.systemFont(ofSize: size)])
        }
        let result = NSMutableAttributedString(string: "")
        var previousBlock: Int?
        var seenItems = Set<Int>()
        var tables: [Int: NSTextTable] = [:]
        var paragraph = NSMutableParagraphStyle()
        var blockFont = NSFont.systemFont(ofSize: size)
        var code = false
        var quote = false
        var header = false

        for run in parsed.runs {
            let components = run.presentationIntent?.components ?? []
            let block = components.first?.identity ?? 0
            if previousBlock != block {
                // The parser joins blocks without separators. Inline runs within one block stay joined.
                if result.length > 0, !result.string.hasSuffix("\n") {
                    result.append(NSAttributedString(string: "\n", attributes: result.attributes(at: result.length - 1, effectiveRange: nil)))
                }
                previousBlock = block
                paragraph = NSMutableParagraphStyle()
                paragraph.paragraphSpacing = size * 0.65
                paragraph.lineSpacing = size * 0.2
                blockFont = NSFont.systemFont(ofSize: size)
                code = false
                quote = false
                header = false
                var item: (id: Int, number: Int)?
                var ordered = false
                var listDepth = 0
                var column: Int?
                var row = 0
                var table: NSTextTable?
                var alignment: NSTextAlignment = .left
                for component in components {
                    switch component.kind {
                    case .header(let level):
                        blockFont = NSFont.systemFont(ofSize: size * (1 + CGFloat(7 - level) * 0.09), weight: .semibold)
                    case .codeBlock:
                        code = true
                        paragraph.paragraphSpacing = 0
                        blockFont = NSFont.monospacedSystemFont(ofSize: size * 0.88, weight: .regular)
                        paragraph.headIndent = size * 0.7
                        paragraph.firstLineHeadIndent = paragraph.headIndent
                    case .blockQuote:
                        quote = true
                        paragraph.headIndent += size
                        paragraph.firstLineHeadIndent = paragraph.headIndent
                    case .listItem(let number):
                        if item == nil { item = (component.identity, number) }
                    case .orderedList:
                        if listDepth == 0 { ordered = true }
                        listDepth += 1
                    case .unorderedList:
                        listDepth += 1
                    case .tableCell(let index): column = index
                    case .tableRow(let index): row = index
                    case .tableHeaderRow: header = true
                    case .table(let columns):
                        if let existing = tables[component.identity] { table = existing }
                        else {
                            let created = NSTextTable()
                            created.numberOfColumns = columns.count
                            created.layoutAlgorithm = .automaticLayoutAlgorithm
                            created.collapsesBorders = true
                            created.setValue(100, type: .percentageValueType, for: .width)
                            tables[component.identity] = created
                            table = created
                        }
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
                if let table, let column {
                    let cell = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
                    cell.setWidth(size * 0.45, type: .absoluteValueType, for: .padding)
                    cell.setWidth(0.5, type: .absoluteValueType, for: .border)
                    cell.setBorderColor(.separatorColor)
                    if header { cell.backgroundColor = .quaternaryLabelColor }
                    paragraph.textBlocks = [cell]
                    paragraph.alignment = alignment
                    paragraph.paragraphSpacing = 0
                    if header { blockFont = NSFont.systemFont(ofSize: size, weight: .semibold) }
                }
                if let item {
                    paragraph.headIndent = CGFloat(listDepth) * size * 1.6
                    paragraph.firstLineHeadIndent = paragraph.headIndent
                    paragraph.tabStops = [NSTextTab(textAlignment: .left, location: paragraph.headIndent)]
                    if seenItems.insert(item.id).inserted {
                        paragraph.firstLineHeadIndent = max(0, paragraph.headIndent - size * 1.4)
                        let marker = ordered ? "\(item.number).\t" : "•\t"
                        result.append(NSAttributedString(string: marker, attributes: [
                            .font: blockFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]))
                    }
                }
            }
            var font = blockFont
            let inline = run.inlinePresentationIntent
            if inline?.contains(.code) == true { font = NSFont.monospacedSystemFont(ofSize: size * 0.88, weight: .regular) }
            if inline?.contains(.stronglyEmphasized) == true { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
            if inline?.contains(.emphasized) == true { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: quote ? NSColor.secondaryLabelColor : NSColor.labelColor,
                .paragraphStyle: paragraph
            ]
            if code || inline?.contains(.code) == true { attributes[.backgroundColor] = NSColor.quaternaryLabelColor }
            if inline?.contains(.strikethrough) == true { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link { attributes[.link] = link }
            result.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attributes))
        }
        // Each cell needs its own paragraph terminator, including the last cell of a table.
        if !paragraph.textBlocks.isEmpty, !result.string.hasSuffix("\n") {
            result.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: paragraph, .font: blockFont]))
        }
        if let finding, !finding.isEmpty {
            let text = result.string as NSString
            var rest = NSRange(location: 0, length: text.length)
            while rest.length > 0 {
                let match = text.range(of: finding, options: [.caseInsensitive, .diacriticInsensitive], range: rest)
                if match.location == NSNotFound { break }
                result.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.3), range: match)
                rest = NSRange(location: NSMaxRange(match), length: text.length - NSMaxRange(match))
            }
        }
        return result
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
                if nearest == nil || abs(match.location - first.1) < abs(nearest!.location - first.1) { nearest = match }
                rest = NSRange(location: NSMaxRange(match), length: text.length - NSMaxRange(match))
            }
            if let nearest { return nearest }
            return NSRange(location: first.1, length: last.1 - first.1 + 1)
        }
        let caret = survivors.first(where: { $0.0 >= lower })?.1 ?? b.count
        return NSRange(location: caret, length: 0)
    }
}
