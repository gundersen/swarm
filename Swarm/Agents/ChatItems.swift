import Foundation

/// One thing in an agent's conversation, as the app shows it.
struct ChatItem: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The user's message and the images pasted into it.
        case user(String, images: [Data] = [])
        case assistant(String)
        case tool(ToolCall)
        /// Reasoning the agent wrote down before acting, folded away.
        case thinking(String)
        /// A quiet line, not a bubble: background task updates, slash commands.
        case event(String)
        /// The summary a compacted session continues from, folded away.
        case summary(String)
        /// A skill the agent loaded: its name and markdown instructions, folded away.
        case skill(String, String)
        /// A subagent's report, or a message from another session, named by `from`.
        case report(String, from: String? = nil)
    }
    let id: String
    var kind: Kind
    /// When the transcript recorded it, for the unread line.
    var date: Date? = nil
}

/// A step the agent took: a command, a file read or edited, a search.
struct ToolCall: Equatable, Sendable {
    var id: String
    var name: String
    var category: Category
    var summary: String
    var detail: String
    var result: String?
    var isError = false
    /// The detail is writing (a prompt, a skill's arguments), shown as Markdown, not a command or path.
    var detailIsProse = false
    /// The result is writing (an agent's report), shown as Markdown, not output.
    var resultIsProse = false
    /// Each replacement's old and new text, for a diff. A new file has empty old text.
    var edits: [Change] = []
    /// Images in the step's result, kept from the transcript so they show even when
    /// the file is gone.
    var images: [Data] = []
    /// The questions of a question tool, with the answers once its result arrives.
    var questions: [Question] = []
    /// When the agent recorded the call, and its result: how long the step took. For a
    /// thought, when the thinking began and when it was written down.
    var startedAt: Date?
    var finishedAt: Date?

    struct Change: Equatable, Sendable {
        var old: String
        var new: String
    }

    struct Question: Equatable, Sendable {
        var header: String
        var text: String
        var answer: String?
    }

    /// The kind of step, for describing a run of them in words. A `question` waits for
    /// an answer, and a message sent meanwhile arrives as its result.
    enum Category: Int, CaseIterable, Sendable { case command, read, edit, search, web, agent, plan, thinking, other, question }

    /// A tool whose name says it waits for the user's answer.
    static func asksYou(_ tool: String) -> Bool {
        let t = tool.lowercased()
        return t.contains("question") || t.contains("user_input")
    }

    var symbol: String {
        switch category {
        case .command: "terminal"
        case .read: "doc.text"
        case .edit: "pencil"
        case .search: "magnifyingglass"
        case .web: "globe"
        case .agent: "sparkles"
        case .plan: "checklist"
        case .thinking: "brain"
        case .other, .question: "wrench.and.screwdriver"
        }
    }

    /// First non-empty line, without Markdown markers, for a collapsed thought row's label.
    static func thoughtPreview(_ text: String, fallback: String = "Thought") -> String {
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            while let first = line.first, "#>-*".contains(first) {
                let rest = line.dropFirst()
                if first == "#", rest.first == "#" || rest.first == " " {
                    line = rest.trimmingCharacters(in: .whitespaces)
                } else if first != "#", rest.first == " " {
                    line = rest.trimmingCharacters(in: .whitespaces)
                } else {
                    break
                }
            }
            for mark in ["**", "__", "`"] { line = line.replacingOccurrences(of: mark, with: "") }
            line = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !line.isEmpty { return line }
        }
        return fallback
    }
}

/// An image sent or received in a conversation: inline bytes, or a host path fetched
/// when shown.
struct MediaItem: Identifiable, Equatable {
    enum Direction { case sent, received }
    /// `original` is an image file an agent read: shown from the host, since the agent's
    /// own copy may be a JPEG that lost the transparency; the copy stands in if the file is gone.
    enum Source: Equatable { case inline(Data), file(String), original(path: String, copy: Data) }
    let id: String
    let direction: Direction
    let source: Source

    /// Identifies image bytes for the cache: their length and a hash of their start and end,
    /// which differ between images even of the same size. Hashing all of a photo on every redraw costs too much.
    static func fingerprint(_ data: Data) -> String {
        var hasher = Hasher()
        hasher.combine(data.count)
        hasher.combine(data.prefix(4096))
        hasher.combine(data.suffix(4096))
        return "\(data.count)-\(hasher.finalize())"
    }

