import Foundation

/// What a plugin reads off an agent's screen.
struct AgentScreen: Hashable, Codable, Sendable {
    var working = false
    /// The agent's latest message, shown under the session's name.
    var headline: String?
    /// What the agent is doing right now ("Running the tests").
    var status: String?
    var prompt: AgentPrompt?
    var signIn: AgentSignIn?
    /// A warning or error printed only to the agent's terminal, such as a quota or rate limit.
    var notice: String?
    /// Another of the agent's conversations waiting on you, off screen: "Execute Kernels In…:
    /// Approve: Editing update_doc…", from the list agy's Agent View keeps beside the open one.
    var waiting: String?
    /// Subagents running now, as the agent's footer lists them ("Reading the runtime · 4m 25s").
    var activeAgents: [String] = []
    /// How many tasks run in the background, by the agent's own count.
    var backgroundCount = 0
    /// The lines under the agent's input box, as it prints them: progress, subagents, background work.
    var footer: [String] = []
    /// Queued messages shown above the input box (`▸ ...`), so relaunches and other devices see them.
    var queued: [String] = []
    /// What the input box shows, typed text or its placeholder, for an agent whose queue the app
    /// takes back into the box: what's there is what must be erased. Nil when the plugin doesn't read it.
    var input: String?
    /// How freely the agent acts, from its footer; nil when it doesn't say.
    var mode: AgentMode?
    /// The model and effort the footer shows, for agents without a status line.
    var model: String?
    var effort: String?
}

/// How freely an agent acts, as Claude Code cycles through with Shift-Tab.
enum AgentMode: String, Hashable, Codable, Sendable, CaseIterable {
    case standard, acceptEdits, plan, auto, bypass

    var title: String {
        switch self {
        case .standard: "Ask Before Edits"
        case .acceptEdits: "Accept Edits"
        case .plan: "Plan"
        case .auto: "Auto"
        case .bypass: "Bypass Permissions"
        }
    }

    var symbol: String {
        switch self {
        case .standard: "hand.raised"
        case .acceptEdits: "pencil"
        case .plan: "list.bullet.clipboard"
        case .auto: "forward"
        case .bypass: "exclamationmark.shield"
        }
    }
}

/// A sign-in the agent asks for, read off its screen: a link, a one-time code, or a
/// field waiting for a code pasted back. `command` starts it when only mentioned.
struct AgentSignIn: Hashable, Codable, Sendable {
    var message: String
    var url: URL?
    /// A device code to type on the sign-in page.
    var code: String?
    /// Waiting for a code pasted back from the sign-in page.
    var asksForCode = false
    var command: String?
}

/// A question with numbered choices the agent waits on, answered by sending a choice's key.
struct AgentPrompt: Hashable, Codable, Sendable {
    struct Option: Hashable, Codable, Sendable {
        var key: String
        var label: String
        var detail: String?
        /// A text field among the choices, so its number only moves there.
        var isFreeText = false
        /// What's typed in the text field so far, when anything is, as the plugin reads it.
        var typed: String?
        /// Ticked as the one in use, such as the model in /model's menu.
        var isCurrent = false
    }
    var question: String
    var options: [Option]
    /// The choice under the menu's cursor, if shown.
    var selected: Int?
    /// One of several questions asked together, after the first: Left goes back to the one before.
    var canGoBack = false
    /// One of several questions asked together, or their review: Tab steps to the next.
    var inForm = false
    /// What a permission dialog asks about, above its question: "Bash command", what it's
    /// for, the command itself and any hook's reason.
    var context: [String] = []
    /// The folder outside the session's that a permission dialog asks Claude may use.
    var folder: String?
    /// Claude's review before several answers go out: each question and the answer given.
    var answers: [Answer] = []
    /// A number key only moves the cursor, as in Claude's questions with previews.
    var needsEnter = false
    /// Whether Escape cancels the prompt; false for inline banners where Escape would interrupt the agent.
    var canCancel = true
    /// Whether the agent's normal input box is still open underneath this prompt (e.g. a subagent approval banner).
    var allowsTyping = false

    struct Answer: Hashable, Codable, Sendable {
        var question: String
        var answer: String
    }

    /// The same choice in this prompt, found by key and label, or nil when the screen moved on.
    func matching(_ option: Option) -> Option? {
        options.first { $0.key == option.key && ($0.label == option.label || $0.isFreeText && option.isFreeText) }
    }

    /// The review before several answers go out, where the plugin's submit choice sends them.
    var isReview: Bool { !answers.isEmpty }

    /// Checkboxes, one ticked per number key without moving the cursor, the free-text row
    /// ticked by typing in it. Set by the plugin that reads them.
    var isMultiSelect = false

    /// Whether the cursor is in the free-text row, where number keys type instead of choose.
    var cursorInField: Bool { selected.map { options.indices.contains($0) && options[$0].isFreeText } ?? false }

