import Foundation

/// Keeps every paragraph MarkdownUI draws small enough for SwiftUI to lay out.
///
/// MarkdownUI draws a paragraph as one `Text`, adding each inline piece (a run of words, a code
/// span, a link, a line break) with `+`, and SwiftUI resolves that chain one level a piece. On an
/// iPhone's main thread a paragraph of about a thousand pieces runs out of stack: an agent's
/// runaway reply, 700 lines without a blank one, crashed the app each time it opened the session.
/// `bounded` starts a new paragraph before a run of lines grows past `budget`, and splits a single
/// line that is past `lineBudget` on its own at spaces.
enum MarkdownDepth {
    /// The most a run of lines may cost before a blank line starts a new paragraph.
    static let budget = 100
    /// The most one line may cost before it's split into paragraphs of its own.
    static let lineBudget = 150

    /// The characters where cmark can start a new inline piece.
    private static let specials: Set<UInt8> = Set("\\`*_&[]<!~".utf8)

    /// What a line can add to a paragraph's chain: one for its break, one for each character that
    /// can start a piece. A piece can take two links of the chain, so a paragraph of cost n is at
    /// most about 2n deep.
    static func cost(_ line: Substring) -> Int {
        line.utf8.reduce(1) { $0 + (specials.contains($1) ? 1 : 0) }
    }

    static func bounded(_ markdown: String, budget: Int = budget, lineBudget: Int = lineBudget) -> String {
        // Most text is far under: the whole of it costs less than one paragraph may.
        guard markdown.utf8.reduce(0, { $0 + ($1 == 10 || specials.contains($1) ? 1 : 0) }) >= budget else {
            return markdown
        }
        var out: [Substring] = []
        var run = 0
        var fence: Substring?
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let indent = line.prefix(while: { $0 == " " || $0 == "\t" })
            let trimmed = line.dropFirst(indent.count)
            // A fenced code block is one piece of text, whatever it holds.
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil }
                out.append(line)
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = trimmed.prefix(3)
                run = 0
                out.append(line)
                continue
            }
            // A table draws each cell apart, and a blank line would end it.
            if trimmed.isEmpty || trimmed.hasPrefix("|") {
                run = 0
                out.append(line)
                continue
            }
            let cost = cost(line)
            // Four spaces in, a line after a blank one is code, so the run goes on through it.
            let breakable = indent.count < 4
            // A heading or a list item is a paragraph of its own already.
            if breakable, trimmed.hasPrefix("#") || isItem(trimmed) {
                run = 0
            }
            if breakable, run > 0, run + cost > budget {
                out.append("")
                run = 0
            }
            if breakable, cost > lineBudget {
                for (i, part) in split(trimmed, budget: budget).enumerated() {
                    if i > 0 { out.append("") }
                    out.append(indent + part)
                }
                run = budget
                continue
            }
            run += cost
            out.append(line)
        }
        return out.joined(separator: "\n")
    }

    /// Whether the line starts a list item: a bullet or a number, then a space or nothing.
    private static func isItem(_ line: Substring) -> Bool {
        let digits = line.prefix(while: { $0.isASCII && $0.isNumber })
        let marker = digits.isEmpty ? line.prefix(1) : line.dropFirst(digits.count).prefix(1)
        guard let m = marker.first, digits.isEmpty ? "-*+".contains(m) : ".)".contains(m), digits.count <= 9 else { return false }
        let rest = line.dropFirst(digits.count + 1)
        return rest.first.map { $0 == " " || $0 == "\t" } ?? true
    }

    /// The line cut at spaces into parts that each cost at most `budget`, or a little more where
    /// one word does.
    private static func split(_ line: Substring, budget: Int) -> [Substring] {
        var parts: [Substring] = []
        var start = line.startIndex
        var cost = 1
        var i = line.startIndex
        while i < line.endIndex {
            let c = line[i]
            if c == " ", cost >= budget, i > start {
                parts.append(line[start..<i])
                start = line.index(after: i)
                cost = 1
            } else if let b = c.asciiValue, specials.contains(b) {
                cost += 1
            }
            i = line.index(after: i)
        }
        if start < line.endIndex { parts.append(line[start...]) }
        return parts
    }
}
