import Foundation
import MarkdownUI

/// A Markdown table as plain cells, for copying as aligned text or as rows a spreadsheet pastes into cells.
struct CopiedTable: Equatable {
    enum Alignment: Equatable { case leading, center, trailing }

    /// The header row first, each cell's text without its Markdown.
    let rows: [[String]]
    /// The same cells with their Markdown, for drawing them.
    let sources: [[String]]
    let alignments: [Alignment]

    /// Parses the Markdown MarkdownUI gives a table block: a header, the delimiter row, then the body.
    init?(markdown: String) {
        let lines = markdown.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count >= 2 else { return nil }
        let delimiters = Self.cells(lines[1])
        guard !delimiters.isEmpty, delimiters.allSatisfy({ $0.contains("-") && $0.allSatisfy { "-: ".contains($0) } })
        else { return nil }
        let width = delimiters.count
        sources = ([lines[0]] + lines.dropFirst(2)).map { line in
            Array((Self.cells(line) + Array(repeating: "", count: width)).prefix(width))
        }
        let raw = sources.map { $0.map(Self.plain) }
        rows = raw
        alignments = delimiters.enumerated().map { column, delimiter in
            let left = delimiter.hasPrefix(":"), right = delimiter.hasSuffix(":")
            if left && right { return .center }
            if right { return .trailing }
            if left { return .leading }
            // Unmarked: numbers line up on the right, as in a spreadsheet.
            let body = raw.dropFirst().map { $0[column] }.filter { !$0.isEmpty }
            return !body.isEmpty && body.allSatisfy(Self.isNumber) ? .trailing : .leading
        }
    }

