import Foundation

/// Reads Claude Code's terminal: choice menus, sign-in and the suggested reply.
enum ClaudeScreen {
    /// The input box (❯ and a no-break space) holding only dim text: a suggestion, not
    /// typed text. Menus use ❯ with a plain space, so they never match.
    static func suggestion(in styled: [String]) -> String? {
        guard let line = styled.last(where: { ScreenText.plain($0).contains("❯\u{00A0}") }),
              let mark = line.range(of: "❯\u{00A0}") else { return nil }
        let rest = String(line[mark.upperBound...])
        let text = ScreenText.plain(rest).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, rest.contains("\u{1B}[2m") else { return nil }
        let undimmed = dim.replacing(in: rest)
        guard ScreenText.plain(undimmed).trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return text
    }

    /// Patterns for what's read on every poll, compiled once.
    private static let dim = NSRegularExpression.fixed(#"\x1B\[2m[^\x1B]*"#)
    private static let backgroundTasks = NSRegularExpression.fixed(#"(\d+) background tasks?"#)
    private static let tokens = NSRegularExpression.fixed(#"\s*·\s*[↓↑]\s*[\d.]+k? tokens"#)
    private static let wideGap = NSRegularExpression.fixed(#"\s{3,}"#)

    /// The /login flow, or an expired login reported on an ⎿ error line. Words in
    /// messages don't count, since a conversation can be about logins.
    static func signIn(in lines: [String]) -> AgentSignIn? {
        if let flow = ScreenText.signIn(in: lines, marker: "Browser didn't open? Use the url below to sign in",
                                        pastePrompt: "Paste code here if prompted", message: "Sign in to Claude") {
            return flow
        }
        guard let line = lines.suffix(15).last(where: { l in
            let t = l.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("⎿") else { return false }
            return ["please run /login", "oauth token has expired", "invalid api key"].contains(where: t.lowercased().contains)
        }) else { return nil }
        let message = line.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "⎿ ")))
        return AgentSignIn(message: message, command: "/login")
    }

    /// A trailing terminal-only warning or API/limit error on an ⎿ or ⚠ line above the input box.
    static func notice(in above: [String]) -> String? {
        if let warning = ScreenText.trailingNotice(in: above, prefixes: ["⚠️ ", "⚠ "]) { return warning }
        guard let line = ScreenText.trailingNotice(in: above, prefixes: ["⎿"]) else { return nil }
        let lower = line.lowercased()
        let errors = ["api error", "you've hit your limit", "you're out of", "credit balance",
                      "rate limit", "usage limit", "quota", "overloaded", "error:"]
        return errors.contains(where: lower.hasPrefix) ? line : nil
    }

    /// A permission prompt or multiple-choice question. Not a menu when the input box
    /// shows below the choices (it hides while a menu is up), or without a cursor or "?".
    static func prompt(in screen: [String]) -> AgentPrompt? {
        numberedPrompt(in: screen) ?? cursorMenu(in: screen) ?? sessionPicker(in: screen)
    }

    /// /resume's list: under "Resume session" and its search box, sessions grouped by folder,
    /// each a title with "2 days ago · main · 206.5MB" under it, the `❯` cursor on one.
    static func sessionPicker(in screen: [String]) -> AgentPrompt? {
        let trimmed = screen.map { $0.trimmingCharacters(in: .whitespaces) }
        guard let title = trimmed.lastIndex(where: { $0.hasPrefix("Resume session") }),
              let hint = trimmed.lastIndex(where: { $0.contains("Enter to resume") || $0.contains("Esc to close") }),
              title < hint else { return nil }
        let box = trimmed[title...].firstIndex { $0.hasPrefix("╰") } ?? title
        var blocks: [[String]] = []
        var block: [String] = []
        for line in trimmed[(box + 1)..<hint] {
            if line.isEmpty {
                if !block.isEmpty { blocks.append(block); block = [] }
            } else {
                block.append(line)
            }
        }
        if !block.isEmpty { blocks.append(block) }
        // The hint wraps onto lines of its own; it starts at the last block's "Ctrl+A".
        if let last = blocks.last, last.first?.hasPrefix("Ctrl+") == true { blocks.removeLast() }

        var options: [AgentPrompt.Option] = []
        var selected: Int?
        for block in blocks {
            guard block.count >= 2, let meta = block.last, meta.range(of: #"\bago\b"#, options: .regularExpression) != nil else { continue }
            var name = block.dropLast().joined(separator: " ")
            if name.hasPrefix("❯") { selected = options.count }
            // The cursor, the arrows that say the list goes on, and a fork count after the title.
            name = name.replacingOccurrences(of: #"^[❯↓↑]\s*"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\s+⧉\s*\d+$"#, with: "", options: .regularExpression)
            // The age and branch; the size and folder after them are cut short in a narrow pane.
            let detail = meta.components(separatedBy: " · ").prefix(2).filter { !$0.contains("…") }.joined(separator: " · ")
            options.append(.init(key: "", label: name, detail: detail))
        }
        guard !options.isEmpty else { return nil }
        return AgentPrompt(question: "Resume session", options: options, selected: selected)
    }

    /// A menu without numbers, walked with the arrows, such as the folder trust check:
    /// the lines just above "Enter to confirm" with the `❯` cursor on one, and the
    /// question above them back to the rule.
    static func cursorMenu(in screen: [String]) -> AgentPrompt? {
        guard let enter = screen.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("Enter to confirm") }) else { return nil }
        var end = enter - 1
        while end >= 0, screen[end].trimmingCharacters(in: .whitespaces).isEmpty { end -= 1 }
        var start = end
        while start > 0, !screen[start - 1].trimmingCharacters(in: .whitespaces).isEmpty { start -= 1 }
        guard end >= 0, start <= end else { return nil }
        let block = Array(screen[start...end])
        guard let cursor = block.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("❯") }) else { return nil }
        let labels = block.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^❯\s*"#, with: "", options: .regularExpression) }
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty && $0.count < 80 }) else { return nil }

        var question: [String] = []
        var k = start - 1
        while k >= 0 {
            let t = screen[k].trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, t.unicodeScalars.allSatisfy({ "─━═".unicodeScalars.contains($0) }) { break }
            if !t.isEmpty { question.insert(t, at: 0) }
            k -= 1
        }
        let text = question.joined(separator: " ")
        guard !text.isEmpty else { return nil }
        var prompt = AgentPrompt(question: text, options: labels.map { .init(key: "", label: $0) }, selected: cursor)
        if question.first?.hasPrefix("Accessing workspace") == true { trustCheck(&prompt, lines: question) }
        return prompt
    }

    /// The folder trust check Claude Code asks before it starts in a folder, and again on a new
    /// login: the folder and any warning about its hooks as context, and its one question, in
    /// place of the whole screen run together.
    static func trustCheck(_ prompt: inout AgentPrompt, lines: [String]) {
        let text = lines.joined(separator: " ")
        prompt.context = ["Accessing workspace"] + lines.dropFirst().prefix(1) + lines.filter { $0.hasPrefix("⚠") }
        if let check = text.range(of: "Quick safety check:"),
           let mark = text[check.upperBound...].firstIndex(of: "?") {
            prompt.question = text[check.upperBound...mark].trimmingCharacters(in: .whitespaces)
        } else {
            prompt.question = "Do you trust this folder?"
        }
    }

    private static func numberedPrompt(in screen: [String]) -> AgentPrompt? {
        let lines = withoutPreview(screen)
        let bars = CharacterSet(charactersIn: "│|┃╭╮╰╯─━")
        func strip(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces.union(bars)) }
        func isRule(_ s: String) -> Bool {
            let t = s.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && t.unicodeScalars.allSatisfy { "─━═╌┄-".unicodeScalars.contains($0) }
        }
        func indent(_ s: String) -> Int { s.prefix { $0 == " " }.count }
        let option = #/^\s*[│|]?\s*([❯>]\s*)?(\d{1,2})\.\s+(.+?)\s*[│|]?\s*$/#
        // The input box's top rule, which carries the session's name when it has one: "──── dal ─".
        func isBoxTop(_ s: String) -> Bool {
            isRule(s) || s.trimmingCharacters(in: .whitespaces).wholeMatch(of: #/[─━]{3,} +\S.* +[─━]+/#) != nil
        }

        var options: [AgentPrompt.Option] = []
        var firstOption: Int?
        var marked = false
        var selected: Int?
        var labelIndent = 0
        let start = lastMenuStart(in: lines) ?? 0
        // Find the last numbered option before any hint or chat input box, so wrapped option
        // descriptions with shallower indentation don't stop the loop before "Type something.".
        var lastOption = start
        for (i, line) in lines.enumerated() where i >= start {
            if line.contains("❯\u{00A0}") { break }
            let t = strip(line)
            if t.hasPrefix("Enter to") || t.contains("Esc to") || t.contains("to navigate") { break }
            if line.firstMatch(of: option) != nil { lastOption = i }
        }
        for (i, line) in lines.enumerated() where i >= start {
            if let m = line.firstMatch(of: option) {
                if firstOption == nil { firstOption = i }
                if m.output.1 != nil { marked = true; selected = options.count }
                options.append(.init(key: String(m.output.2), label: String(m.output.3)))
                labelIndent = line.distance(from: line.startIndex, to: m.output.3.startIndex)
                continue
            }
            guard firstOption != nil else { continue }
            let t = strip(line)
            if t.isEmpty || isRule(line) { continue }
            if t.hasPrefix("Enter to") || t.contains("Esc to") || t.contains("to navigate") { break }
            if t.hasPrefix("Notes:") { continue }
            if !options.isEmpty, indent(line) >= labelIndent - 1 || i < lastOption {
                let last = options.count - 1
                options[last].detail = [options[last].detail, t].compactMap { $0 }.joined(separator: " ")
                continue
            }
            break
        }
        guard options.count >= 2, let first = firstOption else { return nil }
        options = options.map(columns)
        // Strip any checkbox prefix so multi-select "[ ] Type something." matches too.
        func strippedChoice(_ label: String) -> String {
            label.replacingOccurrences(of: #"^\[.\]\s*"#, with: "", options: .regularExpression)
        }
        func isFreeTextPlaceholder(_ text: String) -> Bool {
            text == "Type something." || text == "Type something" || text == "Other" || text == "Other..." || text == "Other…"
        }
        var foundFreeText = false
        for i in options.indices where isFreeTextPlaceholder(strippedChoice(options[i].label)) {
            options[i].isFreeText = true
            options[i].typed = nil
            foundFreeText = true
        }
        if !foundFreeText {
            let nonFreeText: Set<String> = ["Next", "Submit", "Submit answers", "Continue"]
            for i in options.indices where i >= 1 && i + 1 < options.count && options[i + 1].label == "Chat about this" {
                let text = strippedChoice(options[i].label)
                guard !nonFreeText.contains(text) else { continue }
                options[i].isFreeText = true
                options[i].typed = text
            }
        }
        if lines.indices.contains(where: { i in
            i >= first && (
                lines[i].contains("❯\u{00A0}")
                || (i > first && i > 0 && isBoxTop(lines[i - 1])
                    && lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("❯")
                    && lines[i].firstMatch(of: option) == nil))
        }) { return nil }

        var question: [String] = []
        var tabs: String?
        var k = first - 1
        while k >= 0 {
            let raw = lines[k]
            let t = strip(raw)
            if t.isEmpty { if question.isEmpty { k -= 1; continue } else { break } }
            if isRule(raw) || t.contains("☐") || t.contains("✔") || t.contains("☒") || t.contains("☑") || t.hasPrefix("←") {
                if t.hasPrefix("←") || t.contains("☐") || t.contains("✔") || t.contains("☒") || t.contains("☑") { tabs = t }
                break
            }
            question.insert(t, at: 0)
            k -= 1
        }
        // The tab bar sits above a blank line over the question (or over the Review heading),
        // below the prompt's top rule.
        if tabs == nil {
            var tIndex = k
            var scanned = 0
            while tIndex >= 0, scanned < 8 {
                let raw = lines[tIndex]
                if isRule(raw) { break }
                let candidate = strip(raw)
                if candidate.hasPrefix("←") || candidate.contains("☐") || candidate.contains("✔") || candidate.contains("☒") || candidate.contains("☑") {
                    tabs = candidate
                    break
                }
                tIndex -= 1
                scanned += 1
            }
        }
        let answers = reviewed(question)
        let text = answers.isEmpty ? question.joined(separator: " ") : "Review your answers"
        guard !text.isEmpty else { return nil }
        guard marked || text.hasSuffix("?") else { return nil }
        var prompt = AgentPrompt(question: text, options: options, selected: selected)
        prompt.answers = answers
        prompt.isMultiSelect = options.contains { $0.label.hasPrefix("[ ]") || $0.label.hasPrefix("[✔]") }
        prompt.needsEnter = lines != screen
        prompt.canGoBack = tabs.map(isPastFirst) ?? false
        prompt.inForm = tabs != nil
        if tabs == nil {
            prompt.context = context(in: lines, above: k + 1)
            prompt.folder = options.contains(where: { $0.label.range(of: #"allow (reading from|writing to|editing|access to|all edits in)|working director"#, options: .regularExpression) != nil })
                || prompt.context.contains(where: { $0.contains("requested permissions") })
                ? folder(in: prompt.context + options.map(\.label)) : nil
        }
        return prompt
    }

    /// A menu laid out in columns, such as /model's "Opus ✔      Opus 5.5": the name, its ✔
    /// when it's the one in use, and the second column as its detail.
    static func columns(_ option: AgentPrompt.Option) -> AgentPrompt.Option {
        var o = option
        let parts = o.label.split(separator: #/\s{2,}/#, maxSplits: 1).map(String.init)
        if parts.count == 2, !parts[1].isEmpty, parts[1].count <= 40 {
            o.label = parts[0]
            // A long description wraps onto lines of its own, already added to the detail.
            o.detail = [parts[1], o.detail].compactMap { $0 }.joined(separator: " ")
        }
        if let check = o.label.firstMatch(of: #/\s*[✔✓]$/#) {
            o.label.removeSubrange(check.range)
            o.isCurrent = true
        }
        return o
    }

    /// The questions and answers on Claude's review before submitting several answers:
    /// `● question` wrapping onto indented lines, then `→ answer`. Empty for any other prompt.
    private static func reviewed(_ lines: [String]) -> [AgentPrompt.Answer] {
        guard lines.contains(where: { $0.hasPrefix("● ") }), lines.contains(where: { $0.hasPrefix("→ ") }) else { return [] }
        var out: [AgentPrompt.Answer] = []
        var inAnswer = false
        for line in lines {
            if line.hasPrefix("● ") {
                out.append(.init(question: String(line.dropFirst(2)), answer: ""))
                inAnswer = false
            } else if line.hasPrefix("→ "), !out.isEmpty {
                out[out.count - 1].answer = String(line.dropFirst(2))
                inAnswer = true
            } else if !out.isEmpty {
                if inAnswer { out[out.count - 1].answer += " " + line } else { out[out.count - 1].question += " " + line }
            }
        }
        return out
    }

    /// A permission dialog's body, between the rule that opens it and its question:
    /// box edges and dashed rules dropped, at most 16 lines.
    private static func context(in lines: [String], above top: Int) -> [String] {
        let end = min(max(top, 0), lines.count)
        // A plain rule opens the dialog, or a box's top edge (╭───╮). In a pane too short for
        // the whole dialog, Claude draws it from the top of the screen without that rule.
        let rule = lines[..<end].lastIndex(where: { line in
            var t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("╭"), t.hasSuffix("╮") { t = String(t.dropFirst().dropLast()) }
            return t.count > 20 && t.allSatisfy { $0 == "─" || $0 == "━" }
        }) ?? -1
        guard end - rule <= 60 else { return [] }
        if rule < 0, lines.first?.trimmingCharacters(in: .whitespaces).isEmpty ?? true { return [] }
        // Claude's tip, wrapped in a narrow pane: its lines go on in lower case or a quote.
        var inTip = false
        let body = lines[(rule + 1)..<end].compactMap { line -> String? in
            var t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("│") { t = String(t.dropFirst()).trimmingCharacters(in: .whitespaces) }
            if t.hasSuffix("│") { t = String(t.dropLast()).trimmingCharacters(in: .whitespaces) }
            if t.hasPrefix("Tip:") { inTip = true; return nil }
            if inTip, let c = t.first, c.isLowercase || c == "\"" { return nil }
            inTip = false
            if t.isEmpty || t.allSatisfy({ "─━═╌┄-".contains($0) }) { return nil }
            return t
        }
        guard !body.contains(where: { $0.contains("☐") || $0.contains("✔") }) else { return [] }
        return Array(body.prefix(16))
    }

    /// The folder a permission dialog is about, when Claude asks to go outside the session's:
    /// from "…permissions to read from /x/y…" or the tool call `Read(/x/y)`, and an option such
    /// as "Yes, allow reading from y/ during this session".
    static func folder(in lines: [String]) -> String? {
        var path: String?, named: String?
        for line in lines {
            if path == nil, let m = line.firstMatch(of: #/(?:permissions? to (?:read from|write to|edit|access|use) |^[A-Z][A-Za-z]*\()(?<p>[~/][^\s,)]+)/#) {
                path = String(m.output.p).trimmingCharacters(in: CharacterSet(charactersIn: ".:"))
            }
            if named == nil, let m = line.firstMatch(of: #/(?:allow (?:reading from|writing to|editing|access to|all edits in)|add) (?<p>[^\s,]+)/#) {
                named = String(m.output.p)
            }
        }
        // A folder named by the option, placed in the full path when the dialog names one.
        if let named, let path {
            let name = named.hasSuffix("/") ? String(named.dropLast()) : named
            if name.hasPrefix("/") || name.hasPrefix("~") { return name }
            if let r = path.range(of: "/" + name, options: .backwards) { return String(path[..<r.upperBound]) }
            return named
        }
        if let named { return named }
        guard let path else { return nil }
        // A file's folder: the dialog names the file Claude asks for.
        let last = (path as NSString).lastPathComponent
        return last.contains(".") ? (path as NSString).deletingLastPathComponent : path
    }

    /// The tab bar over questions asked together, "←  ☒ Auth  ☐ Scope  ✔ Submit  →",
    /// once one is answered; on the first, before any is, Left goes nowhere.
    private static func isPastFirst(_ tabs: String) -> Bool {
        tabs.contains { "☒☑✓■".contains($0) }
    }

    /// Claude draws a question with previews as choices on the left and the focused choice's preview in a box on the same rows.
    /// From the first choice down, cuts each line at the box's left edge so the preview
    /// isn't read as the choices' labels and descriptions.
    static func withoutPreview(_ lines: [String]) -> [String] {
        guard let first = lastMenuStart(in: lines) else { return lines }
        let corner = #/\S {2,}([┌╭│])/#
        var edge: Int?
        for line in lines[first...] {
            guard let m = line.firstMatch(of: corner) else { continue }
            let col = line.distance(from: line.startIndex, to: m.output.1.startIndex)
            if col > 8 { edge = min(edge ?? col, col) }
        }
        guard let edge else { return lines }
        return lines.enumerated().map { i, line in
            i >= first && line.count > edge ? String(line.prefix(edge)) : line
        }
    }

    /// The line of the last "1." on screen that a "2." follows. A message sent as a numbered
    /// list ("❯ 1. Fix this") stays in the scrollback above a menu and reads as one too.
    static func lastMenuStart(in lines: [String]) -> Int? {
        let choice = #/^\s*[│|]?\s*(?:[❯>]\s*)?(\d{1,2})\.\s+\S/#
        let numbered = lines.indices.compactMap { i in lines[i].firstMatch(of: choice).map { (i, $0.output.1) } }
        return zip(numbered, numbered.dropFirst()).reversed().first { $0.1 == "1" && $1.1 == "2" }?.0.0
    }

    /// Forks and subagents listed under the input box: "◯ fork  Reading tagrt.c   4m 25s · ↓ 362.7k tokens".
    static func activeAgents(in lines: [String]) -> [String] {
        lines.compactMap { line in
            guard line.hasPrefix("◯ ") || line.hasPrefix("◉ ") else { return nil }
            let parts = line.dropFirst(2).components(separatedBy: "  ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard parts.count >= 2 else { return nil }
            guard parts.count >= 3 else { return parts[1] }
            let elapsed = parts.last?.components(separatedBy: " · ").first ?? ""
            return elapsed.isEmpty ? parts[1] : "\(parts[1]) · \(elapsed)"
        }
    }

    /// The spinner line above the input box, "✶ Hatching… (42s · ↓ 3.6k tokens)", as the status
    /// "Hatching… 42s · ↓ 3.6k tokens", and whether its time counts up, which means Claude is
    /// working. "✻ Worked for 3m 2s" after a turn has no time to count.
    static func spinner(in lines: [String]) -> (status: String, counting: Bool)? {
        let glyphs: Set<Character> = ["✻", "✶", "✢", "✳", "✽", "·", "*"]
        guard let line = lines.last(where: { line in
            guard let first = line.first, glyphs.contains(first) else { return false }
            return line.contains("…") || line.contains(" for ") || line.contains("esc to interrupt")
        }) else { return nil }
        var text = line.dropFirst().trimmingCharacters(in: .whitespaces)
        var counting = false
        if let open = text.lastIndex(of: "("), text.hasSuffix(")") {
            let head = text[..<open].trimmingCharacters(in: .whitespaces)
            let parts = text[text.index(after: open)..<text.index(before: text.endIndex)]
                .components(separatedBy: " · ").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0 != "esc to interrupt" }
            counting = head.hasSuffix("…") && parts.first.map(elapsed.matches) == true
            text = ([head] + [parts.joined(separator: " · ")]).filter { !$0.isEmpty }.joined(separator: " ")
        }
        text = text.replacingOccurrences(of: " · esc to interrupt", with: "").trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : (text, counting)
    }

    /// How long the spinner has run: "42s", "1m 3s", "2h 5m".
    private static let elapsed = NSRegularExpression.fixed(#"^\d+[hms]( \d+[hms])*$"#)

    /// "3 background tasks" in the footer.
    static func backgroundCount(in lines: [String]) -> Int {
        for line in lines.reversed() {
            guard line.contains("background task"), let r = backgroundTasks.range(in: line) else { continue }
            return Int(line[r].prefix { $0.isNumber }) ?? 0
        }
        return 0
    }

    /// The lines under the input box, tidied: the mode line and the main thread's label
    /// dropped, token counts cut, wide gaps narrowed, and the background count last as
    /// Claude words it.
    static func footer(in lines: [String], backgroundCount: Int) -> [String] {
        guard let border = lines.lastIndex(where: { !$0.isEmpty && $0.allSatisfy { $0 == "─" || $0 == "━" } }) else { return [] }
        var result = lines[(border + 1)...].compactMap { line -> String? in
            if line.isEmpty || line.hasPrefix("⏵⏵") || line.hasPrefix("⏸") || line.contains("for shortcuts") || line == "⏺ main" { return nil }
            let tidy = wideGap.replacing(in: tokens.replacing(in: line), with: "  ")
            return tidy.isEmpty ? nil : tidy
        }
        if backgroundCount > 0 { result.append(backgroundCount == 1 ? "1 background task" : "\(backgroundCount) background tasks") }
        return result
    }

    /// The mode from the footer's mode line; standard when the box is there without one.
    static func mode(in lines: [String]) -> AgentMode? {
        guard let border = lines.lastIndex(where: { !$0.isEmpty && $0.allSatisfy { $0 == "─" || $0 == "━" } }) else { return nil }
        for line in lines[(border + 1)...] {
            let l = line.lowercased()
            if l.contains("auto mode on") { return .auto }
            if l.contains("accept edits on") { return .acceptEdits }
            if l.contains("plan mode on") { return .plan }
            if l.contains("bypass permissions") { return .bypass }
        }
        return .standard
    }
}
