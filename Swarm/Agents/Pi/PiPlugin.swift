import Foundation

/// Pi: a node process titled `pi` (tmux sees `node`), so runs are found by process.
/// Pi's conversation is the newest session file in ~/.pi/agent/sessions/<folder>/.
struct PiPlugin: AgentPlugin {
    let kind = AgentKind("pi")
    let name = "Pi"
    let shortName = "Pi"
    let command = "pi"
    func command(named name: String) -> String { "pi -n \(shellQuoted(name))" }
    func resumeCommand(conversation id: String) -> String? { "pi --session \(shellQuoted(id))" }
    let mark = AgentMark.symbol("pi")
    var transcripts: (any TranscriptSource)? { PiTranscripts() }

    func matches(process: String) -> Bool { process == "pi" }

    var scanScript: String? {
        #"""
        for pid in $(procs pid=,args= | awk '$2 == "pi" { print $1 }'); do
          tm=$(pane_of "$pid"); [ -n "$tm" ] || continue
          cwd=$(cwd_of "$pid")
          f=$(ls -t "$HOME/.pi/agent/sessions/$(\#(PiTranscripts.folderName("\"$cwd\"")))"/*.jsonl 2>/dev/null | head -n 1)
          id=""; last=""; provider=""
          if [ -n "$f" ]; then
            id=$(basename "$f" .jsonl); id=${id##*_}
            last=$(tail -n 1 "$f" | grep -oE '"timestamp":"[^"]+"' | head -n 1 | cut -d'"' -f4)
            provider=$(grep '"type":"model_change"' "$f" | tail -n 1 | grep -oE '"provider":"[^"]*"' | cut -d'"' -f4)
          fi
          printf '@A~|~pi~|~%s~|~%s~|~~|~%s~|~%s~|~~|~~|~%s~|~~|~%s\n' "$pid" "$(ppid_of "$pid")" "$id" "$tm" "$last" "$provider"
        done
        """#
    }

    func read(screen lines: [String]) -> AgentScreen {
        let output = Self.output(of: lines)
        // Pi prints its reply last, under its thinking, and a reply can be one word.
        let said = output.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !Self.isTiming($0) }
        var screen = AgentScreen(headline: said.last { !ScreenText.isChrome($0) })
        screen.working = lines.contains { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.lowercased().contains("esc to interrupt") || t.contains("Working...")
                || (t.hasPrefix("──") && t.contains("Working"))
        }
        screen.signIn = setupNeeded(lines)
        if let footer = lines.suffix(4).last(where: { $0.contains(" • ") }),
           let m = footer.firstMatch(of: #/\(([^)]+)\)\s+(\S+)\s+•\s+(\w+)\s*$/#) {
            screen.model = String(m.output.2)
            screen.effort = String(m.output.3).capitalized
        }
        return screen
    }

    /// What Pi printed, without the status rule, input box and footer below it.
    static func output(of lines: [String]) -> [String] {
        let tail = max(lines.count - 10, 0)
        guard let first = lines.indices.dropFirst(tail).first(where: {
            lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("──")
        }) else { return lines }
        return Array(lines[..<first])
    }

    /// A timing line such as "Elapsed 49.1s".
    private static func isTiming(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).range(of: #"^(Elapsed|Took) [0-9.]+m?s$"#, options: .regularExpression) != nil
    }

    /// Pi can't reach its model, reported on an error line. A provider needs /login;
    /// a local model must be loaded on its host.
    private func setupNeeded(_ lines: [String]) -> AgentSignIn? {
        guard let line = lines.suffix(15).last(where: { l in
            let t = l.trimmingCharacters(in: .whitespaces).lowercased()
            return t.hasPrefix("error:") && (t.contains("no models loaded") || t.contains("api key") || t.contains("/login"))
        }) else { return nil }
        let local = line.lowercased().contains("no models loaded")
        return AgentSignIn(message: line.trimmingCharacters(in: .whitespaces), command: local ? nil : "/login")
    }
}

struct PiTranscripts: TranscriptSource {
    /// Shift-Tab cycles the thinking level and Ctrl-P the model; /thinking and /model only open pickers.
    var effortCycleKey: String? { "BTab" }
    var nextModelKey: String? { "C-p" }
    var effortLevels: [String] { ["off", "minimal", "low", "medium", "high", "xhigh", "max"] }

    /// Shell for Pi's directory name for a folder: /Users/you/app becomes --Users-you-app--.
    static func folderName(_ shellFolder: String) -> String {
        #"printf -- '--%s--' "$(printf '%s' \#(shellFolder) | sed 's|^/||; s|/|-|g')""#
    }

    func locateScript(session: TmuxSession) -> String {
        """
        f=$(ls -t "$HOME/.pi/agent/sessions/$(\(Self.folderName(shellQuoted(session.path))))"/*.jsonl 2>/dev/null | head -n 1)
        [ -n "$f" ] || exit 0
        id=$(basename "$f" .jsonl); echo "${id##*_}"
        echo
        echo "$f"
        """
    }

    /// /new starts a file in the same project folder: the newest one begun since.
    func newerScript(than path: String, since: Date) -> String? {
        let dir = (path as NSString).deletingLastPathComponent
        let since = Int(since.timeIntervalSince1970) - 2
        return """
        n=$(ls -t \(shellQuoted(dir))/*.jsonl 2>/dev/null | head -n 1)
        [ -n "$n" ] && [ "$n" != \(shellQuoted(path)) ] || exit 0
        b=$(stat -c %Y "$n" 2>/dev/null || stat -f %B "$n" 2>/dev/null)
        case $b in ''|*[!0-9]*) exit 0 ;; esac
        [ "$b" -ge \(since) ] && echo "$n"
        true
        """
    }

    func makeParser() -> any TranscriptParser { PiTranscriptParser() }

    /// How full the context is after the last reply, as Pi's footer counts it: the reply's
    /// input, output and cache tokens over the model's context window in models.json. Pi has
    /// no plan limits, so the usage ring shows the context. Rejects ids that aren't plain
    /// letters, digits and dashes.
    func usage(conversation: String, on host: Host) async -> SessionUsage? {
        guard conversation.range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil else { return nil }
        let cmd = """
        f=$(ls "$HOME"/.pi/agent/sessions/*/*_\(conversation).jsonl 2>/dev/null | head -n 1)
        [ -n "$f" ] || exit 0
        tail -c 400000 "$f" | grep '"role":"assistant"' | tail -n 1; echo @@
        cat "$HOME/.pi/agent/models.json" 2>/dev/null
        """
        let read = RemoteCommand(.script(cmd), timeout: 8, retry: .idempotent, parse: Self.usage(fromSession:))
        return try? await ConnectionPool.shared.run(read, on: host)
    }

    /// The session's last assistant line and Pi's models.json, split by an `@@` line.
    static func usage(fromSession out: String) -> SessionUsage? {
        let parts = out.components(separatedBy: "\n@@\n")
        func json(_ i: Int) -> [String: Any]? {
            guard parts.indices.contains(i) else { return nil }
            return try? JSONSerialization.jsonObject(with: Data(parts[i].utf8)) as? [String: Any]
        }
        guard let m = json(0)?["message"] as? [String: Any] else { return nil }
        let model = m["model"] as? String
        let tokens = (m["usage"] as? [String: Any]).map { u in
            ["input", "output", "cacheRead", "cacheWrite"].reduce(0.0) { $0 + ((u[$1] as? NSNumber)?.doubleValue ?? 0) }
        }
        let provider = ((json(1)?["providers"] as? [String: Any])?[m["provider"] as? String ?? ""]) as? [String: Any]
        let entry = (provider?["models"] as? [[String: Any]])?.first { $0["id"] as? String == model }
        let window = (entry?["contextWindow"] as? NSNumber)?.doubleValue
        let context = tokens.flatMap { t in window.flatMap { $0 > 0 ? min(Int((t / $0 * 100).rounded()), 100) : nil } }
        return SessionUsage(model: model, effort: (m["thinkingLevel"] as? String)?.capitalized,
                            contextPercent: context, limits: [], onAPIKey: false)
    }

    /// Pi's built-in slash commands plus skills and prompt templates on the host.
    func commands(project: String, on host: Host) async -> [SlashCommand] {
        let script = #"""
        d() { sed -n 's/^description:[[:space:]]*//p' "$1" 2>/dev/null | head -n 1 | sed 's/^["'\'']//; s/["'\'']$//' | cut -c1-140; }
        for f in \#(shellQuoted(project))/.agents/skills/*/SKILL.md "$HOME"/.agents/skills/*/SKILL.md "$HOME"/.pi/agent/skills/*/SKILL.md; do
          [ -f "$f" ] || continue
          printf 'skill:%s\t%s\n' "$(basename "$(dirname "$f")")" "$(d "$f")"
        done
        for f in "$HOME"/.pi/agent/prompts/*.md; do
          [ -f "$f" ] || continue
          printf '%s\t%s\n' "$(basename "$f" .md)" "$(d "$f")"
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
        ("changelog", "Show changelog entries"),
        ("clone", "Duplicate the current session"),
        ("compact", "Compact the session context"),
        ("copy", "Copy last agent message to clipboard"),
        ("export", "Export session to HTML or JSONL"),
        ("fork", "Fork from a previous user message"),
        ("hotkeys", "Show keyboard shortcuts"),
        ("import", "Import a JSONL session"),
        ("login", "Configure provider authentication"),
        ("logout", "Remove provider authentication"),
        ("model", "Select model"),
        ("name", "Set session display name"),
        ("new", "Start a new session"),
        ("quit", "Quit Pi"),
        ("reload", "Reload extensions, skills, prompts, and themes"),
        ("resume", "Resume another session"),
        ("scoped-models", "Configure models for Ctrl+P cycling"),
        ("session", "Show session info and stats"),
        ("settings", "Open settings menu"),
        ("share", "Share session"),
        ("thinking", "Set thinking level"),
        ("tree", "Navigate session tree"),
        ("trust", "Save project trust decision"),
    ].map { SlashCommand(name: $0.0, detail: $0.1) }
}

/// Parses Pi's session file: `message` records with a role and content blocks.
final class PiTranscriptParser: TranscriptParser {
    func ingest(_ line: Data, into c: TranscriptBuilder) {
        guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        c.lineDate((d["timestamp"] as? String).flatMap(HostScan.isoDate))
        switch d["type"] as? String {
        case "session":
            if let cwd = d["cwd"] as? String { c.workingDirectory(cwd) }
            return
        case "model_change":
            c.settings(model: d["modelId"] as? String, effort: nil, permissions: nil)
            return
        case "thinking_level_change":
            c.settings(model: nil, effort: (d["thinkingLevel"] as? String)?.capitalized, permissions: nil)
            return
        default:
            break
        }
        guard d["type"] as? String == "message",
              let m = d["message"] as? [String: Any], let role = m["role"] as? String else { return }
        let id = d["id"] as? String ?? UUID().uuidString
        let blocks = m["content"] as? [[String: Any]] ?? []
        func texts() -> String {
            blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
                .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        switch role {
        case "user":
            let text = texts()
            let images = blocks.compactMap(Self.image)
            guard !text.isEmpty || !images.isEmpty else { return }
            c.user(text, images: images, id: id)
        case "assistant":
            for (i, block) in blocks.enumerated() {
                let bid = "\(id)-\(i)"
                switch block["type"] as? String {
                case "thinking":
                    guard let t = (block["thinking"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { continue }
                    c.thinking(t, id: bid)
                case "text":
                    guard let raw = block["text"] as? String else { continue }
                    let t = Self.withoutLeakedName(raw, before: blocks[(i + 1)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !t.isEmpty else { continue }
                    c.assistant(t, id: bid)
                case "toolCall":
                    c.tool(Self.call(block), id: bid)
                default:
                    break
                }
            }
        case "toolResult":
            guard let call = m["toolCallId"] as? String else { return }
            c.toolResult(of: call, text: texts(), isError: m["isError"] as? Bool ?? false)
            c.toolImages(of: call, blocks.compactMap(Self.image))
        default:
            break
        }
    }

    /// Some local models' servers put the name of the tool about to run into the reply too:
    /// a text block of just `bash`, or `bash` glued to the end of a sentence, right before the
    /// `bash` call. That name comes off; a sentence that ends in it after a space keeps it.
    static func withoutLeakedName(_ text: String, before rest: ArraySlice<[String: Any]>) -> String {
        guard let next = rest.first(where: { $0["type"] as? String != "thinking" }),
              next["type"] as? String == "toolCall", let name = next["name"] as? String, !name.isEmpty else { return text }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasSuffix(name) else { return text }
        let head = t.dropLast(name.count)
        guard head.last.map({ !$0.isWhitespace }) ?? true else { return text }
        return String(head)
    }

    /// An image block's bytes: `{type: image, data, mimeType}`.
    private static func image(_ block: [String: Any]) -> Data? {
        guard block["type"] as? String == "image", let base64 = block["data"] as? String else { return nil }
        return TranscriptImage.data(base64: base64)
    }

    private static func call(_ block: [String: Any]) -> ToolCall {
        let name = block["name"] as? String ?? "tool"
        let args = block["arguments"] as? [String: Any] ?? [:]
        let id = block["id"] as? String ?? UUID().uuidString
        let path = args["path"] as? String
        let file = path.map { ($0 as NSString).lastPathComponent } ?? ""
        func cut(_ s: String) -> String { String(s.prefix(12_000)) }
        switch name {
        case "bash", "ssh_bash":
            let cmd = args["command"] as? String ?? ""
            let first = cmd.split(separator: "\n").first.map(String.init) ?? cmd
            return ToolCall(id: id, name: name, category: .command, summary: first, detail: String(cmd.prefix(4000)))
        case "read":
            return ToolCall(id: id, name: name, category: .read, summary: "Read \(file)", detail: path ?? "")
        case "edit":
            let edits = (args["edits"] as? [[String: Any]] ?? []).prefix(20).compactMap { e -> ToolCall.Change? in
                guard let old = e["oldText"] as? String, let new = e["newText"] as? String else { return nil }
                return .init(old: cut(old), new: cut(new))
            }
            return ToolCall(id: id, name: name, category: .edit, summary: "Edit \(file)", detail: path ?? "", edits: edits)
        case "write":
            let content = args["content"] as? String ?? ""
            return ToolCall(id: id, name: name, category: .edit, summary: "Write \(file)", detail: path ?? "",
                            edits: [.init(old: "", new: cut(content))])
        case "grep":
            let pattern = args["pattern"] as? String ?? ""
            return ToolCall(id: id, name: name, category: .search, summary: "Search for \(pattern)", detail: path ?? "")
        case "find":
            let pattern = args["pattern"] as? String ?? ""
            return ToolCall(id: id, name: name, category: .search, summary: "Find \(pattern)", detail: path ?? "")
        case "ls":
            let folder = path.map { ($0 as NSString).lastPathComponent } ?? "."
            return ToolCall(id: id, name: name, category: .read, summary: "List \(folder)", detail: path ?? "")
        default:
            return ToolCall(id: id, name: name, category: ToolCall.asksYou(name) ? .question : .other, summary: name, detail: path ?? "")
        }
    }
}