    var path: String? {
        switch source {
        case .file(let p), .original(let p, _): p
        case .inline: nil
        }
    }

    /// The file type, from the path or sniffed from the bytes.
    var fileExtension: String {
        switch source {
        case .file(let p), .original(let p, _): return (p as NSString).pathExtension.lowercased()
        case .inline(let d):
            if d.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
            if d.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
            if d.starts(with: [0x47, 0x49, 0x46]) { return "gif" }
            return d.count > 12 && d[8...11].elementsEqual("WEBP".utf8) ? "webp" : "png"
        }
    }

    /// Image paths in free text: absolute or ~, ending in a picture extension.
    private static let imagePath = try? NSRegularExpression(
        pattern: #"(?:~|/)[^\s'"`()<>\[\]]+\.(?:png|jpe?g|gif|webp|heic)\b"#, options: [.caseInsensitive])

    static func paths(in text: String) -> [String] {
        guard let re = imagePath else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }
}

/// The agent's plan for the conversation: its to-do list.
struct Todo: Equatable, Identifiable, Sendable {
    enum Status: String, Sendable { case pending, inProgress = "in_progress", completed }
    var id: Int
    var content: String
    /// What the agent shows while doing it ("Running the tests").
    var active: String?
    var status: Status
}

/// A sent message the transcript doesn't show yet: the agent records a message typed
/// while it works only when it takes it up.
struct PendingMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let sentAt = Date.now
    /// Sent while the agent was working, so it waits its turn. One sent to an idle agent never
    /// shows as queued: the agent starts on it before the transcript has it, and the label came
    /// and went under the message in that second.
    var queued = false
    /// Read off the agent's terminal queue (e.g. after relaunch or from another device) rather than sent from this session.
    var fromScreen = false
}

/// Material taken from an agent's message into a reply: a quote, or an image to
/// attach (optionally marked up first).
struct ReplyMaterial: Identifiable, Equatable {
    enum Kind: Equatable, Sendable { case quote(String), image(Data, ext: String, markUp: Bool) }
    let id = UUID()
    let kind: Kind
}

