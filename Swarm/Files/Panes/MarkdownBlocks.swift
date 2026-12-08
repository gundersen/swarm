import Foundation

/// A Markdown file cut into its top-level blocks, each with the line it starts on, so a
/// block can open the editor at that line.
struct MarkdownBlock: Identifiable {
    /// The block's first line in the file, from 1.
    let line: Int
    let text: String
    /// 1 to 6 for a heading.
    let heading: Int?
    var id: Int { line }
}

enum MarkdownBlocks {
    /// `firstLine` is the line `text` starts on in the file, after any front matter.
    static func split(_ text: String, firstLine: Int) -> [MarkdownBlock] {
        let lines = text.components(separatedBy: "\n")
        // Reference links ("[x]: url") go with every block, so links that use them still resolve.
        let references = lines.filter { $0.range(of: #"^\s{0,3}\[[^\]]+\]:\s*\S"#, options: .regularExpression) != nil }
        let suffix = references.isEmpty ? "" : "\n\n" + references.joined(separator: "\n")

        var blocks: [MarkdownBlock] = []
        var i = 0
        func isBlank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespaces).isEmpty }
        func isFence(_ s: String) -> Bool {
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("```") || t.hasPrefix("~~~")
        }
        func isList(_ s: String) -> Bool { s.range(of: #"^\s*([-*+]|\d+[.)])\s"#, options: .regularExpression) != nil }
        func heading(_ s: String) -> Int? {
            guard let m = s.range(of: #"^#{1,6}\s"#, options: .regularExpression) else { return nil }
            return s[m].filter { $0 == "#" }.count
        }

        while i < lines.count {
            if isBlank(lines[i]) || references.contains(lines[i]) { i += 1; continue }
            let start = i
            if let level = heading(lines[i]) {
                blocks.append(MarkdownBlock(line: firstLine + start, text: lines[i], heading: level))
                i += 1
                continue
            }
            let list = isList(lines[i])
            var fenced = false
            while i < lines.count {
                let line = lines[i]
                if isFence(line) { fenced.toggle() }
                if !fenced {
                    if i > start, heading(line) != nil { break }
                    if isBlank(line) {
                        // A list goes on past a blank line while the next line is another item or indented under one.
                        var next = i
                        while next < lines.count, isBlank(lines[next]) { next += 1 }
                        guard list, next < lines.count, isList(lines[next]) || lines[next].hasPrefix("  ") || lines[next].hasPrefix("\t") else { break }
                    }
                }
                i += 1
            }
            let body = lines[start..<i].filter { !references.contains($0) }.joined(separator: "\n")
            blocks.append(MarkdownBlock(line: firstLine + start, text: body + suffix, heading: nil))
        }
        return blocks
    }

    /// Consecutive blocks grouped into runs: text blocks join into one run, and a block with an
    /// image stands alone. Blocks must already have their HTML images turned into Markdown.
    struct Run: Identifiable {
        let blocks: [MarkdownBlock]
        let isImage: Bool
        var id: Int { blocks.first?.line ?? 0 }
        var text: String { blocks.map(\.text).joined(separator: "\n\n") }
    }

    static func textRuns(_ blocks: [MarkdownBlock]) -> [Run] {
        var runs: [Run] = []
        var text: [MarkdownBlock] = []
        for block in blocks {
            if block.text.contains("![") {
                if !text.isEmpty { runs.append(Run(blocks: text, isImage: false)); text = [] }
                runs.append(Run(blocks: [block], isImage: true))
            } else {
                text.append(block)
            }
        }
        if !text.isEmpty { runs.append(Run(blocks: text, isImage: false)) }
        return runs
    }

    /// The UTF-16 range of a line (from 1), for placing the cursor; the end when past it.
    static func range(ofLine line: Int, in text: NSString) -> NSRange {
        var current = 1
        var location = 0
        while current < line, location < text.length {
            let found = text.range(of: "\n", range: NSRange(location: location, length: text.length - location))
            guard found.location != NSNotFound else { return NSRange(location: text.length, length: 0) }
            location = found.location + 1
            current += 1
        }
        let rest = NSRange(location: location, length: text.length - location)
        let end = text.range(of: "\n", range: rest)
        return NSRange(location: location, length: (end.location == NSNotFound ? text.length : end.location) - location)
    }
}
