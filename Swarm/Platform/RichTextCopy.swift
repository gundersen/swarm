import Foundation

/// Turns Markdown into clean semantic HTML for the system pasteboard (`public.html`) alongside a
/// plain-text fallback (`public.utf8-plain-text`), so pasting into Slack, Google Docs, Notion,
/// Mail, or Notes preserves formatting while terminals and code editors still receive plain text.
enum RichTextCopy {
    /// Full HTML document ready for `NSPasteboard` / `UIPasteboard` (`public.html`).
    static func htmlDocument(from markdown: String) -> String {
        let body = htmlBody(from: markdown)
        return "<!DOCTYPE html><html><head><meta charset=\"utf-8\"></head><body>\(body)</body></html>"
    }

    /// Semantic HTML fragment for `markdown`.
    static func htmlBody(from markdown: String) -> String {
        let lines = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)

        var out: [String] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // Fenced code block (``` or ~~~).
            if let fence = fenceDelimiter(trimmed) {
                i += 1
                var codeLines: [String] = []
                while i < lines.count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    if candidate.hasPrefix(fence), candidate.dropFirst(fence.count).allSatisfy({ $0 == fence.first || $0.isWhitespace }) {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                out.append("<pre><code>\(escapeHTML(codeLines.joined(separator: "\n")))</code></pre>")
                continue
            }

            // Horizontal rule (`---`, `***`, `___`).
            if isThematicBreak(trimmed) {
                out.append("<hr>")
                i += 1
                continue
            }

            // ATX heading (`#`..`######`). Wrapped in `<strong>` so apps like Slack (which flatten
            // heading tags) keep headings bold while Docs, Notes, and Notion keep heading hierarchy.
            if let (level, text) = heading(trimmed) {
                let clean = text.replacingOccurrences(of: #"\s+#+\s*$"#, with: "", options: .regularExpression)
                out.append("<h\(level)><strong>\(renderInline(clean))</strong></h\(level)>")
                i += 1
                continue
            }

            // Markdown table (`| ... |` followed by delimiter row).
            if i + 1 < lines.count, isTableStart(lines[i], delimiter: lines[i + 1]) {
                let start = i
                i += 2
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if t.isEmpty || !t.contains("|") { break }
                    i += 1
                }
                let block = lines[start..<i].joined(separator: "\n")
                if let table = CopiedTable(markdown: block) {
                    out.append(renderTable(table))
                    continue
                }
                // Fall back to paragraph if malformed.
                i = start
            }

            // Blockquote (`> ...`).
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    var stripped = String(t.dropFirst())
                    if stripped.hasPrefix(" ") { stripped.removeFirst() }
                    quoteLines.append(stripped)
                    i += 1
                }
                out.append("<blockquote>\(htmlBody(from: quoteLines.joined(separator: "\n")))</blockquote>")
                continue
            }

            // Bulleted or numbered list (with nested indentation support).
            if listItem(line) != nil {
                let (html, nextIndex) = parseList(lines, from: i)
                out.append(html)
                i = nextIndex
                continue
            }

            // Paragraph: collect contiguous non-block lines.
            var paraLines: [String] = [trimmed]
            i += 1
            while i < lines.count {
                let next = lines[i]
                let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                if nextTrimmed.isEmpty
                    || fenceDelimiter(nextTrimmed) != nil
                    || isThematicBreak(nextTrimmed)
                    || heading(nextTrimmed) != nil
                    || nextTrimmed.hasPrefix(">")
                    || listItem(next) != nil
                    || (i + 1 < lines.count && isTableStart(next, delimiter: lines[i + 1])) {
                    break
                }
                paraLines.append(nextTrimmed)
                i += 1
            }
            let rendered = paraLines.map { renderInline($0) }.joined(separator: "<br>")
            out.append("<p>\(rendered)</p>")
        }

        return out.joined(separator: "\n")
    }

    // MARK: Block helpers

    private static func fenceDelimiter(_ trimmed: String) -> String? {
        if trimmed.hasPrefix("```") { return "```" }
        if trimmed.hasPrefix("~~~") { return "~~~" }
        return nil
    }

    private static func isThematicBreak(_ trimmed: String) -> Bool {
        let compact = trimmed.filter { !$0.isWhitespace }
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func heading(_ trimmed: String) -> (Int, String)? {
        guard let m = trimmed.firstMatch(of: #/^(#{1,6})\s+(.+)$/#) else { return nil }
        return (m.output.1.count, String(m.output.2))
    }

    private static func isTableStart(_ header: String, delimiter: String) -> Bool {
        guard header.contains("|"), delimiter.contains("|") || delimiter.contains("-") else { return false }
        return CopiedTable(markdown: "\(header)\n\(delimiter)") != nil
    }

    private static func renderTable(_ table: CopiedTable) -> String {
        var rowsHTML: [String] = []
        if let header = table.sources.first {
            let cells = header.enumerated().map { col, src in
                let align = alignmentAttr(table.alignments[col])
                return "<th\(align)>\(renderInline(src))</th>"
            }.joined()
            rowsHTML.append("<thead><tr>\(cells)</tr></thead>")
        }
        if table.sources.count > 1 {
            let bodyRows = table.sources.dropFirst().map { row in
                let cells = row.enumerated().map { col, src in
                    let align = alignmentAttr(table.alignments[col])
                    return "<td\(align)>\(renderInline(src))</td>"
                }.joined()
                return "<tr>\(cells)</tr>"
            }.joined()
            rowsHTML.append("<tbody>\(bodyRows)</tbody>")
        }
        return "<table>\(rowsHTML.joined())</table>"
    }

    private static func alignmentAttr(_ alignment: CopiedTable.Alignment) -> String {
        switch alignment {
        case .leading: ""
        case .center: " style=\"text-align:center\""
        case .trailing: " style=\"text-align:right\""
        }
    }

    private struct ListEntry {
        let indent: Int
        let ordered: Bool
        var text: String
    }

    private static func listItem(_ line: String) -> ListEntry? {
        var indent = 0
        for ch in line {
            if ch == " " { indent += 1 }
            else if ch == "\t" { indent += 2 }
            else { break }
        }
        let rest = line.drop { $0 == " " || $0 == "\t" }
        if let m = rest.firstMatch(of: #/^[-*+]\s+\[([ xX])\]\s+(.+)$/#) {
            let mark = m.output.1.lowercased() == "x" ? "☑ " : "☐ "
            return ListEntry(indent: indent, ordered: false, text: mark + String(m.output.2))
        }
        if let m = rest.firstMatch(of: #/^[-*+]\s+(.+)$/#) {
            return ListEntry(indent: indent, ordered: false, text: String(m.output.1))
        }
        if let m = rest.firstMatch(of: #/^\d+[.)]\s+(.+)$/#) {
            return ListEntry(indent: indent, ordered: true, text: String(m.output.1))
        }
        return nil
    }

    private static func parseList(_ lines: [String], from start: Int) -> (String, Int) {
        var entries: [ListEntry] = []
        var i = start
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                // Keep going past a single blank line if the next non-blank line continues the list.
                var peek = i + 1
                while peek < lines.count, lines[peek].trimmingCharacters(in: .whitespaces).isEmpty { peek += 1 }
                if peek < lines.count, listItem(lines[peek]) != nil {
                    i = peek
                    continue
                }
                break
            }
            if let entry = listItem(line) {
                entries.append(entry)
                i += 1
            } else if !entries.isEmpty, line.hasPrefix("  ") || line.hasPrefix("\t"),
                      fenceDelimiter(trimmed) == nil, !trimmed.hasPrefix(">") {
                entries[entries.count - 1].text += " " + trimmed
                i += 1
            } else {
                break
            }
        }
        return (renderList(entries), i)
    }

    private static func renderList(_ entries: [ListEntry]) -> String {
        guard !entries.isEmpty else { return "" }
        var stack: [(indent: Int, tag: String)] = []
        var html = ""

        for entry in entries {
            let tag = entry.ordered ? "ol" : "ul"
            if stack.isEmpty {
                stack.append((entry.indent, tag))
                html += "<\(tag)><li>\(renderInline(entry.text))"
                continue
            }
            if entry.indent > stack.last!.indent {
                stack.append((entry.indent, tag))
                html += "<\(tag)><li>\(renderInline(entry.text))"
            } else {
                while stack.count > 1, entry.indent < stack.last!.indent {
                    html += "</li></\(stack.removeLast().tag)>"
                }
                if stack.last!.tag != tag {
                    html += "</li></\(stack.removeLast().tag)>"
                    stack.append((entry.indent, tag))
                    html += "<\(tag)><li>\(renderInline(entry.text))"
                } else {
                    html += "</li><li>\(renderInline(entry.text))"
                }
            }
        }
        while let frame = stack.popLast() {
            html += "</li></\(frame.tag)>"
        }
        return html
    }

    // MARK: Inline formatting

    static func renderInline(_ text: String) -> String {
        // Protect inline code spans first so markers inside backticks stay literal.
        var placeholders: [String] = []
        var working = ""
        var idx = text.startIndex
        while idx < text.endIndex {
            if text[idx] == "`" {
                var ticksEnd = idx
                while ticksEnd < text.endIndex, text[ticksEnd] == "`" {
                    ticksEnd = text.index(after: ticksEnd)
                }
                let delim = String(text[idx..<ticksEnd])
                if let close = text.range(of: delim, range: ticksEnd..<text.endIndex) {
                    var inner = String(text[ticksEnd..<close.lowerBound])
                    if inner.count >= 2, inner.hasPrefix(" "), inner.hasSuffix(" "), !inner.allSatisfy({ $0 == " " }) {
                        inner = String(inner.dropFirst().dropLast())
                    }
                    let token = "\u{E000}\(placeholders.count)\u{E001}"
                    placeholders.append("<code>\(escapeHTML(inner))</code>")
                    working += token
                    idx = close.upperBound
                    continue
                }
            }
            working.append(text[idx])
            idx = text.index(after: idx)
        }

        // Convert Markdown links `[label](url)` before escaping `<` / `>`, keeping only web/mailto
        // links clickable so broken local file URLs don't paste into Slack or Docs.
        let linkRegex = /\[([^\]]+)\]\(([^)\s]+)(?:\s+"[^"]*")?\)/
        var afterLinks = ""
        var cursor = working.startIndex
        for match in working.matches(of: linkRegex) {
            afterLinks += escapeHTML(String(working[cursor..<match.range.lowerBound]))
            let label = formatEmphasis(escapeHTML(String(match.output.1)))
            let rawURL = String(match.output.2)
            let token = "\u{E000}\(placeholders.count)\u{E001}"
            if let url = URL(string: rawURL), url.isSafeToOpenExternally {
                placeholders.append("<a href=\"\(escapeAttr(rawURL))\">\(label)</a>")
            } else {
                placeholders.append(label)
            }
            afterLinks += token
            cursor = match.range.upperBound
        }
        afterLinks += escapeHTML(String(working[cursor..<working.endIndex]))

        var styled = formatEmphasis(afterLinks)
        for (n, replacement) in placeholders.enumerated() {
            styled = styled.replacingOccurrences(of: "\u{E000}\(n)\u{E001}", with: replacement)
        }
        return styled
    }

    private static func formatEmphasis(_ escaped: String) -> String {
        var s = escaped
        // Bold + italic (`***text***`).
        s = s.replacingOccurrences(of: #"\*\*\*(?=\S)(.+?)(?<=\S)\*\*\*"#, with: "<strong><em>$1</em></strong>", options: .regularExpression)
        // Bold (`**text**` and `__text__`).
        s = s.replacingOccurrences(of: #"\*\*(?=\S)(.+?)(?<=\S)\*\*"#, with: "<strong>$1</strong>", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?<![A-Za-z0-9_])__(?=\S)(.+?)(?<=\S)__(?![A-Za-z0-9_])"#, with: "<strong>$1</strong>", options: .regularExpression)
        // Strikethrough (`~~text~~`).
        s = s.replacingOccurrences(of: #"~~(?=\S)(.+?)(?<=\S)~~"#, with: "<s>$1</s>", options: .regularExpression)
        // Italic (`*text*` and word-bounded `_text_`).
        s = s.replacingOccurrences(of: #"(?<!\*)\*(?=\S)([^*]+?)(?<=\S)\*(?!\*)"#, with: "<em>$1</em>", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?<![A-Za-z0-9_])_(?=\S)([^_]+?)(?<=\S)_(?![A-Za-z0-9_])"#, with: "<em>$1</em>", options: .regularExpression)
        return s
    }

    private static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func escapeAttr(_ s: String) -> String {
        escapeHTML(s).replacingOccurrences(of: "\"", with: "&quot;")
    }
}
