import Foundation

/// Parses Claude Code's JSONL transcript: user and assistant messages with content
/// blocks, plus titles, queued messages and compact summaries.
final class ClaudeTranscriptParser: TranscriptParser {
    /// Tool calls sent to the background, by tool use id, until their result names the task.
    private var startingTasks: [String: BackgroundTask.Update] = [:]
    /// When the line being read was written.
    private var lineDate: Date?
    /// The slash command just run, whose instructions Claude Code adds next as a hidden message.
    private var lastCommand: String?
    /// Reports already shown: a message from another session is recorded twice, queued and
    /// then delivered, and showed twice.
    private var reported: Set<String> = []
    /// After a compaction Claude Code lists every task it holds, one task_status line each,
    /// and writes no notification for a task that ended in the part it dropped.
    private enum TaskListing { case idle, awaiting(Date?), reading(Set<String>, Date?) }
    private var listing = TaskListing.idle

    /// A message sent while Claude works is recorded as a queued_command attachment
    /// when taken up, not as a user message.
    func ingest(_ line: Data, into c: TranscriptBuilder) {
        guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = d["type"] as? String else { return }
        let uuid = d["uuid"] as? String ?? UUID().uuidString
        lineDate = (d["timestamp"] as? String).flatMap(HostScan.isoDate)
        c.lineDate(lineDate)
        if let cwd = d["cwd"] as? String, !cwd.isEmpty { c.workingDirectory(cwd) }
        if type == "ai-title", let t = d["aiTitle"] as? String { c.title(t); return }
        let mainThread = (d["isSidechain"] as? Bool) != true
        let attachment = type == "attachment" && mainThread ? d["attachment"] as? [String: Any] : nil
        let taskStatus = attachment?["type"] as? String == "task_status"
        noteTaskListing(type: type, subtype: d["subtype"] as? String, mainThread: mainThread,
                        taskID: taskStatus ? attachment?["taskId"] as? String : nil, taskStatus: taskStatus, into: c)
        if taskStatus, let att = attachment, let taskID = att["taskId"] as? String {
            c.backgroundTask(taskID, BackgroundTask.Update(
                kind: Self.taskKind(att["taskType"] as? String), title: att["description"] as? String,
                status: Self.taskStatus(att["status"] as? String), outputFile: att["outputFilePath"] as? String, at: lineDate))
            return
        }
        if type == "attachment", (d["isSidechain"] as? Bool) != true,
           let att = d["attachment"] as? [String: Any], att["type"] as? String == "queued_command" {
            if let prompt = att["prompt"] as? String {
                user(prompt, images: [], id: uuid, into: c)
            } else if let blocks = att["prompt"] as? [[String: Any]] {
                userBlocks(blocks, id: uuid, into: c)
            } else if let peer = att["prompt"] as? [String: Any] {
                peerMessage(peer, id: uuid, into: c)
            }
            return
        }
        guard type == "user" || type == "assistant",
              (d["isSidechain"] as? Bool) != true,
              let message = d["message"] as? [String: Any] else { return }
        let content = message["content"]
        let isMeta = (d["isMeta"] as? Bool) == true
        // A command's instructions come in the very next user record, or not at all.
        let command = lastCommand
        if type == "user" { lastCommand = nil }

        if type == "user", isMeta, let command {
            let text = (content as? String)
                ?? (content as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
            if !text.isEmpty, !text.hasPrefix("Base directory for this skill:"), !text.hasPrefix("<") {
                c.skill(command, text.trimmingCharacters(in: .whitespacesAndNewlines), id: uuid)
                return
            }
        }
        if type == "user", (d["isCompactSummary"] as? Bool) == true {
            var text = (content as? String)
                ?? (content as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
            text = Self.removingReminders(text).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("This session is being continued"), let cut = text.range(of: "\n") {
                text = String(text[cut.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            c.summary(text, id: uuid)
            return
        }

        if type == "user" {
            if let text = content as? String {
                user(text, images: [], id: uuid, meta: isMeta, into: c)
            } else if let blocks = content as? [[String: Any]] {
                userBlocks(blocks, id: uuid, meta: isMeta, into: c)
            }
            return
        }

        guard let blocks = content as? [[String: Any]] else { return }
        for (i, block) in blocks.enumerated() {
            let id = "\(uuid)-\(i)"
            switch block["type"] as? String {
            case "text":
                if let t = (block["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                    c.assistant(t, id: id)
                }
            case "thinking":
                // Claude records some thoughts as a summary, most as a signature alone.
                if let t = (block["thinking"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                    c.thinking(t, id: id)
                }
            case "tool_use":
                let call = Self.toolCall(block)
                let input = block["input"] as? [String: Any] ?? [:]
                if call.name == "TodoWrite", let list = input["todos"] as? [[String: Any]] {
                    c.plan(list.enumerated().compactMap { i, t in
                        guard let content = t["content"] as? String else { return nil }
                        return Todo(id: i, content: content, active: t["activeForm"] as? String,
                                    status: Todo.Status(rawValue: t["status"] as? String ?? "") ?? .pending)
                    })
                }
                noteBackgroundStart(call, input: input, id: block["id"] as? String, into: c)
                c.tool(call, id: id)
            default:
                break
            }
        }
    }

    /// A subagent's report handed back while Claude worked, without the harness framing.
    private func peerMessage(_ peer: [String: Any], id: String, into c: TranscriptBuilder) {
        if let report = peer["handbackReportText"] as? String, !report.isEmpty {
            let text = report.trimmingCharacters(in: .whitespacesAndNewlines)
            if reported.insert(text).inserted { c.report(text, from: nil, id: id) }
        } else if let body = peer["body"] as? String, let report = Self.cleanReport(body[...]),
                  reported.insert(report).inserted {
            c.report(report, from: nil, id: id)
        }
    }

    /// A user message as content blocks: text, pasted images, and tool results.
    private func userBlocks(_ blocks: [[String: Any]], id: String, meta: Bool = false, into c: TranscriptBuilder) {
        var texts: [String] = []
        var images: [Data] = []
        for block in blocks {
            switch block["type"] as? String {
            case "tool_result":
                readToolResult(block, into: c)
            case "text":
                if let t = block["text"] as? String { texts.append(t) }
            case "image":
                if let data = Self.imageData(block) { images.append(data) }
            default: break
            }
        }
        guard !texts.isEmpty || !images.isEmpty else { return }
        let text = images.isEmpty ? texts.joined(separator: "\n") : Self.removingImageMarkers(texts.joined(separator: "\n"))
        user(text, images: images, id: id, meta: meta, into: c)
    }

    /// The bytes of a base64 image block.
    private static func imageData(_ block: [String: Any]) -> Data? {
        guard let source = block["source"] as? [String: Any], source["type"] as? String == "base64",
              let base64 = source["data"] as? String else { return nil }
        return TranscriptImage.data(base64: base64)
    }

    /// Drops the `[Image #3]` placeholders Claude Code types where an image was pasted.
    private static func removingImageMarkers(_ s: String) -> String {
        blankLines.replacing(in: imageMarker.replacing(in: s), with: "\n\n")
    }

    // MARK: - Background tasks

    /// Follows the task list after a compaction: from the boundary, through the run of
    /// task_status lines, to the first line after them, which sends the list.
    private func noteTaskListing(type: String, subtype: String?, mainThread: Bool, taskID: String?,
                                 taskStatus: Bool, into c: TranscriptBuilder) {
        switch (listing, taskStatus) {
        case (.reading(let ids, let at), false):
            c.taskList(ids, at: at)
            listing = .idle
        case (.reading(var ids, let at), true):
            if let taskID { ids.insert(taskID) }
            listing = .reading(ids, at)
        case (.awaiting(let at), true):
            listing = .reading(taskID.map { [$0] } ?? [], at)
        case (.awaiting, false) where type == "assistant":
            // Claude went on without listing any: no list to go by.
            listing = .idle
        default:
            break
        }
        if type == "system", subtype == "compact_boundary", mainThread { listing = .awaiting(lineDate) }
    }

    /// A call that runs in the background: remembered until its result names the task.
    /// Stopping one marks it stopped.
    private func noteBackgroundStart(_ call: ToolCall, input: [String: Any], id: String?, into c: TranscriptBuilder) {
        if ["KillShell", "TaskStop", "KillBash"].contains(call.name),
           let taskID = (input["shell_id"] ?? input["task_id"] ?? input["id"]) as? String {
            c.backgroundTask(taskID, BackgroundTask.Update(status: .stopped, at: lineDate))
            return
        }
        guard let id, (input["run_in_background"] as? Bool) == true || call.name == "Monitor" else { return }
        let kind: BackgroundTask.Kind = switch call.name {
        case "Bash": .shell
        case "Agent", "Task": .agent
        case "Monitor": .monitor
        default: .other
        }
        let title = (input["description"] as? String) ?? Self.firstLine(call.detail)
        startingTasks[id] = BackgroundTask.Update(kind: kind, title: title, status: .running, at: lineDate)
    }

    /// The tasks a `<task-notification>` reports on, finished or otherwise.
    private func noteTaskNotifications(in raw: String, into c: TranscriptBuilder) {
        guard raw.contains("<task-notification") else { return }
        for note in Self.tags("task-notification", in: raw) {
            guard let taskID = Self.tag("task-id", in: note) else { continue }
            c.backgroundTask(taskID, BackgroundTask.Update(
                status: Self.taskStatus(Self.tag("status", in: note)) ?? .completed,
                outputFile: Self.tag("output-file", in: note), at: lineDate))
        }
    }

    private static func taskKind(_ type: String?) -> BackgroundTask.Kind? { type.flatMap(BackgroundTask.kind(named:)) }

    private static func taskStatus(_ status: String?) -> BackgroundTask.Status? { status.flatMap(BackgroundTask.status(named:)) }

    /// Patterns compiled once, since each line of a transcript runs some of them.
    private static let imageMarker = NSRegularExpression.fixed(#"\[Image #\d+\]"#)
    private static let blankLines = NSRegularExpression.fixed(#"\n{3,}"#)
    private static let taskID = NSRegularExpression.fixed(#"(?:background with ID|agentId|task_id|taskId|ID)[:=]\s*([A-Za-z0-9_-]+)"#)
    private static let outputFile = NSRegularExpression.fixed(#"written to:\s*(\S+?)\.?(?:\s|$)"#)
    private static let reminder = NSRegularExpression.fixed(#"<system-reminder[^>]*>[\s\S]*?(</system-reminder[^>]*>|\z)"#)
    private static let agentMessage = NSRegularExpression.fixed(#"<agent-message[^>]*>([\s\S]*?)(</agent-message>|\z)"#)
    private static let sessionMessage = NSRegularExpression.fixed(#"<cross-session-message([^>]*)>([\s\S]*?)(</cross-session-message>|\z)"#)
    private static let fromName = NSRegularExpression.fixed(#"from-name="([^"]*)""#)

    /// A user message, or something Claude Code records as one: a skill, a task report,
    /// a slash command, an interruption. Drops image size notes and local command output.
    /// A `meta` record is Claude Code's own note ("Your response above was cut off"), never
    /// the user's words, so only what it carries is kept.
    private func user(_ raw: String, images: [Data], id: String, meta: Bool = false, into c: TranscriptBuilder) {
        noteTaskNotifications(in: raw, into: c)
        for (n, report) in Self.agentReports(in: raw).enumerated() where reported.insert(report).inserted {
            c.report(report, from: nil, id: "\(id)-report-\(n)")
        }
        for (n, message) in Self.sessionMessages(in: raw).enumerated() where reported.insert(message.text).inserted {
            c.report(message.text, from: message.from, id: "\(id)-message-\(n)")
        }
        if raw.contains("<system-reminder") {
            for (n, note) in Self.tags("task-notification", in: raw).enumerated() {
                c.event(Self.taskSummary(note), id: "\(id)-task-\(n)")
            }
        }
        let text = Self.removingAgentMessages(Self.removingReminders(raw)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            if !images.isEmpty { c.user("", images: images, id: id) }
            return
        }
        if text.hasPrefix("Base directory for this skill:") {
            let firstLine = text.prefix { $0 != "\n" }
            let dir = firstLine.dropFirst("Base directory for this skill:".count).trimmingCharacters(in: .whitespaces)
            let body = text.dropFirst(firstLine.count).trimmingCharacters(in: .whitespacesAndNewlines)
            c.skill((dir as NSString).lastPathComponent, body, id: id)
        } else if text.hasPrefix("<task-notification") {
            c.event(Self.taskSummary(text), id: id)
        } else if text.hasPrefix("<command-name>") || text.hasPrefix("<command-message>") {
            let name = Self.tag("command-name", in: text) ?? "Command"
            lastCommand = name
            let args = Self.tag("command-args", in: text).map(Self.firstLine)?.trimmingCharacters(in: .whitespaces) ?? ""
            c.event(args.isEmpty ? name : "\(name) · \(args.count > 90 ? String(args.prefix(90)) + "…" : args)", id: id)
        } else if text.hasPrefix("[Request interrupted") {
            c.event("Interrupted", id: id)
        } else if text.hasPrefix("[Image: original") || text.hasPrefix("[Image: source") {
            if text.hasPrefix("[Image: source: "), text.hasSuffix("]") {
                c.imageSource(String(text.dropFirst("[Image: source: ".count).dropLast()))
            }
        } else if text.hasPrefix("<"), !text.hasPrefix("<pasted_content") {
            if !images.isEmpty { c.user("", images: images, id: id) }
        } else if meta {
            if !images.isEmpty { c.user("", images: images, id: id) }
        } else {
            c.user(text, images: images, id: id)
        }
    }

    private func readToolResult(_ block: [String: Any], into c: TranscriptBuilder) {
        let toolID = block["tool_use_id"] as? String ?? UUID().uuidString
        var text = ""
        if let s = block["content"] as? String { text = s }
        else if let parts = block["content"] as? [[String: Any]] {
            text = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        if var start = startingTasks.removeValue(forKey: toolID),
           let taskID = Self.taskID.firstGroup(in: text) {
            start.outputFile = Self.outputFile.firstGroup(in: text)
            c.backgroundTask(taskID, start)
        }
        c.toolResult(of: toolID, text: text, isError: block["is_error"] as? Bool ?? false)
        if let parts = block["content"] as? [[String: Any]] {
            let images = parts.compactMap { $0["type"] as? String == "image" ? Self.imageData($0) : nil }
            c.toolImages(of: toolID, images)
        }
    }

    private static func category(_ name: String) -> ToolCall.Category {
        switch name {
        case "Bash", "BashOutput", "KillShell": .command
        case "Read": .read
        case "Edit", "MultiEdit", "Write", "NotebookEdit": .edit
        case "Grep", "Glob": .search
        case "WebFetch", "WebSearch": .web
        case "Task", "Agent": .agent
        case "TodoWrite": .plan
        default: ToolCall.asksYou(name) ? .question : .other
        }
    }

    private static func toolCall(_ block: [String: Any]) -> ToolCall {
        let name = block["name"] as? String ?? "Tool"
        let input = block["input"] as? [String: Any] ?? [:]
        func str(_ k: String) -> String? { (input[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func base(_ p: String?) -> String { p.map { ($0 as NSString).lastPathComponent } ?? "" }
        let summary: String
        var detail = str("command") ?? str("file_path") ?? str("pattern") ?? str("url") ?? str("query") ?? str("prompt") ?? ""
        switch name {
        case "Bash": summary = str("description") ?? firstLine(str("command") ?? "Run a command")
        case "Read": summary = "Read \(base(str("file_path")))"
        case "Edit", "MultiEdit": summary = "Edit \(base(str("file_path")))"
        case "Write": summary = "Write \(base(str("file_path")))"
        case "Grep": summary = "Search for \(str("pattern") ?? "")"
        case "Glob": summary = "Find \(str("pattern") ?? "files")"
        case "WebFetch": summary = "Open \(URL(string: str("url") ?? "")?.host ?? "page")"
        case "WebSearch": summary = "Search the web for \(str("query") ?? "")"
        case "Task", "Agent": summary = str("description") ?? "Run an agent"
        case "TodoWrite": summary = "Update the plan"; detail = ""
        case "Skill": summary = "Use /\(str("skill") ?? "skill")"; detail = str("args") ?? ""
        case "ScheduleWakeup": summary = str("reason") ?? "Schedule the next check"
        default: summary = name
        }
        var edits: [ToolCall.Change] = []
        func cut(_ s: String) -> String { String(s.prefix(12_000)) }
        switch name {
        case "Edit":
            if let old = input["old_string"] as? String, let new = input["new_string"] as? String {
                edits = [.init(old: cut(old), new: cut(new))]
            }
        case "MultiEdit":
            edits = (input["edits"] as? [[String: Any]] ?? []).prefix(20).compactMap { e in
                guard let old = e["old_string"] as? String, let new = e["new_string"] as? String else { return nil }
                return .init(old: cut(old), new: cut(new))
            }
        case "Write":
            if let content = input["content"] as? String { edits = [.init(old: "", new: cut(content))] }
        default: break
        }
        let prose = name == "Skill" || (str("prompt") != nil && str("command") == nil && str("file_path") == nil)
        var call = ToolCall(id: block["id"] as? String ?? UUID().uuidString, name: name, category: category(name),
                            summary: summary, detail: String(detail.prefix(4000)), edits: edits)
        call.detailIsProse = prose
        call.resultIsProse = name == "Task" || name == "Agent"
        if name == "AskUserQuestion" {
            call.questions = (input["questions"] as? [[String: Any]] ?? []).compactMap { q in
                guard let text = q["question"] as? String else { return nil }
                return .init(header: q["header"] as? String ?? "", text: text)
            }
        }
        return call
    }

    /// Removes the <system-reminder> blocks Claude Code adds to user messages.
    private static func removingReminders(_ text: String) -> String {
        text.contains("<system-reminder") ? reminder.replacing(in: text) : text
    }

    private static func firstLine(_ s: String) -> String {
        String(s.split(separator: "\n").first ?? Substring(s)).trimmingCharacters(in: .whitespaces)
    }

    /// A background task's update in one line.
    private static func taskSummary(_ note: String) -> String {
        tag("summary", in: note) ?? tag("status", in: note).map { "Background task \($0)" } ?? "Background task update"
    }

    /// Subagent reports anywhere in the message, with the harness framing and indent
    /// removed so the markdown reads as written.
    static func agentReports(in text: String) -> [String] {
        guard text.contains("<agent-message") else { return [] }
        return agentMessage.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range(at: 1), in: text).flatMap { cleanReport(text[$0]) }
        }
    }

    /// Messages another named session sent, each with that session's name: Claude Code records
    /// them as its own notes, so without this they didn't show at all.
    static func sessionMessages(in text: String) -> [(text: String, from: String?)] {
        guard text.contains("<cross-session-message") else { return [] }
        return sessionMessage.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let body = Range(match.range(at: 2), in: text).flatMap({ cleanReport(text[$0]) }) else { return nil }
            let attributes = Range(match.range(at: 1), in: text).map { String(text[$0]) } ?? ""
            let name = fromName.firstMatch(in: attributes, range: NSRange(attributes.startIndex..., in: attributes))
                .flatMap { Range($0.range(at: 1), in: attributes) }.map { String(attributes[$0]) }
            return (body, name?.isEmpty == false ? name : nil)
        }
    }

    private static func cleanReport(_ body: Substring) -> String? {
        // The harness's framing, on top or at the end: a bare tag such as
        // <artifact-content-authored-by-others/>, the sentence explaining it, and its other notes.
        // In Markdown the tag started an HTML block, so the text after it showed raw.
        let lines = body.components(separatedBy: "\n").filter { !isFraming($0) }
            .drop { $0.trimmingCharacters(in: .whitespaces).isEmpty }
        let report = lines.map { $0.hasPrefix("  ") ? String($0.dropFirst(2)) : $0 }
            .joined(separator: "\n")
            .replacingOccurrences(of: "<\\", with: "<")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return report.isEmpty ? nil : report
    }

    private static func isFraming(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("[Subagent hand-back]") || t.hasPrefix("[harness:")
            || (t.hasPrefix("<") && t.hasSuffix("/>") && !t.contains(" "))
            || t.hasPrefix("This agent read Artifact content written by people other than you")
            || t.hasPrefix("The session that sent this message has handled Artifact content")
    }

    /// The message without its subagent reports, other sessions' messages, and the harness lines about them.
    private static func removingAgentMessages(_ text: String) -> String {
        guard text.contains("<agent-message") || text.contains("<cross-session-message") else { return text }
        var out = sessionMessage.replacing(in: agentMessage.replacing(in: text))
        for marker in ["Another Claude session sent a message while you were working:", "Another Claude session sent a message:"] {
            out = out.replacingOccurrences(of: marker, with: "")
        }
        if let note = out.range(of: #"That "other Claude session" is an agent[\s\S]*$"#, options: .regularExpression) {
            out.removeSubrange(note)
        }
        return out
    }

    /// Every `<name>…</name>` block, tags included.
    private static func tags(_ name: String, in text: String) -> [String] {
        var found: [String] = []
        var rest = text[...]
        while let a = rest.range(of: "<\(name)"), let b = rest.range(of: "</\(name)>", range: a.upperBound..<rest.endIndex) {
            found.append(String(rest[a.lowerBound..<b.upperBound]))
            rest = rest[b.upperBound...]
        }
        return found
    }

    private static func tag(_ name: String, in text: String) -> String? {
        guard let a = text.range(of: "<\(name)>"), let b = text.range(of: "</\(name)>", range: a.upperBound..<text.endIndex) else { return nil }
        return String(text[a.upperBound..<b.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
