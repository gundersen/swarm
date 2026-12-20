import Foundation

/// OpenAI's Codex CLI. Codex keeps no registry, so runs are found by process and the
/// conversation is the newest rollout begun in its folder.
struct CodexPlugin: AgentPlugin {
    let kind = AgentKind("codex")
    let name = "Codex"
    let shortName = "Codex"
    let command = "codex"
    func resumeCommand(conversation id: String) -> String? { "codex resume \(shellQuoted(id))" }
    let mark = AgentMark.symbol("chevron.left.forwardslash.chevron.right")
    var transcripts: (any TranscriptSource)? { CodexTranscripts() }

    func matches(process: String) -> Bool { process.lowercased().hasPrefix("codex") }

    /// Each codex process in a pane, with the newest rollout begun in its folder.
    var scanScript: String? {
        #"""
        for pid in $(pgrep -x codex 2>/dev/null); do
          tm=$(pane_of "$pid"); [ -n "$tm" ] || continue
          cwd=$(cwd_of "$pid")
          f=$(\#(CodexTranscripts.findScript))
          id=""; last=""
          if [ -n "$f" ]; then
            id=$(head -c 4000 "$f" | grep -oE '"id":"[^"]+"' | head -n 1 | cut -d'"' -f4)
            last=$(tail -n 1 "$f" | grep -oE '"timestamp":"[^"]+"' | head -n 1 | cut -d'"' -f4)
          fi
          printf '@A~|~codex~|~%s~|~%s~|~~|~%s~|~%s~|~~|~~|~%s\n' "$pid" "$(ppid_of "$pid")" "$id" "$tm" "$last"
        done
        """#
    }

    /// Menus mark the current choice with ›, or > on the sign-in screen.
    func read(screen lines: [String]) -> AgentScreen {
        let above = content(of: lines).map { $0.trimmingCharacters(in: .whitespaces) }
        var screen = AgentScreen(headline: Self.lastMessage(above) ?? ScreenText.lastProse(above))
        screen.working = lines.contains { $0.lowercased().contains("esc to interrupt") }
        if let line = above.last(where: { $0.hasPrefix("• ") && $0.contains("esc to interrupt") }) {
            screen.status = String(line.dropFirst(2).prefix { $0 != "(" }).trimmingCharacters(in: .whitespaces)
        }
        screen.prompt = ScreenText.menu(in: lines, cursors: "›>")
        screen.signIn = ScreenText.signIn(in: lines, marker: "Enter this one-time code", message: "Sign in to Codex")
            ?? ScreenText.signIn(in: lines, marker: "Finish signing in via your browser", message: "Sign in to Codex")
            ?? expiredLogin(lines)
        if !screen.working && screen.prompt == nil && screen.signIn == nil {
            screen.notice = ScreenText.trailingNotice(in: above, prefixes: ["■ ", "⚠️ ", "⚠ "])
        }
        return screen
    }

    /// The first line of Codex's last message. Messages and steps both start with •; steps
    /// name what was done ("Ran", "Edited"), and the running status ends in its timer.
    private static func lastMessage(_ lines: [String]) -> String? {
        let steps = ["Ran ", "Edited ", "Explored", "Read ", "Searched ", "Updated Plan", "Added ", "Deleted ",
                     "Called ", "Waited", "Working", "Interrupted"]
        return lines.last { line in
            guard line.hasPrefix("• ") else { return false }
            let body = line.dropFirst(2)
            return !steps.contains(where: body.hasPrefix) && !body.contains("esc to interrupt")
        }.map { String($0.dropFirst(2)) }
    }

    /// What's above the input box (› Ask Codex…), since the model line and key hints under it
    /// change on their own.
    func content(of lines: [String]) -> [String] {
        guard let box = lines.lastIndex(where: { $0.hasPrefix("› ") }), box > 0,
              lines[box].firstMatch(of: #/^›\s*\d+\./#) == nil else { return lines }
        return Array(lines[..<box])
    }

    /// Codex's menus move with the arrow keys and take Enter; numbers don't pick.
    func keys(choosing option: AgentPrompt.Option, in prompt: AgentPrompt) -> [String] {
        prompt.arrowKeys(to: option)
    }

    func keysToFocusFreeText(_ option: AgentPrompt.Option, in prompt: AgentPrompt) -> [String] {
        prompt.arrowKeys(to: option)
    }

    /// An expired token reported on Codex's ■ error line. /logout quits Codex, which
    /// asks to sign in when started again.
    private func expiredLogin(_ lines: [String]) -> AgentSignIn? {
        guard let line = lines.suffix(15).last(where: { l in
            l.trimmingCharacters(in: .whitespaces).hasPrefix("■") && l.lowercased().contains("sign in again")
        }) else { return nil }
        let message = line.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "■ ")))
        return AgentSignIn(message: message, command: "/logout")
    }
}

struct CodexTranscripts: TranscriptSource {
    /// The newest rollout whose first record (session_meta) names the folder in $cwd.
    static let findScript =
        #"for f in $(ls -t "$HOME"/.codex/sessions/*/*/*/rollout-*.jsonl 2>/dev/null | head -n 60); do head -c 4000 "$f" | grep -qF "\"cwd\":\"$cwd\"" && { echo "$f"; break; }; done"#

    func locateScript(session: TmuxSession) -> String {
        """
        cwd=\(shellQuoted(session.path))
        f=$(\(Self.findScript))
        [ -n "$f" ] || exit 0
        head -c 4000 "$f" | grep -oE '"id":"[^"]+"' | head -n 1 | cut -d'"' -f4
        echo
        echo "$f"
        """
    }

    /// /new starts a rollout in that day's folder: the newest begun since, in the same project.
    func newerScript(than path: String, since: Date) -> String? {
        let since = Int(since.timeIntervalSince1970) - 2
        return """
        cwd=$(head -c 4000 \(shellQuoted(path)) | grep -oE '"cwd":"[^"]*"' | head -n 1 | cut -d'"' -f4)
        [ -n "$cwd" ] || exit 0
        f=$(\(Self.findScript))
        [ -n "$f" ] && [ "$f" != \(shellQuoted(path)) ] || exit 0
        b=$(stat -c %Y "$f" 2>/dev/null || stat -f %B "$f" 2>/dev/null)
        case $b in ''|*[!0-9]*) exit 0 ;; esac
        [ "$b" -ge \(since) ] && echo "$f"
        true
        """
    }

    func makeParser() -> any TranscriptParser { CodexTranscriptParser() }

    /// Codex's built-in commands plus project and user skills.
    func commands(project: String, on host: Host) async -> [SlashCommand] {
        let script = #"""
        d() { sed -n 's/^description:[[:space:]]*//p' "$1" 2>/dev/null | head -n 1 | sed 's/^["'\'']//; s/["'\'']$//' | cut -c1-140; }
        for f in \#(shellQuoted(project))/.agents/skills/*/SKILL.md "$HOME"/.agents/skills/*/SKILL.md "$HOME"/.codex/skills/*/SKILL.md; do
          [ -f "$f" ] || continue
          printf '%s\t%s\n' "$(basename "$(dirname "$f")")" "$(d "$f")"
        done
        true
        """#
        let read = RemoteCommand(.script(script), timeout: 10, retry: .idempotent, parse: SlashCommand.parse)
        let raw = (try? await ConnectionPool.shared.run(read, on: host)) ?? []
        var seen: Set<String> = []
        let found = raw.filter { seen.insert($0.name).inserted }
        return Self.builtIns.filter { !seen.contains($0.name) } + found
    }

    nonisolated static let builtIns: [SlashCommand] = [
        ("clear", "Start a new conversation"),
        ("compact", "Summarize the conversation to free up context"),
        ("diff", "Show git diff of workspace changes"),
        ("exit", "Quit Codex"),
        ("init", "Write an AGENTS.md for this project"),
        ("logout", "Sign out of Codex"),
        ("mcp", "List configured MCP servers"),
        ("mention", "Attach a file to your prompt"),
        ("model", "Pick the model and reasoning effort"),
        ("new", "Start a new conversation"),
        ("permissions", "Change approval and sandbox mode"),
        ("plan", "Switch to plan mode"),
        ("quit", "Quit Codex"),
        ("resume", "Resume an earlier conversation"),
        ("review", "Review changes for issues"),
        ("skills", "List available skills"),
        ("status", "Show session configuration and token usage"),
    ].map { SlashCommand(name: $0.0, detail: $0.1) }

    /// A turn's reasoning effort: under its collaboration mode in newer rollouts, on the turn in older ones.
    static func effort(in turn: [String: Any]) -> String? {
        let mode = (turn["collaboration_mode"] as? [String: Any])?["settings"] as? [String: Any]
        return ((mode?["reasoning_effort"] as? String) ?? (turn["effort"] as? String))?.capitalized
    }

    /// The rollout's last token count: context fill and the plan's rate limits, which Codex
    /// records after each reply. Rejects ids that aren't plain letters, digits and dashes.
    func usage(conversation: String, on host: Host) async -> SessionUsage? {
        guard conversation.range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil else { return nil }
        let cmd = """
        f=$(ls "$HOME"/.codex/sessions/*/*/*/rollout-*-\(conversation).jsonl 2>/dev/null | head -n 1)
        [ -n "$f" ] || exit 0
        tail -c 400000 "$f" | grep '"type":"token_count"' | tail -n 1; echo @@
        tail -c 400000 "$f" | grep '"type":"turn_context"' | tail -n 1
        """
        let read = RemoteCommand(.script(cmd), timeout: 8, retry: .idempotent, parse: Self.usage(fromRollout:))
        return try? await ConnectionPool.shared.run(read, on: host)
    }

    /// The rollout's last token count and turn context, split by an `@@` line.
    static func usage(fromRollout out: String) -> SessionUsage? {
        let parts = out.components(separatedBy: "@@")
        func json(_ i: Int) -> [String: Any]? {
            guard parts.indices.contains(i) else { return nil }
            return (try? JSONSerialization.jsonObject(with: Data(parts[i].utf8)) as? [String: Any])?["payload"] as? [String: Any]
        }
        guard let count = json(0) else { return nil }
        let info = count["info"] as? [String: Any]
        let used = ((info?["last_token_usage"] as? [String: Any])?["input_tokens"] as? NSNumber)?.doubleValue
        let window = (info?["model_context_window"] as? NSNumber)?.doubleValue
        let context = used.flatMap { u in window.flatMap { $0 > 0 ? Int((u / $0 * 100).rounded()) : nil } }
        let rates = count["rate_limits"] as? [String: Any] ?? [:]
        let limits: [SessionUsage.Limit] = ["primary", "secondary"].compactMap { name in
            guard let r = rates[name] as? [String: Any], let p = (r["used_percent"] as? NSNumber)?.doubleValue else { return nil }
            let minutes = (r["window_minutes"] as? NSNumber)?.intValue ?? 0
            let key = minutes == 300 ? "five_hour" : minutes == 10080 ? "seven_day" : "\(minutes / 60)_hours"
            let reset = (r["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            return .init(key: key, percent: Int(p.rounded()), resetsAt: reset)
        }
        let turn = json(1)
        return SessionUsage(model: turn?["model"] as? String, effort: turn.flatMap(Self.effort),
                            contextPercent: context, limits: limits, onAPIKey: false)
    }
}

/// Parses Codex's rollout, where `response_item` records carry the conversation.
/// Items without an id get a UUID, since a counter would repeat across parsers.
final class CodexTranscriptParser: TranscriptParser {
    func ingest(_ line: Data, into c: TranscriptBuilder) {
        guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        c.lineDate((d["timestamp"] as? String).flatMap(HostScan.isoDate))
        if d["type"] as? String == "session_meta" || d["type"] as? String == "turn_context", let p = d["payload"] as? [String: Any] {
            if let cwd = p["cwd"] as? String { c.workingDirectory(cwd) }
            if d["type"] as? String == "turn_context" {
                let approval = p["approval_policy"] as? String
                let sandbox = (p["sandbox_policy"] as? [String: Any])?["type"] as? String
                let permissions = [approval.map { "Approvals: \($0)" }, sandbox.map { "Sandbox: \($0)" }].compactMap { $0 }.joined(separator: " · ")
                c.settings(model: p["model"] as? String, effort: CodexTranscripts.effort(in: p),
                           permissions: permissions.isEmpty ? nil : permissions)
            }
            return
        }
        if d["type"] as? String == "event_msg", let p = d["payload"] as? [String: Any], p["type"] as? String == "turn_aborted" {
            c.event("Interrupted", id: p["turn_id"] as? String ?? UUID().uuidString)
            return
        }
        guard d["type"] as? String == "response_item",
              let p = d["payload"] as? [String: Any], let type = p["type"] as? String else { return }
        let id = p["id"] as? String ?? UUID().uuidString
        switch type {
        case "message":
            let parts = p["content"] as? [[String: Any]] ?? []
            let text = parts.compactMap { $0["text"] as? String }
                .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let images = parts.compactMap(Self.image)
            guard !text.isEmpty || !images.isEmpty else { return }
            switch p["role"] as? String {
            case "user":
                guard !text.hasPrefix("<"), !text.hasPrefix("# AGENTS.md") else { return }
                c.user(text, images: images, id: id)
            case "assistant":
                c.assistant(text, id: id)
            default:
                break
            }
        case "custom_tool_call", "function_call":
            let name = p["name"] as? String ?? "tool"
            let input = p["input"] as? String ?? p["arguments"] as? String ?? ""
            let callID = p["call_id"] as? String ?? id
            if name == "update_plan", let plan = Self.plan(input) { c.plan(plan) }
            c.tool(Self.call(name: name, input: input, id: callID), id: id)
        case "custom_tool_call_output", "function_call_output":
            guard let callID = p["call_id"] as? String else { return }
            let output: String
            if let parts = p["output"] as? [[String: Any]] {
                output = parts.compactMap { $0["text"] as? String }.compactMap(Self.toolOutput).joined(separator: "\n")
                c.toolResult(of: callID, text: output, isError: false)
                c.toolImages(of: callID, parts.compactMap(Self.image))
            } else {
                output = p["output"] as? String ?? ""
                c.toolResult(of: callID, text: output, isError: false)
            }
        default:
            break
        }
    }

    /// The patch an `exec` script hands to `tools.apply_patch("…")`, unescaped.
    private static func patchArgument(_ script: String) -> String? {
        guard let m = script.firstMatch(of: #/tools\.apply_patch\(\s*("(?:[^"\\]|\\.)*")/#),
              let list = try? JSONSerialization.jsonObject(with: Data("[\(m.output.1)]".utf8)) as? [String] else { return nil }
        return list.first
    }

    /// What a tool printed, without the `exec` script's "Script completed / Wall time / Output:"
    /// header, and taken out of the JSON a script returns with `JSON.stringify`.
    private static func toolOutput(_ part: String) -> String? {
        if part.hasPrefix("Script completed\nWall time") { return nil }
        if part.hasPrefix("{"), let d = try? JSONSerialization.jsonObject(with: Data(part.utf8)) as? [String: Any],
           let out = d["output"] as? String {
            return out
        }
        return part
    }

    /// `update_plan`'s steps, as the plan strip shows them.
    private static func plan(_ arguments: String) -> [Todo]? {
        guard let d = try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any],
              let steps = d["plan"] as? [[String: Any]] else { return nil }
        return steps.enumerated().compactMap { i, step in
            guard let text = step["step"] as? String else { return nil }
            return Todo(id: i, content: text, active: nil,
                        status: Todo.Status(rawValue: step["status"] as? String ?? "") ?? .pending)
        }
    }

    /// Each hunk of an apply_patch as the old and new text, for the diff view: context
    /// lines in both, `-` lines in the old, `+` lines in the new. An added file is all new.
    private static func changes(in patch: String) -> [ToolCall.Change] {
        var out: [ToolCall.Change] = []
        var old: [Substring] = [], new: [Substring] = []
        func flush() {
            if !old.isEmpty || !new.isEmpty {
                out.append(.init(old: String(old.joined(separator: "\n").prefix(12_000)), new: String(new.joined(separator: "\n").prefix(12_000))))
            }
            old = []; new = []
        }
        for line in patch.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("***") || line.hasPrefix("@@") { flush(); continue }
            switch line.first {
            case "-": old.append(line.dropFirst())
            case "+": new.append(line.dropFirst())
            case " ": old.append(line.dropFirst()); new.append(line.dropFirst())
            default: break
            }
        }
        flush()
        return Array(out.prefix(20))
    }

    /// An `input_image` part's bytes, from its data URL.
    private static func image(_ part: [String: Any]) -> Data? {
        guard part["type"] as? String == "input_image", let url = part["image_url"] as? String,
              let comma = url.firstIndex(of: ","), url.hasPrefix("data:") else { return nil }
        return TranscriptImage.data(base64: String(url[url.index(after: comma)...]))
    }

    /// Codex runs commands through `exec` (or calls other tools from an `exec` script)
    /// and edits files with `apply_patch`.
    private static func call(name: String, input: String, id: String) -> ToolCall {
        switch name {
        case "exec" where input.contains("tools.write_stdin"), "write_stdin":
            return ToolCall(id: id, name: "write_stdin", category: .command, summary: "Send input to a running command", detail: String(input.prefix(4000)))
        case "exec" where input.contains("tools.apply_patch("):
            return call(name: "apply_patch", input: patchArgument(input) ?? input, id: id)
        case "exec" where input.firstMatch(of: #/"?cmd"?\s*:\s*"/#) == nil:
            let tool = input.firstMatch(of: #/tools\.(\w+)/#).map { String($0.output.1) } ?? "script"
            if tool.hasPrefix("web") {
                return ToolCall(id: id, name: tool, category: .web, summary: "Search the web", detail: String(input.prefix(4000)))
            }
            return ToolCall(id: id, name: tool, category: ToolCall.asksYou(tool) ? .question : .other,
                            summary: tool == "script" ? "Run a script" : tool, detail: String(input.prefix(4000)))
        case "exec", "shell", "exec_command":
            let cmd = input.firstMatch(of: #/"?cmd"?\s*:\s*"((?:[^"\\]|\\.)*)"/#).map { String($0.output.1) }
                ?? (try? JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
                    .flatMap { ($0["command"] as? [String])?.joined(separator: " ") ?? $0["cmd"] as? String }
                ?? input
            let first = cmd.split(separator: "\n").first.map(String.init) ?? cmd
            return ToolCall(id: id, name: name, category: .command, summary: first, detail: String(cmd.prefix(4000)))
        case "apply_patch":
            let patch = (try? JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])?["input"] as? String ?? input
            let files = patch.matches(of: #/\*\*\* (?:Update|Add|Delete) File: (.+)/#).map { ($0.output.1 as NSString).lastPathComponent }
            return ToolCall(id: id, name: name, category: .edit,
                            summary: files.isEmpty ? "Edit files" : "Edit \(files.joined(separator: ", "))",
                            detail: String(patch.prefix(4000)), edits: changes(in: patch))
        case "update_plan":
            return ToolCall(id: id, name: name, category: .plan, summary: "Update the plan", detail: "")
        default:
            return ToolCall(id: id, name: name, category: ToolCall.asksYou(name) ? .question : .other, summary: name, detail: String(input.prefix(4000)))
        }
    }
}
