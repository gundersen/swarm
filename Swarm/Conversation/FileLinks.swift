import Foundation

/// File paths in a message made into links that open in the session's file panel.
/// A `:12` line suffix stays in the text and is dropped from the link.
enum FileLinks {
    static let scheme = "swarm-file"

    private static let fileTypes: Set<String> = [
        "md", "markdown", "txt", "swift", "py", "js", "ts", "tsx", "jsx", "json", "jsonl", "yml", "yaml",
        "toml", "sh", "zsh", "html", "css", "rs", "go", "c", "h", "hpp", "m", "mm", "cc", "cpp", "cu", "cuh", "metal",
        "java", "kt", "rb", "sql", "xml", "plist", "csv", "log", "conf", "ini", "env", "xcconfig",
        "png", "jpg", "jpeg", "gif", "webp", "heic", "pdf", "stl", "scad", "obj", "3mf", "usdz",
    ]

    /// The markdown with its paths linked, leaving fenced code blocks as they are.
    static func linkify(_ markdown: String) -> String {
        guard markdown.contains("/") || markdown.contains("`") else { return markdown }
        var out: [String] = []
        var fenced = false
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fenced.toggle(); out.append(line); continue }
            out.append(fenced ? line : linkifyLine(line))
        }
        return out.joined(separator: "\n")
    }

    /// Something a message names that a right-click offers to copy on its own.
    enum Copyable: Equatable, Sendable {
        case path(String)
        case code(String)

        var text: String {
            switch self { case .path(let s), .code(let s): s }
        }
    }

    /// The file paths and inline code in a message, in order, each once, outside fenced code
    /// blocks, which have a menu of their own.
    static func copyables(in markdown: String, limit: Int = 8) -> [Copyable] {
        guard markdown.contains("/") || markdown.contains("`") else { return [] }
        var found: [Copyable] = []
        func add(_ c: Copyable) {
            if found.count < limit, !c.text.isEmpty, !found.contains(c) { found.append(c) }
        }
        var fenced = false
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fenced.toggle(); continue }
            guard !fenced else { continue }
            let ns = line as NSString
            var cursor = 0
            func bare(_ text: String) {
                let t = text as NSString
                for m in barePath.matches(in: text, range: NSRange(location: 0, length: t.length)) {
                    let p = t.substring(with: m.range(at: 1))
                    if looksLikeFile(p) { add(.path(normalizedPath(p))) }
                }
            }
            for m in codeSpan.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                bare(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))
                let inner = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
                add(looksLikeFile(inner) ? .path(normalizedPath(inner)) : .code(inner))
                cursor = m.range.location + m.range.length
            }
            bare(ns.substring(from: cursor))
        }
        return found
    }

    /// The path a link in a message points to: one this type made, or a `file://` URL an agent
    /// wrote, which names a file on the session's host. Nil for any other link.
    static func path(of url: URL) -> String? {
        if url.isFileURL {
            // file://other-machine/... names a file elsewhere; the session's host can't show it.
            guard url.host(percentEncoded: false).map({ $0.isEmpty || $0 == "localhost" }) ?? true else { return nil }
            // url.standardized drops . and .. by their names alone; the host's disk isn't this one.
            let path = url.standardized.path(percentEncoded: false)
            guard !path.isEmpty else { return nil }
            return path.replacingOccurrences(of: #"/{2,}"#, with: "/", options: .regularExpression)
        }
        guard url.scheme == scheme else { return nil }
        let raw = url.absoluteString.dropFirst(scheme.count + 1)
        return String(raw).removingPercentEncoding
    }

    private static func link(_ text: String, to path: String) -> String {
        let encoded = path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "/~._-"))) ?? path
        return "[\(text)](\(scheme):\(encoded))"
    }

    private static let trailingLine = NSRegularExpression.fixed(#"(:\d+){1,2}$"#)
    private static let fileChars = NSRegularExpression.fixed(#"^(?:[\w.~/@+\-]|%[0-9A-Fa-f]{2})+$"#)
    /// Rooted macOS/iCloud paths with spaces (e.g. `/Users/.../Mobile Documents/.../File.md`) inside code spans.
    private static let rootedSpacePath = NSRegularExpression.fixed(#"^~?/(?:[\w.~@+\- ]+/)*[\w.~@+\- ]+\.[A-Za-z0-9]{1,8}$"#)

    /// `path` without a trailing :line or :line:column.
    private static func stripLine(_ s: String) -> String {
        trailingLine.replacing(in: s, with: "")
    }

    /// Decodes percent-encoded file paths (such as `%20` from `file://` URLs) before linking or copying
    /// so `link(_:to:)` never double-encodes `%` into `%2520`.
    private static func normalizedPath(_ s: String) -> String {
        let stripped = stripLine(s)
        return stripped.contains("%") ? (stripped.removingPercentEncoding ?? stripped) : stripped
    }

    private static func displayLabel(_ s: String) -> String {
        s.contains("%") ? (s.removingPercentEncoding ?? s) : s
    }

    private static func looksLikeFile(_ s: String) -> Bool {
        let p = stripLine(s)
        guard !p.isEmpty, !p.contains("://") else { return false }
        if p.contains(" ") {
            guard (p.hasPrefix("/") || p.hasPrefix("~/")), !p.hasSuffix("/"),
                  rootedSpacePath.matches(p) else { return false }
            let ext = (p as NSString).pathExtension.lowercased()
            return fileTypes.contains(ext)
        }
        guard fileChars.matches(p) else { return false }
        if p.hasPrefix("/") || p.hasPrefix("~/") { return p.count > 1 && !p.hasSuffix("/") }
        let ext = (p as NSString).pathExtension.lowercased()
        return fileTypes.contains(ext) && (p.contains("/") || !p.hasPrefix("."))
    }

    private static let codeSpan = NSRegularExpression.fixed(#"(?<![\[`])`([^`\n]+)`(?![`\]])"#)
    /// An absolute or ~ path with a file type (allowing `~` and `%XX` escapes in components),
    /// not already part of a link or code.
    private static let barePath = NSRegularExpression.fixed(
        #"(?<![\w/(\[`<.:])(~?/(?:[\w.~@+\-]|%[0-9A-Fa-f]{2})+(?:/(?:[\w.~@+\-]|%[0-9A-Fa-f]{2})+)*\.[A-Za-z0-9]{1,8}(?::\d+){0,2})(?![\w/`\]])"#)
    /// A bare http(s) URL whose host has no dot (Tailscale MagicDNS, localhost, LAN hosts).
    /// GFM autolinks only hosts containing a dot, so these need explicit Markdown link syntax.
    /// The host must end the match: a dotted host with a hyphen in it isn't cut at the hyphen.
    private static let singleLabelURL = NSRegularExpression.fixed(
        #"(?<![A-Za-z0-9\[`<])(https?://[A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?(?::\d{1,5})?(?:/[^\s<>\[\]`"']*)?)(?![A-Za-z0-9.\-_`\]])"#)

    private static func isSingleLabelURL(_ s: String) -> Bool {
        let range = NSRange(location: 0, length: (s as NSString).length)
        guard let m = singleLabelURL.firstMatch(in: s, range: range), m.range == range else { return false }
        return URL(string: s)?.host.map { !$0.contains(".") } == true
    }

    /// Trims trailing sentence punctuation and closing Markdown delimiters (`**`, `*`, `~~`, matching `__`/`_`)
    /// from a bare URL while keeping balanced parentheses inside it.
    private static func splitTrailingPunctuation(_ url: String, preceding: String = "") -> (url: String, trailing: String) {
        var core = url
        var trailing = ""
        var leadingUnderscores = preceding.reversed().prefix(while: { $0 == "_" }).count
        while let last = core.last {
            if ".,;:!?*~".contains(last) {
                trailing.insert(core.removeLast(), at: trailing.startIndex)
            } else if last == "_", leadingUnderscores > 0 {
                leadingUnderscores -= 1
                trailing.insert(core.removeLast(), at: trailing.startIndex)
            } else if last == ")" {
                let opens = core.filter { $0 == "(" }.count
                let closes = core.filter { $0 == ")" }.count
                if closes > opens {
                    trailing.insert(core.removeLast(), at: trailing.startIndex)
                } else {
                    break
                }
            } else {
                break
            }
        }
        return (core, trailing)
    }

    private static func linkifyLine(_ line: String) -> String {
        var result = ""
        let ns = line as NSString
        var cursor = 0
        for m in codeSpan.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            let before = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            result += linkBare(before)
            let inner = ns.substring(with: m.range(at: 1))
            let whole = ns.substring(with: m.range)
            if looksLikeFile(inner) {
                result += link("`\(displayLabel(inner))`", to: normalizedPath(inner))
            } else if isSingleLabelURL(inner) {
                result += "[\(whole)](\(inner))"
            } else {
                result += whole
            }
            cursor = m.range.location + m.range.length
        }
        result += linkBare(ns.substring(from: cursor))
        return result
    }

    private static func linkBare(_ text: String) -> String {
        guard text.contains("/") else { return text }
        guard text.contains("://") else { return linkBarePaths(text) }
        let ns = text as NSString
        var out = ""
        var cursor = 0
        for m in singleLabelURL.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let start = m.range.location
            // Leave Markdown link destinations `[label](http://...)` alone.
            if start >= 2, ns.substring(with: NSRange(location: start - 2, length: 2)) == "](" { continue }
            let raw = ns.substring(with: m.range(at: 1))
            let before = ns.substring(with: NSRange(location: cursor, length: start - cursor))
            let (url, trailing) = splitTrailingPunctuation(raw, preceding: before)
            guard URL(string: url)?.host.map({ !$0.contains(".") }) == true else { continue }
            out += linkBarePaths(before)
            out += "[\(url)](\(url))\(trailing)"
            cursor = start + m.range.length
        }
        return out + linkBarePaths(ns.substring(from: cursor))
    }

    private static func linkBarePaths(_ text: String) -> String {
        guard text.contains("/") else { return text }
        let ns = text as NSString
        var out = ""
        var cursor = 0
        for m in barePath.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            let p = ns.substring(with: m.range(at: 1))
            out += looksLikeFile(p) ? link(displayLabel(p), to: normalizedPath(p)) : p
            cursor = m.range.location + m.range.length
        }
        return out + ns.substring(from: cursor)
    }
}
