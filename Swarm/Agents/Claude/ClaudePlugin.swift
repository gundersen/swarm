import Foundation

/// Claude Code: spotted by its process title, matched to its pane through its registry
/// (~/.claude/sessions/<pid>.json), read from ~/.claude/projects/…/<session>.jsonl.
struct ClaudePlugin: AgentPlugin {
    let kind = AgentKind("claude")
    let name = "Claude Code"
    let shortName = "Claude"
    let command = "claude"
    let mark = AgentMark.drawn { ClaudeMark.image(size: $0) }
    var transcripts: (any TranscriptSource)? { ClaudeTranscripts() }
    func resumeCommand(conversation: String) -> String? { "claude --resume \(shellQuoted(conversation))" }

    /// Claude Code sets its process title to its version, e.g. 2.1.332.
    func matches(process: String) -> Bool {
        let c = process.lowercased()
        return c == "claude" || c.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil
    }

    /// Reads Claude Code's registry, counting only live pids since files outlive their
    /// agents. Title, last message and Claude's last reply come from the transcript's tail,
    /// kept in ~/.cache/swarm/scan by the transcript's size, so an agent that wrote nothing
    /// since the last scan costs a `wc` instead of three passes over 300 KB.
    /// Registry files are named by pid, so a dead one costs a `kill -0` and nothing more.
    var scanScript: String? {
        #"""
        cs="$HOME/.cache/swarm/scan"
        [ -d "$cs" ] || (umask 077; mkdir -p "$cs")
        for f in "$HOME"/.claude/sessions/*.json; do
          [ -f "$f" ] || continue
          n=${f##*/}; n=${n%.json}
          case $n in ''|*[!0-9]*) ;; *) kill -0 "$n" 2>/dev/null || continue ;; esac
          # Every field in one sed: the first line that has each, its last match on that line.
          # The echo ends the file's last line, which macOS sed would otherwise print fields of unbroken.
          pid=""; tm=""; sid=""; st=""; nm=""
          while IFS= read -r l; do
            case $l in
              P*) [ -n "$pid" ] || pid=${l#P} ;;
              T*) [ -n "$tm" ] || tm=${l#T} ;;
              S*) [ -n "$sid" ] || sid=${l#S} ;;
              U*) [ -n "$st" ] || st=${l#U} ;;
              N*) [ -n "$nm" ] || nm=${l#N} ;;
            esac
          done <<EOF
        $({ head -c 8000 "$f"; echo; } | sed -n -e h -e 's/.*"pid":\([0-9][0-9]*\).*/P\1/p' -e g -e 's/.*"tmux":"\([^"]*\)".*/T\1/p' -e g -e 's/.*"sessionId":"\([^"]*\)".*/S\1/p' -e g -e 's/.*"status":"\([^"]*\)".*/U\1/p' -e g -e 's/.*"name":"\([^"]*\)".*/N\1/p')
        EOF
          [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || continue
          [ -n "$tm" ] || continue
          ppid=$(ppid_of "$pid")
          title=""; last=""; reply=""
          for tf in "$HOME"/.claude/projects/*/"$sid".jsonl; do
            if [ -f "$tf" ]; then
              size=$(( $(wc -c < "$tf") ))
              case $sid in *[!A-Za-z0-9-]*) cf="" ;; *) cf="$cs/claude-$sid" ;; esac
              csize=""
              if [ -n "$cf" ] && [ -f "$cf" ]; then
                { read -r csize; read -r title; read -r last; read -r reply; } < "$cf"
              fi
              if [ "$csize" != "$size" ]; then
                recent=$(tail -c 300000 "$tf")
                title=$(printf '%s' "$recent" | grep -oE '"aiTitle":"([^"\\]|\\.)*"' | tail -n 1 | sed 's/^"aiTitle"://' | base64 | tr -d '\n')
                # The last message either way: a user or assistant line's timestamp.
                last=$(printf '%s' "$recent" | grep -E '"type":"(user|assistant)"' | tail -n 1 | grep -oE '"timestamp":"[^"]+"' | tail -n 1 | cut -d'"' -f4)
                # The start of Claude's last reply, still JSON-escaped, cut between characters.
                reply=$(printf '%s' "$recent" | grep -E '"type":"assistant"' | grep -oE '"type":"text","text":"([^"\\]|\\.){0,250}' | tail -n 1 | sed 's/^"type":"text","text"://' | base64 | tr -d '\n')
                # Written aside and moved, since another device's scan can read it at the same time.
                [ -n "$cf" ] && (umask 077; printf '%s\n' "$size" "$title" "$last" "$reply" > "$cf.$$" && mv -f "$cf.$$" "$cf")
              fi
            fi
            break
          done
          printf '@A~|~claude~|~%s~|~%s~|~%s~|~%s~|~%s~|~%s~|~%s~|~%s~|~%s\n' "$pid" "$ppid" "$st" "$sid" "$tm" "$nm" "$title" "$last" "$reply"
        done
        # Claude Code before it's in the registry, such as at the folder trust check a new login
        # asks for first: so the session opens in the conversation, with the check as its prompt.
        # The process is "claude", or its version (2.1.337) where the name comes from the binary.
        printf '%s\n' "$PS" | awk '{ n = $3; sub(/.*\//, "", n) } n == "claude" || n ~ /^[0-9]+\.[0-9]+\.[0-9]+$/ { print $1, $2 }' |
        while read -r pid ppid; do
          [ -e "$HOME/.claude/sessions/$pid.json" ] && continue
          tm=$(pane_of "$pid")
          [ -n "$tm" ] || continue
          printf '@A~|~claude~|~%s~|~%s~|~~|~~|~%s~|~~|~~|~~|~\n' "$pid" "$ppid" "$tm"
        done
        """#
    }

    /// Working while "esc to interrupt" shows. The headline is the first prose line of
    /// the last ⏺ message; tool calls and status notes also start with ⏺ and are skipped.
    func read(screen lines: [String]) -> AgentScreen {
        let cleaned = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        var screen = AgentScreen()
        screen.working = cleaned.contains { $0.contains("esc to interrupt") }
        screen.prompt = ClaudeScreen.prompt(in: lines)
        screen.signIn = ClaudeScreen.signIn(in: lines)
        screen.activeAgents = ClaudeScreen.activeAgents(in: cleaned)
        screen.backgroundCount = ClaudeScreen.backgroundCount(in: cleaned)
        screen.footer = ClaudeScreen.footer(in: cleaned, backgroundCount: screen.backgroundCount)
        screen.mode = ClaudeScreen.mode(in: cleaned)

        func isMessage(_ line: String) -> Bool {
            guard line.hasPrefix("⏺ ") else { return false }
            let body = line.dropFirst(2)
            if Self.toolLine.matches(String(body)) { return false }
            let lower = body.lowercased()
            let notes = ["background", "running ", "ran ", "remote control", "automatic replies",
                         "interrupted", "compact", "task ", "agent "]
            return !notes.contains(where: lower.hasPrefix) && !lower.contains("background command")
        }
        if let start = cleaned.lastIndex(where: isMessage) {
            let first = String(cleaned[start].dropFirst(2))
            screen.headline = ScreenText.isProse(first) ? first
                : cleaned[(start + 1)...].prefix { !$0.hasPrefix("⏺") && !$0.hasPrefix("❯") }.first(where: ScreenText.isProse)
        }
        let spinners: Set<Character> = ["✻", "✶", "✢", "✳", "✽", "·", "*"]
        if let s = cleaned.last(where: { line in
            guard let first = line.first, spinners.contains(first) else { return false }
            return line.contains("…") || line.contains(" for ") || line.contains("esc to interrupt")
        }) {
            screen.status = String(s.dropFirst(1)).trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "(esc to interrupt)", with: "")
                .replacingOccurrences(of: " · esc to interrupt", with: "")
                .trimmingCharacters(in: .whitespaces)
        }
        return screen
    }

    /// A tool call's line, "Bash(…)" or a bare tool name, compiled once since every poll reads it.
    private static let toolLine = NSRegularExpression.fixed(#"^[A-Z][A-Za-z]*(\(|$)"#)

    func suggestion(styled lines: [String]) -> String? { ClaudeScreen.suggestion(in: lines) }

    /// Claude's terminal cuts each running subagent's line to the pane's width
    /// ("general-purpose  Read… 39s"), so those lines come from the transcript instead, with
    /// each subagent's whole description and how long it has run.
    func footer(_ lines: [String], runningAgents: [BackgroundTask], now: Date) -> [String] {
        let isAgentLine: (String) -> Bool = { $0.hasPrefix("◯ ") || $0.hasPrefix("○ ") || $0.hasPrefix("◉ ") }
        guard !runningAgents.isEmpty, let first = lines.firstIndex(where: isAgentLine) else { return lines }
        let agents = runningAgents.map { task -> String in
            let time = task.startedAt.map {
                Duration.seconds(now.timeIntervalSince($0))
                    .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
            }
            return "◯ " + task.title + (time.map { "  " + $0 } ?? "")
        }
        var shown = lines.filter { !isAgentLine($0) }
        shown.insert(contentsOf: agents, at: min(first, shown.count))
        return shown
    }

    /// The review's "Submit answers" row; the other row goes back to edit them.
    func submitChoice(inReview prompt: AgentPrompt) -> AgentPrompt.Option? {
        prompt.options.first { $0.label == "Submit answers" }
    }

    /// The resume hint Claude Code prints as it quits.
    let boilerplate = ["claude --resume"]

    /// What's above the input box, since the status lines under it change on their own.
    func content(of lines: [String]) -> [String] {
        guard let box = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("❯") }), box > 0 else {
            return lines
        }
        var above = Array(lines[..<box])
        while let last = above.last, last.trimmingCharacters(in: .whitespaces).allSatisfy({ "─━═-".contains($0) }) {
            above.removeLast()
        }
        return above
    }

    /// The screen decides working, since the registry stays "busy" while background
    /// shells run after a turn. The registry status still decides when the session needs you.
    func state(status: String?, screen: AgentScreen) -> AgentState {
        if screen.prompt != nil || screen.signIn != nil { return .needsYou }
        let s = status?.lowercased() ?? ""
        if ["wait", "permission", "input", "blocked", "attention", "ask"].contains(where: s.contains) { return .needsYou }
        return screen.working ? .working : .idle
    }
}