/// Work an agent runs in the background: a shell command, a subagent or a monitor,
/// as Claude Code lists it under its input.
struct BackgroundTask: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case shell, agent, monitor, other }
    enum Status: Sendable { case running, completed, failed, stopped }

    let id: String
    var kind: Kind
    var title: String
    var status: Status
    /// Where the task's output goes, on the host.
    var outputFile: String?
    var startedAt: Date?
    var finishedAt: Date?

    var isRunning: Bool { status == .running }

    /// A kind from a tool name ("Bash") or a task type ("local_bash").
    static func kind(named name: String) -> Kind? {
        let n = name.lowercased()
        guard !n.isEmpty else { return nil }
        if n.contains("bash") || n.contains("shell") { return .shell }
        if n.contains("agent") || n == "task" { return .agent }
        if n.contains("monitor") { return .monitor }
        return .other
    }

    static func status(named name: String) -> Status? {
        switch name.lowercased() {
        case "running", "pending", "started": .running
        case "completed", "done", "success": .completed
        case "failed", "error": .failed
        case "killed", "stopped", "cancelled", "canceled": .stopped
        default: nil
        }
    }

    /// The task `existing` with news of it merged in, or a new one. Older history read later
    /// (`history == true` or an earlier timestamp) never moves a finished task back to running,
    /// while a live forward update (such as resuming a subagent via `send_message`) can.
    static func merging(_ update: Update, into existing: BackgroundTask?, id: String, history: Bool = false) -> BackgroundTask {
        var task = existing ?? BackgroundTask(id: id, kind: .other, title: "Background task", status: .running)
        if let kind = update.kind, kind != .other || task.kind == .other { task.kind = kind }
        if let title = update.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty { task.title = title }
        if let file = update.outputFile { task.outputFile = file }
        let staleStart = update.status == .running && !task.isRunning && existing != nil
            && (history || (update.at != nil && task.finishedAt != nil && update.at! < task.finishedAt!))
        if let status = update.status, !staleStart {
            task.status = status
            if status == .running {
                task.finishedAt = nil
            } else {
                task.finishedAt = task.finishedAt ?? update.at
            }
        }
        if update.status == .running || existing == nil {
            if let at = update.at, task.startedAt.map({ at < $0 }) ?? true { task.startedAt = at }
        }
        return task
    }

    /// Running tasks missing from a full list of the agent's tasks made at `at`. Claude Code
    /// lists them after each compaction, and a task ends there without a notification when it
    /// finished in the part the compaction dropped. A task started after the list isn't in it.
    static func unlisted(in tasks: [String: BackgroundTask], listed: Set<String>, at: Date?) -> [String] {
        guard !listed.isEmpty else { return [] }
        return tasks.values.filter { task in
            guard task.isRunning, !listed.contains(task.id) else { return false }
            guard let at, let start = task.startedAt else { return true }
            return start <= at
        }.map(\.id).sorted()
    }

    /// Running tasks, oldest first. One started over a day ago is taken as gone: its end
    /// fell outside what was read.
    static func running(in tasks: [String: BackgroundTask], now: Date) -> [BackgroundTask] {
        tasks.values.filter { $0.isRunning && ($0.startedAt.map { now.timeIntervalSince($0) < 86_400 } ?? true) }
            .sorted { ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast) }
    }

    /// How long finished tasks stay in the status bar after all work goes quiet.
    static let finishedExpiry: TimeInterval = 20 * 60
    /// A quiet gap at least this long before a new task starts a fresh batch, clearing earlier done rows.
    static let batchGap: TimeInterval = 15 * 60

    /// Whether a finished batch has expired with nothing still running.
    static func isFinishedExpired(_ finished: [BackgroundTask], hasRunning: Bool, now: Date,
                                  expiry: TimeInterval = finishedExpiry) -> Bool {
        guard !hasRunning, let latestEnd = finished.first.flatMap({ $0.finishedAt ?? $0.startedAt }) else { return false }
        return now.timeIntervalSince(latestEnd) > expiry
    }

    /// Finished tasks from the latest batch, newest first. Tasks from an earlier batch before a quiet
    /// gap (`batchGap`) are dropped once a new batch begins, and the whole list clears `expiry` after
    /// the last task finishes while nothing is running.
    static func finished(in tasks: [String: BackgroundTask], now: Date = .now,
                         expiry: TimeInterval = finishedExpiry, batchGap: TimeInterval = batchGap,
                         limit: Int = 20) -> [BackgroundTask] {
        let active = tasks.values.filter { !$0.isRunning || ($0.startedAt.map { now.timeIntervalSince($0) < 86_400 } ?? true) }
        guard !active.isEmpty else { return [] }

        let dated = active
            .filter { ($0.startedAt ?? $0.finishedAt) != nil }
            .sorted { ($0.startedAt ?? $0.finishedAt ?? .distantPast) < ($1.startedAt ?? $1.finishedAt ?? .distantPast) }
        var batchStart: Date?
        var highWater: Date = .distantPast
        var hasOpenBefore = false
        for task in dated {
            let start = task.startedAt ?? task.finishedAt ?? .distantPast
            if batchStart == nil || (!hasOpenBefore && start.timeIntervalSince(highWater) >= batchGap) {
                batchStart = start
            }
            if task.isRunning {
                hasOpenBefore = true
            } else if let end = task.finishedAt ?? task.startedAt, end > highWater {
                highWater = end
            }
        }

        let inLatestBatch = active.filter { task in
            guard let batchStart, let t = task.startedAt ?? task.finishedAt else { return true }
            return t >= batchStart
        }
        let stillRunning = inLatestBatch.contains(where: \.isRunning)
        let done = inLatestBatch.filter { !$0.isRunning }
            .sorted { ($0.finishedAt ?? $0.startedAt ?? .distantPast) > ($1.finishedAt ?? $1.startedAt ?? .distantPast) }
        guard !done.isEmpty, !isFinishedExpired(done, hasRunning: stillRunning, now: now, expiry: expiry) else { return [] }
        return Array(done.prefix(limit))
    }

    /// A partial report: only the fields it knows are set.
    struct Update: Equatable, Sendable {
        var kind: Kind?
        var title: String?
        var status: Status?
        var outputFile: String?
        var at: Date?
    }
}
