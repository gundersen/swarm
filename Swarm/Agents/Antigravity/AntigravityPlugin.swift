import Foundation

/// Google's Antigravity CLI (`agy`). It keeps no registry of runs, so they're found by process,
/// and each folder's current conversation comes from ~/.gemini/antigravity-cli/cache/last_conversations.json.
struct AntigravityPlugin: AgentPlugin {
    let kind = AgentKind("antigravity")
    let name = "Antigravity"
    let shortName = "Antigravity"
    let command = "agy"
    let readsInputBox = true
    func resumeCommand(conversation id: String) -> String? { "agy --conversation \(shellQuoted(id))" }
    let installCommand: String? = "curl -fsSL https://antigravity.google/cli/install.sh | bash"
    /// agy has no flag to name a conversation, so the app types this once it is up.
    let renameCommand: String? = "/rename"
    let mark = AgentMark.drawn { AntigravityMark.image(size: $0) }
    var transcripts: (any TranscriptSource)? { AntigravityTranscripts() }

    func matches(process: String) -> Bool { process == "agy" }

    /// Each agy process in a pane, with the conversation whose `presence/<id>.lock` it holds open:
    /// the title Antigravity gave it and whether it runs, from its summaries database when sqlite3
    /// is there, and its last message and the start of its last reply from the transcript's tail.
    /// Falls back to `last_conversations.json` only when `presence/` does not exist, so a new or
    /// cleared session never recycles a closed session's reply in the same folder.
    var scanScript: String? {
        #"""
        ag="$HOME/.gemini/antigravity-cli"
        cs="$HOME/.cache/swarm/scan"
        [ -d "$cs" ] || (umask 077; mkdir -p "$cs")
        printf '%s\n' "$PS" | awk '{ n = $3; sub(/.*\//, "", n) } n == "agy" { print $1, $2 }' |
        while read -r pid ppid; do
          tm=$(pane_of "$pid"); [ -n "$tm" ] || continue
          id=$(\#(AntigravityTranscripts.presenceIDScript))
          if [ -z "$id" ] && [ ! -d "$ag/presence" ]; then
            cwd=$(cwd_of "$pid")
            id=$(\#(AntigravityTranscripts.idScript))
          fi
          st=""; title=""; last=""; reply=""
          case $id in ''|*[!A-Za-z0-9-]*) id="" ;; esac
          if [ -n "$id" ]; then
            if command -v sqlite3 >/dev/null 2>&1 && [ -f "$ag/conversation_summaries.db" ]; then
              # Read-only opens need agy's -wal and -shm files; without them nothing is unwritten, so immutable reads it.
              q="select title, status from conversation_summaries where conversation_id = '$id'"
              row=$(sqlite3 -readonly -json "$ag/conversation_summaries.db" "$q" 2>/dev/null) \
                || row=$(sqlite3 -json "file:$ag/conversation_summaries.db?immutable=1" "$q" 2>/dev/null)
              title=$(printf '%s' "$row" | grep -oE '"title":"([^"\\]|\\.)*"' | head -n 1 | sed 's/^"title"://' | base64 | tr -d '\n')
              case $row in *STATUS_RUNNING*) st=busy ;; *STATUS_IDLE*) st=idle ;; esac
            fi
            tf="$ag/brain/$id/.system_generated/logs/transcript_full.jsonl"
            if [ -f "$tf" ]; then
              size=$(( $(wc -c < "$tf") ))
              cf="$cs/agy-$id"
              csize=""
              if [ -f "$cf" ]; then
                { read -r csize; read -r last; read -r reply; } < "$cf"
              fi
              if [ "$csize" != "$size" ]; then
                recent=$(tail -c 200000 "$tf")
                last=$(printf '%s' "$recent" | grep -E '"type":"(USER_INPUT|PLANNER_RESPONSE)"' | tail -n 1 | grep -oE '"created_at":"[^"]+"' | head -n 1 | cut -d'"' -f4)
                reply=$(printf '%s' "$recent" | grep '"type":"PLANNER_RESPONSE"' | grep '"content":"' | tail -n 1 | grep -oE '"content":"([^"\\]|\\.){0,250}' | head -n 1 | sed 's/^"content"://' | base64 | tr -d '\n')
                (umask 077; printf '%s\n' "$size" "$last" "$reply" > "$cf.$$" && mv -f "$cf.$$" "$cf")
              fi
            fi
          fi
          # The conversation the process started with, from the first stream in its log, which
          # names the process: the session's own, whichever one Agent View has opened since.
          hf="$cs/agy-home-$pid"; home=""
          [ -f "$hf" ] && read -r home < "$hf"
          if [ -z "$home" ]; then
            for lf in $(ls -t "$ag"/log/cli-*.log 2>/dev/null | head -n 40); do
              if head -n 5 "$lf" | grep -q "process with pid $pid\$"; then
                home=$(grep -m 1 -o 'Starting conversation update stream for [0-9a-f-]*' "$lf" | awk '{ print $NF }')
                break
              fi
            done
            case $home in ''|*[!A-Za-z0-9-]*) home="" ;; *) (umask 077; printf '%s\n' "$home" > "$hf") ;; esac
          fi
          htitle=""
          if [ -n "$home" ] && [ "$home" != "$id" ] && command -v sqlite3 >/dev/null 2>&1 && [ -f "$ag/conversation_summaries.db" ]; then
            q="select title from conversation_summaries where conversation_id = '$home'"
            htitle=$(sqlite3 -readonly -json "$ag/conversation_summaries.db" "$q" 2>/dev/null \
              || sqlite3 -json "file:$ag/conversation_summaries.db?immutable=1" "$q" 2>/dev/null)
            htitle=$(printf '%s' "$htitle" | grep -oE '"title":"([^"\\]|\\.)*"' | head -n 1 | sed 's/^"title"://' | base64 | tr -d '\n')
          fi
          printf '@A~|~antigravity~|~%s~|~%s~|~%s~|~%s~|~%s~|~~|~%s~|~%s~|~%s~|~~|~%s~|~%s\n' "$pid" "$ppid" "$st" "$id" "$tm" "$title" "$last" "$reply" "$home" "$htitle"
        done
        """#
    }

    func read(screen lines: [String]) -> AgentScreen {
        AntigravityScreen.read(lines)
    }

    /// What's above the input box or the open prompt, since the status line under them changes on its own.
    func content(of lines: [String]) -> [String] {
        AntigravityScreen.content(lines)
    }

    /// Selecting Write-in opens the input box: if the cursor is already on it, Enter opens it.
    func keysToFocusFreeText(_ option: AgentPrompt.Option, in prompt: AgentPrompt) -> [String] {
        if prompt.cursorInField { return ["Enter"] }
        return option.key.isEmpty ? prompt.arrowKeys(to: option) : [option.key]
    }

    /// The resume hint Antigravity prints as it quits.
    let boilerplate = ["agy --conversation", "to resume this conversation"]
}

/// Reading Antigravity's screen. Its input box is a `>` line between two rules, over a status line
/// ending in "[mode · ]model · effort". While it works a braille spinner names the step
/// ("⣻  Reading file..."); a question or approval replaces the input box with a menu over a
/// "↑/↓ Navigate" hint.
enum AntigravityScreen {
    static func read(_ all: [String]) -> AgentScreen {
        // Agent View splits the screen: its conversations on the left, the open one on the right,
        // which may hold an Agent View of its own for its subagents.
        var lines = all
        var lists: [[String]] = []
        while let split = splitView(lines) ?? stackedView(lines) {
            lists.append(split.left)
            lines = split.right
        }
        var screen = AgentScreen()
        let above = content(lines)
        screen.prompt = prompt(in: lines)
        let spinner = above.last { isSpinner($0) }
        screen.working = spinner != nil
        if let spinner {
            let text = String(spinner.trimmingCharacters(in: .whitespaces).dropFirst())
                .trimmingCharacters(in: .whitespaces)
                // The plan strip above the composer already shows step progress.
                .replacing(#/^\d+/\d+\s+steps?\s*(?:·\s*)?/#, with: "")
                .trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "...", with: "…")
            if !text.isEmpty { screen.status = text }
        }
        screen.headline = headline(above)
        screen.queued = queuedMessages(in: lines)
        screen.input = inputText(in: lines)
        if let statusIndex = lines.lastIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let statusLine = lines[statusIndex]
            let s = settings(statusLine: statusLine)
            screen.mode = s.mode
            screen.model = s.model
            screen.effort = s.effort
            screen.backgroundCount = s.backgroundCount
            let lowerStatus = statusLine.trimmingCharacters(in: .whitespaces).lowercased()
            let isStatusBar = s.model != nil || s.backgroundCount > 0
                || lowerStatus.contains("for shortcuts") || lowerStatus.contains("esc to cancel")
                || lowerStatus.hasPrefix("press up to edit")
            if screen.prompt == nil || screen.prompt?.allowsTyping == true, let box = inputBox(lines) {
                let closeRule = lines[(box + 1)...min(box + 8, lines.count - 1)].firstIndex(where: isRule) ?? (box + 1)
                let end = isStatusBar ? statusIndex : (statusIndex + 1)
                if closeRule + 1 < end {
                    let footerLines = lines[(closeRule + 1)..<end]
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty && !isRule($0) && !$0.lowercased().hasPrefix("press up to edit") && !$0.hasPrefix("└ ") }
                    for line in footerLines {
                        if let agent = parseActiveAgent(line) {
                            screen.activeAgents.append(agent)
                        } else {
                            screen.footer.append(line)
                        }
                    }
                }
            }
        }
        screen.signIn = signIn(in: lines)
        if screen.prompt == nil { screen.waiting = lists.lazy.compactMap(waiting(inList:)).first }
        if !screen.working && screen.prompt == nil && screen.signIn == nil {
            screen.notice = notice(in: above)
        }
        return screen
    }

    /// Agent View's two halves, when its divider runs down most of the screen at one column:
    /// the list of conversations, and the open one as agy shows it on its own.
    static func splitView(_ lines: [String]) -> (left: [String], right: [String])? {
        let columns = lines.compactMap { line in line.firstIndex(of: "│").map { line.distance(from: line.startIndex, to: $0) } }
        let counts = Dictionary(columns.map { ($0, 1) }, uniquingKeysWith: +)
        guard let (column, count) = counts.max(by: { $0.value < $1.value }), column >= 20,
              count * 2 >= lines.filter({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }).count else { return nil }
        var left: [String] = [], right: [String] = []
        for line in lines {
            let chars = Array(line)
            guard chars.count > column else { left.append(line); right.append(""); continue }
            left.append(String(chars[..<column]))
            var rest = chars[(column + 1)...]
            if rest.first == " " { rest = rest.dropFirst() }
            right.append(String(rest))
        }
        // A table on screen can line up too; only Agent View's list has its groups.
        guard left.contains(where: { $0.contains("Agent View") || $0.contains("Subagents") || $0.contains("▾ ") }) else { return nil }
        return (left, right)
    }

    /// Agent View on a narrow screen: its list on top, down to its key hints ("? all keys · alt+]
    /// chat") and the rule under them, the open conversation below.
    static func stackedView(_ lines: [String]) -> (left: [String], right: [String])? {
        guard let top = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
              lines[top].trimmingCharacters(in: .whitespaces).hasPrefix("◆ Agent View") else { return nil }
        let isRule = { (line: String) in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.count >= 20 && t.allSatisfy { $0 == "─" }
        }
        guard let hints = lines[top...].firstIndex(where: { $0.contains("? all keys") }),
              let rule = lines[(hints + 1)...].firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
              isRule(lines[rule]) else { return nil }
        return (Array(lines[..<rule]), Array(lines[(rule + 1)...]))
    }

    /// The first conversation under Agent View's "Needs you" heading, with what it waits for:
    /// "◆ Execute Kernels In…  Approve: Editing update_doc…  1h" reads "Execute Kernels In…:
    /// Approve: Editing update_doc…".
    static func waiting(inList lines: [String]) -> String? {
        let trimmed = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        guard let heading = trimmed.firstIndex(where: { $0.wholeMatch(of: #/▾?\s*Needs you(?:\s+\d+)?/#) != nil }),
              let item = trimmed[(heading + 1)...].first(where: { !$0.isEmpty }) else { return nil }
        var text = item
        if let marker = text.firstMatch(of: #/^(?:[›◆○●◉]\s*)+/#) { text.removeSubrange(marker.range) }
        let fields = text.components(separatedBy: "  ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let name = fields.first, !name.hasPrefix("▾") else { return nil }
        // The last field is how long ago, "1h" or "now".
        let reason = fields.dropFirst().filter { $0.wholeMatch(of: #/now|\d+[smhdw]/#) == nil }.first
        return reason.map { "\(name): \($0)" } ?? name
    }

    /// A step's spinner: a braille character, then the step.
    static func isSpinner(_ line: String) -> Bool {
        guard let first = line.trimmingCharacters(in: .whitespaces).unicodeScalars.first else { return false }
        return (0x2801...0x28FF).contains(first.value)
    }

    /// A running subagent line in the footer: `● Agent(self: GPU Kernel Optimize...`, `● Agent(Researcher)`,
    /// or with what it does: `● Agent(self: M6 Metal Optimizer) · Gemini 4 Neon  Run the parity test · 2h18m44s`,
    /// read as "M6 Metal Optimizer: Run the parity test".
    static func parseActiveAgent(_ line: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespaces)
        for prefix in ["● ", "◯ ", "◉ ", "⏺ "] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        guard text.hasPrefix("Agent(") else { return nil }
        text = String(text.dropFirst("Agent(".count))
        var task = ""
        if let close = text.firstIndex(of: ")") {
            // After the name: " · model  task · elapsed", fields set apart by two spaces.
            let rest = text[text.index(after: close)...].components(separatedBy: "  ")
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if rest.count > 1 {
                task = rest.dropFirst().joined(separator: " ")
                    .replacing(#/\s*·\s*(?:\d+h)?(?:\d+m)?\d+s$/#, with: "")
                    .replacingOccurrences(of: "...", with: "…")
            }
            text = String(text[..<close])
        }
        if let m = text.firstMatch(of: #/^[A-Za-z0-9_-]+:\s+(.+)$/#) {
            text = String(m.output.1)
        }
        text = text.replacingOccurrences(of: "...", with: "…").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return task.isEmpty || task == "Generating" ? text : "\(text): \(task)"
    }

    /// A rule across the screen from its left edge; the model picker's search field is underlined
    /// with an indented one.
    private static func isRule(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return line.hasPrefix("─") && t.count >= 10 && t.allSatisfy { $0 == "─" }
    }

    /// The input box: a `>` line between two rules, near the bottom. Supports multi-line drafts
    /// and tall footers with multiple background tasks or active subagents below the box.
    private static func inputBox(_ lines: [String]) -> Int? {
        let start = max(lines.count - 26, 0)
        return lines.indices.dropFirst(start).last { i in
            guard i > 0, lines[i].hasPrefix(">"), isRule(lines[i - 1]) else { return false }
            let closeLimit = min(i + 8, lines.count - 1)
            guard i + 1 <= closeLimit else { return false }
            return lines[(i + 1)...closeLimit].contains(where: isRule)
        }
    }

    /// The text in the input box, however many lines it takes: the last line after a rule that
    /// starts with `>`, through the line before the next rule, the `>` and the continuation
    /// lines' indent taken off. Nil without a box.
    static func inputText(in lines: [String]) -> String? {
        guard let start = lines.indices.dropFirst().last(where: { lines[$0].hasPrefix(">") && isRule(lines[$0 - 1]) }),
              let close = lines[(start + 1)...].firstIndex(where: isRule) else { return nil }
        let text = lines[start..<close].enumerated().map { i, line in
            i == 0 ? String(line.dropFirst()) : line
        }
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .joined(separator: "\n")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Queued messages shown right above the input box (`▸ ...`), stripped of the send-immediately hint.
    static func queuedMessages(in lines: [String]) -> [String] {
        guard let box = inputBox(lines), box >= 2 else { return [] }
        var found: [String] = []
        var i = box - 2
        while i >= 0 {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("▸ ") {
                let cleaned = String(trimmed.dropFirst(2))
                    .replacing(#/\s*\(alt\+m\s+to\s+send\s+immediately\)\s*$/#, with: "")
                    .replacingOccurrences(of: "...", with: "…")
                    .trimmingCharacters(in: .whitespaces)
                if !cleaned.isEmpty { found.insert(cleaned, at: 0) }
            } else if trimmed.hasPrefix("└ Tip") || trimmed.isEmpty {
                // Tips can sit beside queued messages above the box.
            } else {
                break
            }
            i -= 1
        }
        return found
    }

    /// The screen above the input box, or above the open menu's title rule.
    static func content(_ lines: [String]) -> [String] {
        if let box = inputBox(lines) {
            var above = Array(lines[..<(box - 1)])
            // Queued messages (including wrapped continuations) and tips sit just above the box.
            while let last = above.last {
                let trimmed = last.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("▸ ") || trimmed.hasPrefix("└ Tip") {
                    above.removeLast()
                } else if trimmed.contains("(alt+m to send immediately)") {
                    // Wrapped tail of a queued message: strip back through its opening `▸ ` line.
                    var cut = above.count - 1
                    while cut > 0, !above[cut].trimmingCharacters(in: .whitespaces).hasPrefix("▸ ") {
                        cut -= 1
                    }
                    if above[cut].trimmingCharacters(in: .whitespaces).hasPrefix("▸ ") {
                        above.removeSubrange(cut..<above.count)
                    } else {
                        break
                    }
                } else {
                    break
                }
            }
            return above
        }
        if let hint = hintLine(lines), let rule = lines[..<hint].lastIndex(where: isRule), rule > 0 {
            // The menu's title ("Command", "Pending edit") sits over its rule.
            return Array(lines[..<(rule - 1)])
        }
        return lines
    }

    /// The first line of Antigravity's last message: the indented lines after its last step,
    /// thought or your own message.
    static func headline(_ lines: [String]) -> String? {
        let markers = ["● ", "○ ", "▸ ", "> ", "└ ", "⎿"]
        let start = lines.lastIndex { l in
            markers.contains { l.hasPrefix($0) } || l.trimmingCharacters(in: .whitespaces).hasPrefix("⎿") || isSpinner(l)
        }
        let after = start.map { lines[($0 + 1)...] } ?? lines[...]
        return after.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("? ") && !$0.hasPrefix("│") && !$0.hasPrefix("┃") }
            .first { ScreenText.isProse($0) || (!$0.isEmpty && !ScreenText.isChrome($0) && !isRule($0)) }
    }

    /// The status line's right end: "auto · Gemini 4 Neon · high", the mode left out in the default
    /// mode, and optional trailing "· 1 subagent(s) · 2 task(s) · /tasks" when work runs beside it.
    static func settings(statusLine: String) -> (mode: AgentMode?, model: String?, effort: String?, backgroundCount: Int) {
        let parts = statusLine.components(separatedBy: "  ").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let right = parts.last, right.contains(" · ") else { return (nil, nil, nil, 0) }
        var fields = right.components(separatedBy: " · ")
        var background = 0
        while let last = fields.last {
            if last.hasPrefix("/") || last.hasPrefix("alt+") || last.hasPrefix("⚑") {
                // "/tasks", Agent View's "alt+[ agents" and its "⚑ 1 needs you".
                fields.removeLast()
            } else if let m = last.firstMatch(of: #/^(\d+)\s+(?:task|subagent)(?:\(s\)|s)?\b/#) {
                // "2 task(s)" and "1 subagent(s)" both run beside the conversation.
                background += Int(m.output.1) ?? 0
                fields.removeLast()
            } else {
                break
            }
        }
        let modes: [String: AgentMode] = ["auto": .auto, "plan": .plan, "accept-edits": .acceptEdits]
        var mode = AgentMode.standard
        if let first = fields.first, let m = modes[first] {
            mode = m
            fields.removeFirst()
        }
        guard fields.count >= 2 else { return (nil, nil, nil, background) }
        let effort = fields.removeLast()
        return (mode, fields.joined(separator: " · "), effort.capitalized, background)
    }

    /// The hint under an open menu: "↑/↓ Navigate · enter Confirm", or the model picker's "Keyboard: ↑/↓ Navigate…".
    private static func hintLine(_ lines: [String]) -> Int? {
        let start = max(lines.count - 20, 0)
        return lines.indices.dropFirst(start).last { line in
            let s = lines[line]
            return s.contains("↑/↓ Navigate") || s.contains("↑↓ Navigate")
        }
    }

    /// An option's first line: "> 1. Yes", "  2. No" or, in a menu without numbers, "> Yes" and "  No".
    private static func option(_ line: String) -> (cursor: Bool, number: Int?, label: String)? {
        guard line.hasPrefix("> ") || line.hasPrefix("❯ ") || line.hasPrefix("  ") else { return nil }
        let cursor = line.hasPrefix(">") || line.hasPrefix("❯")
        let body = line.dropFirst(2)
        guard let c = body.first, !c.isWhitespace else { return nil }
        if let m = body.firstMatch(of: #/^(\d{1,2})\.\s+(.+)$/#) {
            return (cursor, Int(m.output.1), String(m.output.2))
        }
        return (cursor, nil, String(body))
    }

    /// The open menu: its options, the cursor's, the question over them and what it asks about.
    /// Numbered options wrap onto lines that start at the left edge, which join their option.
    /// Falls back to an inline subagent approval banner above the input box (`ctrl+k approve · alt+j manage`).
    static func prompt(in lines: [String]) -> AgentPrompt? {
        if let modal = modalPrompt(in: lines) { return modal }
        return subagentApproval(in: content(lines))
    }

    private static func modalPrompt(in lines: [String]) -> AgentPrompt? {
        // The slash command list shows the same hint, with Tab to complete: not a question.
        guard let hint = hintLine(lines), !lines[hint].contains("tab Complete") else { return nil }
        let top = max(hint - 70, 0)
        guard let cursor = lines[top..<hint].lastIndex(where: { $0.hasPrefix("> ") || $0.hasPrefix("❯ ") }),
              let first = option(lines[cursor]) else { return nil }
        let numbered = first.number != nil
        // Downward from the cursor's option, then upward, each option with its wrapped lines.
        var rows: [(number: Int?, label: String, detail: String?, cursor: Bool)] = [(first.number, first.label, nil, true)]
        var i = cursor + 1
        while i < hint {
            let line = lines[i]
            if line.trimmingCharacters(in: .whitespaces).isEmpty { break }
            if let o = option(line), numbered ? o.number == (rows.last?.number ?? 0) + 1 : o.number == nil {
                rows.append((o.number, o.label, nil, false))
            } else if numbered, let c = line.first, !c.isWhitespace {
                rows[rows.count - 1].label += " " + line.trimmingCharacters(in: .whitespaces)
            } else if numbered, line.hasPrefix("   ") {
                let text = line.trimmingCharacters(in: .whitespaces)
                rows[rows.count - 1].detail = [rows[rows.count - 1].detail, text].compactMap { $0 }.joined(separator: " ")
            } else {
                break
            }
            i += 1
        }
        var start = cursor
        var wrapped: [String] = []
        var wrappedDetails: [String] = []
        var j = cursor - 1
        while j >= top {
            let line = lines[j]
            if let o = option(line), numbered ? o.number == (rows.first?.number ?? 0) - 1 : (o.number == nil && wrapped.isEmpty && wrappedDetails.isEmpty) {
                let detail = wrappedDetails.isEmpty ? nil : wrappedDetails.joined(separator: " ")
                rows.insert((o.number, ([o.label] + wrapped).joined(separator: " "), detail, false), at: 0)
                wrapped = []
                wrappedDetails = []
                start = j
            } else if numbered, let c = line.first, !c.isWhitespace, !line.hasSuffix("?") {
                wrapped.insert(line.trimmingCharacters(in: .whitespaces), at: 0)
            } else if numbered, line.hasPrefix("   "), !line.trimmingCharacters(in: .whitespaces).isEmpty {
                wrappedDetails.insert(line.trimmingCharacters(in: .whitespaces), at: 0)
            } else {
                break
            }
            j -= 1
        }
        guard rows.count >= 2 else { return nil }
        let options = rows.map { row -> AgentPrompt.Option in
            var label = row.label
            var current = false
            if label.hasSuffix("(current)") {
                label = String(label.dropLast("(current)".count)).trimmingCharacters(in: .whitespaces)
                current = true
            }
            var o = AgentPrompt.Option(key: row.number.map(String.init) ?? "", label: label, detail: row.detail)
            o.isCurrent = current
            o.isFreeText = label.hasPrefix("Write-in") || label == "Type something." || label == "Type something" || label == "Other"
            return o
        }
        // Above the options, under the menu's rule: what it asks about, then the question. An
        // approval's title ("Command", "Pending edit") sits over the rule; the model picker's
        // ("Switch Model") under it, with no question.
        let region = Array(lines[top..<start])
        let ruleAt = region.lastIndex(where: isRule)
        let raw = ruleAt.map { Array(region[($0 + 1)...]) } ?? region
        let title = ruleAt.flatMap { $0 > 0 ? region[$0 - 1].trimmingCharacters(in: .whitespaces) : nil }
        let trimmed = raw.map { $0.trimmingCharacters(in: .whitespaces) }
        var prompt: AgentPrompt
        if let q = trimmed.lastIndex(where: { $0.hasSuffix("?") }) {
            // A question that wrapped: the lines before it, back to one that starts a sentence.
            var question = trimmed[q]
            var k = q - 1
            while k >= 0, let c = question.first, c.isLowercase, !trimmed[k].isEmpty {
                question = trimmed[k] + " " + question
                k -= 1
            }
            question = question.replacingOccurrences(of: #"^Question \d+/\d+:\s*"#, with: "", options: .regularExpression)
            prompt = AgentPrompt(question: question, options: options, selected: rows.firstIndex { $0.cursor })
            let hints = ["shift+tab to", "requesting permission for"]
            let details = raw.indices.filter { $0 <= k || $0 > q }
                .map { raw[$0].replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) }
                .filter { line in
                    let t = line.trimmingCharacters(in: .whitespaces).lowercased()
                    return !t.isEmpty && !hints.contains { t.hasPrefix($0) }
                }
            if !details.isEmpty, title != "Question" {
                // A command wraps at the screen's edge: its lines are one command. A diff keeps its lines.
                let shown = title == "Command"
                    ? [details.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")] : details
                prompt.context = [title ?? "Details"] + shown
            }
        } else {
            guard let heading = trimmed.first(where: { !$0.isEmpty }) else { return nil }
            prompt = AgentPrompt(question: heading, options: options, selected: rows.firstIndex { $0.cursor })
        }
        return prompt
    }

    /// An inline subagent permission banner above the input box:
    /// `│ self needs approval for Bash`, a rule, the tool call, and `│ ctrl+k approve · alt+j manage`.
    /// Handles narrow panes where the heading, command, or shortcut hint wraps across multiple
    /// bordered lines, and accepts any vertical bar glyph used by Ink/TUI borders.
    private static func subagentApproval(in lines: [String]) -> AgentPrompt? {
        let barChars: Set<Character> = ["│", "┃", "▏", "▎", "▍", "▌", "║", "|"]
        func unborder(_ line: String) -> String? {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let first = trimmed.first, barChars.contains(first) else { return nil }
            var body = String(trimmed.dropFirst())
            if let last = body.last, barChars.contains(last) { body = String(body.dropLast()) }
            return body.trimmingCharacters(in: .whitespaces)
        }

        // Find the shortcut hint line of the latest bordered approval box (searching all captured lines).
        guard let hintIdx = lines.indices.last(where: { i in
            guard let body = unborder(lines[i]) else { return false }
            let lower = body.lowercased()
            return lower.contains("ctrl+") && (lower.contains("approve") || lower.contains("alt+"))
        }) else { return nil }

        // Walk both downward and upward through the contiguous bordered block so wrapped hints
        // (e.g. `│ ctrl+k approve · alt+j` / `│ manage`) and long wrapped commands stay intact.
        var bottom = hintIdx
        while bottom + 1 < lines.count, unborder(lines[bottom + 1]) != nil { bottom += 1 }
        var top = hintIdx
        while top > 0, unborder(lines[top - 1]) != nil { top -= 1 }

        // Ignore only if a new user turn or substantial non-status prose followed the box.
        for j in (bottom + 1)..<lines.count {
            let t = lines[j].trimmingCharacters(in: .whitespaces)
            if t.isEmpty || isSpinner(t) || isRule(t)
                || t.hasPrefix("▸ ") || t.hasPrefix("└ ")
                || t.contains("(alt+m to send immediately)")
                || t.hasPrefix("╭") || t.hasPrefix("╰") || t.hasPrefix("┌") || t.hasPrefix("└") {
                continue
            }
            return nil
        }

        let innerAboveHint = (top..<hintIdx).compactMap { unborder(lines[$0]) }
        let hintText = (hintIdx...bottom).compactMap { unborder(lines[$0]) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard let firstNonEmpty = innerAboveHint.firstIndex(where: { !$0.isEmpty }) else { return nil }
        let isDivider: (String) -> Bool = { line in
            !line.isEmpty && line.allSatisfy { $0 == "─" || $0 == "━" || $0 == "═" }
        }
        // The heading can wrap across multiple lines above the inner horizontal divider rule.
        let dividerIdx = innerAboveHint[firstNonEmpty...].firstIndex(where: isDivider)
        let headingRange = firstNonEmpty..<(dividerIdx ?? innerAboveHint.index(after: firstNonEmpty))
        let heading = innerAboveHint[headingRange]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard heading.localizedCaseInsensitiveContains("needs approval")
            || heading.localizedCaseInsensitiveContains("approval")
            || hintText.lowercased().contains("approve") else { return nil }

        // Parse shortcut options from "ctrl+k approve · alt+j manage" (including wrapped labels).
        var options: [AgentPrompt.Option] = []
        for part in hintText.components(separatedBy: CharacterSet(charactersIn: "·•")) {
            let item = part.trimmingCharacters(in: .whitespaces)
            if let m = item.firstMatch(of: #/^(?i)(ctrl|alt)\+([a-z0-9])\s+(.+)$/#) {
                let prefix = m.output.1.lowercased() == "ctrl" ? "C-" : "M-"
                let key = prefix + m.output.2.lowercased()
                let rawLabel = String(m.output.3).trimmingCharacters(in: .whitespaces)
                let label = rawLabel.prefix(1).uppercased() + rawLabel.dropFirst()
                options.append(AgentPrompt.Option(key: key, label: label))
            } else if let m = item.firstMatch(of: #/^(?i)(esc|enter)\s+(.+)$/#) {
                let key = m.output.1.lowercased() == "esc" ? "Escape" : "Enter"
                let rawLabel = String(m.output.2).trimmingCharacters(in: .whitespaces)
                let label = rawLabel.prefix(1).uppercased() + rawLabel.dropFirst()
                options.append(AgentPrompt.Option(key: key, label: label))
            }
        }
        guard !options.isEmpty else { return nil }

        // Body lines between the heading/rule and the hint line.
        let bodyStart = dividerIdx.map { innerAboveHint.index(after: $0) } ?? headingRange.upperBound
        let bodyLines = bodyStart < innerAboveHint.endIndex
            ? innerAboveHint[bodyStart...].filter { !$0.isEmpty && !isDivider($0) }
            : []
        var context: [String] = []
        if !bodyLines.isEmpty {
            let tool = heading.firstMatch(of: #/(?i)needs approval for\s+(.+)$/#).map { String($0.output.1).trimmingCharacters(in: .whitespaces) }
            var joined = ""
            for (idx, raw) in bodyLines.enumerated() {
                let piece = idx == 0 && raw.hasPrefix("● ") ? String(raw.dropFirst(2)) : raw
                if joined.isEmpty {
                    joined = piece
                } else if joined.hasSuffix("-") || joined.hasSuffix("/") {
                    joined += piece
                } else {
                    joined += " " + piece
                }
            }
            if let tool, joined.hasPrefix("\(tool)("), joined.hasSuffix(")") {
                joined = String(joined.dropFirst(tool.count + 1).dropLast())
            }
            context = [tool ?? "Details", joined]
        }

        var prompt = AgentPrompt(question: heading, options: options, selected: 0)
        prompt.context = context
        prompt.canCancel = false
        prompt.allowsTyping = true
        return prompt
    }

    /// A trailing warning or error printed only to the terminal (such as quota reached),
    /// with its trailing Error ID dropped.
    static func notice(in lines: [String]) -> String? {
        ScreenText.trailingNotice(in: lines, prefixes: ["⚠️ ", "⚠ ", "✗ "], dropping: ["error id:"])
    }

    /// Antigravity asks to sign in with a link to Google's sign-in page, and over SSH for the code it gives back.
    private static func signIn(in lines: [String]) -> AgentSignIn? {
        let recent = Array(lines.suffix(30))
        guard recent.contains(where: { $0.contains("accounts.google.com") }) else { return nil }
        let asks = recent.contains { $0.lowercased().contains("code") && $0.contains(":") }
        return AgentSignIn(message: "Sign in to Antigravity", url: ScreenText.wrappedURL(in: recent), asksForCode: asks)
    }
}