    /// For a menu without numbers (an empty key): arrows from the cursor to `option`, then Enter.
    func arrowKeys(to option: Option) -> [String] {
        guard let target = options.firstIndex(of: option) else { return [] }
        let from = selected ?? 0
        let moves = Array(repeating: target > from ? "Down" : "Up", count: abs(target - from))
        return moves + ["Enter"]
    }
}

/// Reading prose out of a terminal screen, for any agent.
enum ScreenText {
    private static let chrome = CharacterSet(charactersIn: "─━│┃╭╮╰╯┌┐└┘├┤┬┴┼═║╔╗╚╝▔▁ \t")

    /// A line that's only borders, rules or a prompt. The footer markers stay here rather than in
    /// a plugin: agents share them (Codex shows "? for shortcuts" too), and `lastProse`, the
    /// reader for any agent without its own, needs them.
    static func isChrome(_ s: String) -> Bool {
        if s.isEmpty { return true }
        if s.unicodeScalars.allSatisfy({ chrome.contains($0) }) { return true }
        if s.hasPrefix("⏵⏵") || s.hasPrefix("? for shortcuts") || s.contains("to manage") { return true }
        if s.hasPrefix("❯") || s.hasPrefix(">") && s.count < 3 { return true }
        if s.hasPrefix("✓ ") || s.hasPrefix("↓ ") || s.hasPrefix("◯ ") { return true }
        return false
    }

    /// A line worth showing as news: a sentence of several words, not a heading, table
    /// row, border or rule.
    static func isProse(_ s: String) -> Bool {
        if isChrome(s) { return false }
        let bars = s.filter { $0 == "│" || $0 == "|" || $0 == "┃" }.count
        if bars >= 2 { return false }
        let letters = s.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        return letters >= 12 && s.split(separator: " ").count >= 4
    }

    /// The screen's latest real line: prose if there is any, else anything but chrome.
    static func lastProse(_ lines: [String]) -> String? {
        let cleaned = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        return cleaned.last(where: isProse) ?? cleaned.last(where: { !isChrome($0) })
    }

    /// A numbered menu of "› 1. Yes" lines, the current one marked with one of `cursors`,
    /// under its question. Text under a choice describes it; the menu's hint ends it.
    static func menu(in lines: [String], cursors: String) -> AgentPrompt? {
        let marks = Set(cursors)
        var options: [AgentPrompt.Option] = []
        var first: Int?
        var marked = false
        var selected: Int?
        for (i, raw) in lines.enumerated() {
            var line = raw.trimmingCharacters(in: .whitespaces)
            var mark = false
            if let c = line.first, marks.contains(c) {
                mark = true
                line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
            if let m = line.firstMatch(of: #/^(\d{1,2})\.\s+(.+)$/#) {
                if first == nil { first = i }
                if mark { marked = true; selected = options.count }
                let label = String(m.output.2)
                var opt = AgentPrompt.Option(key: String(m.output.1), label: label)
                opt.isFreeText = label == "Type something." || label == "Type something" || label == "Other" || label.hasPrefix("Write-in")
                options.append(opt)
            } else if first != nil, !line.isEmpty {
                let lower = line.lowercased()
                if ["press enter", "enter to", "esc to", "to navigate"].contains(where: lower.contains) { break }
                let last = options.count - 1
                options[last].detail = [options[last].detail, line].compactMap { $0 }.joined(separator: " ")
            }
        }
        guard options.count >= 2, marked, let first else { return nil }
        // Up to two paragraphs above the choices, as Codex puts a title over the text
        // ("Update available!", then the release notes link).
        var paragraphs: [String] = []
        var rest = lines[..<first].reversed().map { $0.trimmingCharacters(in: .whitespaces) }[...]
        while paragraphs.count < 2 {
            rest = rest.drop { $0.isEmpty }
            let block = rest.prefix { !$0.isEmpty && !isChrome($0) }
            guard !block.isEmpty, paragraphs.isEmpty || block.count <= 2 else { break }
            paragraphs.insert(block.reversed().joined(separator: " "), at: 0)
            rest = rest.dropFirst(block.count)
            if let next = rest.first, !next.isEmpty { break }
        }
        // A question further up (Codex's "Would you like to run the following command?") takes
        // the paragraphs under it, the reason and the command, as context.
        var context: [String] = []
        var above = lines[..<first].reversed().map { $0.trimmingCharacters(in: .whitespaces) }[...]
        var blocks: [String] = []
        while blocks.count < 8 {
            above = above.drop { $0.isEmpty }
            let block = above.prefix { !$0.isEmpty && !isChrome($0) && !$0.hasPrefix("• ") }
            guard !block.isEmpty else { break }
            blocks.insert(block.reversed().joined(separator: " "), at: 0)
            above = above.dropFirst(block.count)
        }
        if let top = blocks.indices.first(where: { blocks[$0].hasSuffix("?") }), top < blocks.count - 1 {
            let rest = Array(blocks[(top + 1)...])
            paragraphs = [blocks[top]]
            context = [rest.contains { $0.hasPrefix("$ ") } ? "Command" : "Details"] + rest
        }
        let question = paragraphs.joined(separator: "\n")
        guard !question.isEmpty else { return nil }
        var prompt = AgentPrompt(question: question, options: options, selected: selected)
        prompt.context = context
        return prompt
    }

    /// A sign-in flow in the screen's last lines, once `marker` starts or ends a line:
    /// a bare URL, a bare one-time code line, and whether `pastePrompt` shows.
    static func signIn(in lines: [String], marker: String, pastePrompt: String? = nil, message: String) -> AgentSignIn? {
        // Without case: Claude Code's "use the url below" became "use the URL below", and the
        // sign-in went unseen.
        let recent = lines.suffix(30).map { $0.trimmingCharacters(in: .whitespaces) }
        let lower = recent.map { $0.lowercased() }
        let mark = marker.lowercased()
        guard lower.contains(where: { $0.hasPrefix(mark) || $0.hasSuffix(mark) }) else { return nil }
        let asks = pastePrompt.map { p in lower.contains { $0.hasPrefix(p.lowercased()) } } ?? false
        let code = recent.first { $0.wholeMatch(of: #/[A-Z0-9]{4}-[A-Z0-9]{4,5}/#) != nil }
        return AgentSignIn(message: message, url: wrappedURL(in: lines.suffix(30).map { $0 }), code: code, asksForCode: asks)
    }

    /// A URL on a line of its own, put back together when it's longer than the screen is wide:
    /// Claude Code breaks its sign-in link over several lines. A line goes on into the next only
    /// when it fills the width, so a short URL keeps the line after it, such as a code, apart.
    static func wrappedURL(in lines: [String]) -> URL? {
        let rows = lines.map { $0.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) }
        let width = rows.map(\.count).max() ?? 0
        guard let start = rows.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("https://") }) else { return nil }
        var text = rows[start].trimmingCharacters(in: .whitespaces)
        guard !text.contains(" ") else { return nil }
        var last = rows[start]
        for row in rows[(start + 1)...] {
            guard last.count >= width, !row.isEmpty, !row.contains(" "), !row.hasPrefix("https://") else { break }
            text += row
            last = row
        }
        return URL(string: text)
    }