    /// Every table in `markdown`, in order, outside fenced code: the Mac's selectable replies draw
    /// tables themselves and find the one under a right-click by its place in this list.
    static func all(in markdown: String) -> [CopiedTable] {
        let lines = markdown.components(separatedBy: "\n")
        var tables: [CopiedTable] = []
        var fence: String?
        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil }
                i += 1
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fence = String(trimmed.prefix(3)); i += 1; continue }
            if trimmed.contains("|"), i + 1 < lines.count, lines[i + 1].contains("-"), lines[i + 1].contains("|") {
                var end = i + 2
                while end < lines.count, lines[end].contains("|"),
                      !lines[end].trimmingCharacters(in: .whitespaces).isEmpty { end += 1 }
                if let table = CopiedTable(markdown: lines[i..<end].joined(separator: "\n")) {
                    tables.append(table)
                    i = end
                    continue
                }
            }
            i += 1
        }
        return tables
    }

    // MARK: Output

    /// A Markdown table padded so its columns line up in a monospaced font, as it reads in a code
    /// block or a terminal, and still a valid table where Markdown renders.
    var text: String {
        let widths = alignments.indices.map { column in
            max(3, rows.map { Self.escaped($0[column]).count }.max() ?? 0)
        }
        func line(_ cells: [String]) -> String {
            "| " + cells.enumerated().map { column, cell in pad(Self.escaped(cell), to: widths[column], alignments[column]) }
                .joined(separator: " | ") + " |"
        }
        let rule = "| " + alignments.enumerated().map { column, alignment in
            let dashes = widths[column]
            return switch alignment {
            case .leading: String(repeating: "-", count: dashes)
            case .center: ":" + String(repeating: "-", count: dashes - 2) + ":"
            case .trailing: String(repeating: "-", count: dashes - 1) + ":"
            }
        }.joined(separator: " | ") + " |"
        return ([line(rows[0]), rule] + rows.dropFirst().map(line)).joined(separator: "\n")
    }

    /// Tab-separated rows: a spreadsheet pastes them into cells.
    var tabSeparated: String {
        rows.map { $0.map { $0.replacingOccurrences(of: "\t", with: " ") }.joined(separator: "\t") }
            .joined(separator: "\n")
    }

    /// A pipe in a cell, escaped so the copied text stays a table where Markdown renders.
    private static func escaped(_ cell: String) -> String { cell.replacingOccurrences(of: "|", with: "\\|") }

    /// Finds a heading or single-line title immediately above this table in `markdown`:
    /// a Markdown heading (`#`..`######`), a single line ending in `:`, or a single line wrapped
    /// entirely in bold (`**…**` or `__…__`). Multi-line paragraphs, lists, quotes, and fences are skipped.
    static func title(before table: CopiedTable, in markdown: String) -> String? {
        guard let expectedHeader = table.rows.first, !expectedHeader.isEmpty else { return nil }
        let lines = markdown.components(separatedBy: .newlines)
        var inFence = false
        for i in lines.indices {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                continue
            }
            guard !inFence, i + 1 < lines.count else { continue }
            let nextTrimmed = lines[i + 1].trimmingCharacters(in: .whitespaces)
            guard nextTrimmed.contains("-"), isDelimiterRow(nextTrimmed) else { continue }
            let header = Self.cells(trimmed).map(Self.plain)
            guard header == expectedHeader, matchesBody(startingAt: i + 2, expected: table.rows.dropFirst(), in: lines) else { continue }
            return precedingTitle(before: i, in: lines)
        }
        return nil
    }

    /// Extracts every Markdown table outside fenced code blocks, in document order.
    static func tables(in markdown: String) -> [CopiedTable] {
        let lines = markdown.components(separatedBy: .newlines)
        var result: [CopiedTable] = []
        var inFence = false
        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                i += 1
                continue
            }
            guard !inFence, i + 1 < lines.count else { i += 1; continue }
            let nextTrimmed = lines[i + 1].trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, nextTrimmed.contains("-"), isDelimiterRow(nextTrimmed) else { i += 1; continue }
            var end = i + 2
            while end < lines.count {
                let row = lines[end].trimmingCharacters(in: .whitespaces)
                if row.isEmpty || !row.contains("|") || row.hasPrefix("```") || row.hasPrefix("~~~")
                    || row.hasPrefix("#") || row.hasPrefix(">") || isThematicBreak(row) { break }
                end += 1
            }
            let block = lines[i..<end].joined(separator: "\n")
            if let table = CopiedTable(markdown: block) {
                result.append(table)
            }
            i = end
        }
        return result
    }

    private static func matchesBody(startingAt start: Int, expected: ArraySlice<[String]>, in lines: [String]) -> Bool {
        let width = expected.first?.count ?? 0
        for (offset, expectedRow) in expected.enumerated() {
            let idx = start + offset
            guard idx < lines.count else { return false }
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return false }
            let parsed = Array((Self.cells(trimmed).map(Self.plain) + Array(repeating: "", count: width)).prefix(width))
            guard parsed == expectedRow else { return false }
        }
        return true
    }

    private static func isDelimiterRow(_ line: String) -> Bool {
        let delimiters = cells(line)
        return !delimiters.isEmpty && delimiters.allSatisfy { $0.contains("-") && $0.allSatisfy { "-: ".contains($0) } }
    }

    private static func precedingTitle(before tableLine: Int, in lines: [String]) -> String? {
        var end = tableLine - 1
        while end >= 0, lines[end].trimmingCharacters(in: .whitespaces).isEmpty { end -= 1 }
        guard end >= 0 else { return nil }
        var start = end
        while start > 0 {
            let prev = lines[start - 1].trimmingCharacters(in: .whitespaces)
            if prev.isEmpty || prev.hasPrefix("```") || prev.hasPrefix("~~~") || isThematicBreak(prev) { break }
            start -= 1
        }
        // Only a single-line block right above the table counts as its title.
        guard start == end else { return nil }
        let candidate = lines[end].trimmingCharacters(in: .whitespaces)
        guard !candidate.isEmpty, !isThematicBreak(candidate) else { return nil }
        if candidate.hasPrefix(">") || candidate.hasPrefix("|") || candidate.hasPrefix("```") || candidate.hasPrefix("~~~") { return nil }
        if candidate.range(of: #"^(?:[-*+]|\d+\.)\s+"#, options: .regularExpression) != nil { return nil }

        // 1. Markdown heading (# .. ######)
        if let m = candidate.firstMatch(of: #/^#{1,6}\s+(.+?)\s*#*$/#) {
            let heading = String(m.output.1).trimmingCharacters(in: .whitespaces)
            return heading.isEmpty ? nil : heading
        }
        // 2. Single-line lead-in ending with a colon
        if candidate.hasSuffix(":") {
            return candidate
        }
        // 3. Single line wrapped entirely in bold (**…** or __…__)
        if (candidate.hasPrefix("**") && candidate.hasSuffix("**") && candidate.count > 4)
            || (candidate.hasPrefix("__") && candidate.hasSuffix("__") && candidate.count > 4) {
            let inner = String(candidate.dropFirst(2).dropLast(2))
            if !inner.contains("**") && !inner.contains("__") {
                return inner.trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func isThematicBreak(_ line: String) -> Bool {
        let stripped = line.replacingOccurrences(of: " ", with: "")
        return stripped.count >= 3 && (stripped.allSatisfy { $0 == "-" } || stripped.allSatisfy { $0 == "*" } || stripped.allSatisfy { $0 == "_" })
    }

    // MARK: Parsing

    /// A row's cells, split on pipes that aren't escaped or inside code.
    private static func cells(_ line: String) -> [String] {
        var cells: [String] = []
        var cell = ""
        var inCode = false
        var escaped = false
        for c in line {
            if escaped { cell.append(c); escaped = false; continue }
            switch c {
            case "\\": cell.append(c); escaped = true
            case "`": cell.append(c); inCode.toggle()
            case "|" where !inCode: cells.append(cell); cell = ""
            default: cell.append(c)
            }
        }
        cells.append(cell)
        if line.hasPrefix("|") { cells.removeFirst() }
        if line.hasSuffix("|"), !line.hasSuffix("\\|"), !cells.isEmpty { cells.removeLast() }
        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// A cell's text without its Markdown: `**12.3**` copies as 12.3.
    private static func plain(_ cell: String) -> String {
        let unescaped = cell.replacingOccurrences(of: "\\|", with: "|")
        guard unescaped.contains(where: { "*_`[<~\\".contains($0) }) else { return unescaped }
        return MarkdownContent(unescaped).renderPlainText()
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// A measurement: 12.3, -4%, 1,024, 3.2x, 140 ms, ~2 s, $5.
    static func isNumber(_ cell: String) -> Bool {
        cell.range(of: #"^[~≈<>±+\-−]?\s*\$?\d[\d.,]*\s*(%|x|×|[a-zA-Zµ/]{1,6})?$"#, options: .regularExpression) != nil
            || ["-", "—", "–", "n/a", "N/A"].contains(cell)
    }

    private func pad(_ s: String, to width: Int, _ alignment: Alignment) -> String {
        let room = max(width - s.count, 0)
        return switch alignment {
        case .leading: s + String(repeating: " ", count: room)
        case .trailing: String(repeating: " ", count: room) + s
        case .center:
            String(repeating: " ", count: room / 2) + s + String(repeating: " ", count: room - room / 2)
        }
    }
}
