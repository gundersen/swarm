import Foundation

/// Pi: a node process titled `pi` (tmux sees `node`), so runs are found by process.
/// Pi's conversation is the newest session file in ~/.pi/agent/sessions/<folder>/.
struct PiPlugin: AgentPlugin {
    let kind = AgentKind("pi")
    let name = "Pi"
    let shortName = "Pi"
    let command = "pi"
    func resumeCommand(conversation: String) -> String? { "pi --session \(shellQuoted(conversation))" }
    let mark = AgentMark.symbol("pi")
    var transcripts: (any TranscriptSource)? { PiTranscripts() }

    func matches(process: String) -> Bool { process == "pi" }

    var scanScript: String? {
        #"""
        for pid in $(procs pid=,args= | awk '$2 == "pi" { print $1 }'); do
          tm=$(pane_of "$pid"); [ -n "$tm" ] || continue
          cwd=$(cwd_of "$pid")
          f=$(ls -t "$HOME/.pi/agent/sessions/$(\#(PiTranscripts.folderName("\"$cwd\"")))"/*.jsonl 2>/dev/null | head -n 1)
          id=""; last=""
          if [ -n "$f" ]; then
            id=$(basename "$f" .jsonl); id=${id##*_}
            last=$(tail -n 1 "$f" | grep -oE '"timestamp":"[^"]+"' | head -n 1 | cut -d'"' -f4)
          fi
          printf '@A~|~pi~|~%s~|~%s~|~~|~%s~|~%s~|~~|~~|~%s\n' "$pid" "$(ppid_of "$pid")" "$id" "$tm" "$last"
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
                case "text":
                    guard let t = (block["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { continue }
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
        default:
            return ToolCall(id: id, name: name, category: ToolCall.asksYou(name) ? .question : .other, summary: name, detail: path ?? "")
        }
    }
}