    /// The last non-empty block of `lines` when it starts with one of `prefixes`: prefix removed,
    /// wrapped lines joined, and anything from a `dropping` marker (such as "Error ID:") onward omitted.
    static func trailingNotice(in lines: [String], prefixes: [String], dropping: [String] = []) -> String? {
        func isRule(_ s: String) -> Bool {
            !s.isEmpty && s.unicodeScalars.allSatisfy { "─━═╌┄-".unicodeScalars.contains($0) }
        }
        let turnMarkers = ["● ", "○ ", "▸ ", "> ", "❯", "⏺ ", "└ ", "• "]
        let trimmed = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        guard var i = trimmed.lastIndex(where: { !$0.isEmpty && !isRule($0) }) else { return nil }
        var block: [String] = []
        while i >= 0 {
            let line = trimmed[i]
            if line.isEmpty || isRule(line) { break }
            if let prefix = prefixes.first(where: { line.hasPrefix($0) }) {
                let first = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if !first.isEmpty { block.insert(first, at: 0) }
                if !dropping.isEmpty,
                   let dropAt = block.firstIndex(where: { l in dropping.contains { l.lowercased().hasPrefix($0) } }) {
                    block.removeSubrange(dropAt...)
                }
                let text = block.joined(separator: " ").trimmingCharacters(in: .whitespaces)
                return text.isEmpty ? nil : text
            }
            if turnMarkers.contains(where: { line.hasPrefix($0) }) { return nil }
            block.insert(line, at: 0)
            i -= 1
        }
        return nil
    }

    /// The text without styling codes or link markers (OSC 8, which wraps a link's label).
    static func plain(_ s: String) -> String {
        guard s.contains("\u{1B}") else { return s }
        return link.replacing(in: style.replacing(in: s))
    }

    private static let style = NSRegularExpression.fixed(#"\x1B\[[0-9;:]*[A-Za-z]"#)
    private static let link = NSRegularExpression.fixed(#"\x1B\][^\x07\x1B]*(\x07|\x1B\\)"#)
}

/// Patterns compiled once, for text read on every poll: a pattern given as a string is
/// compiled again on each call.
extension NSRegularExpression {
    /// A pattern written in the code, so it always compiles.
    static func fixed(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    func replacing(in s: String, with template: String = "") -> String {
        stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    func matches(_ s: String) -> Bool {
        firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// The first match's range in `s`.
    func range(in s: String) -> Range<String.Index>? {
        firstMatch(in: s, range: NSRange(s.startIndex..., in: s)).flatMap { Range($0.range, in: s) }
    }

    /// The first match's first group.
    func firstGroup(in s: String) -> String? {
        guard let m = firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }
}
