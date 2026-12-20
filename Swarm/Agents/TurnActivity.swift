import Foundation

/// What an agent is doing right now, for the row under its thread while it works: read from
/// the end of the thread, which every agent records step by step, and from the status line
/// its screen shows, which only some print.
struct TurnActivity: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        /// Between steps, or reasoning: nothing recorded yet says what comes next.
        case thinking
        /// A step that has no result yet.
        case step(ToolCall.Category)
        /// A reply being written.
        case writing
    }

    /// A thought whole, and its start for a short look.
    struct Thought: Equatable, Sendable {
        var full: String
        var preview: String
    }

    /// What goes under the title: the command a step runs.
    enum Detail: Equatable, Sendable {
        case command(String)
    }

    var phase: Phase
    /// "Thinking", "Running the kernel eval suite", "Reading main.swift".
    var title: String
    var detail: Detail?
    /// The turn's newest thought, whole and as its end: what the agent is working toward,
    /// while it thinks and while the steps that thought led to run.
    var thought: Thought?
    /// When this phase began: the step's call, or the last thing the agent recorded.
    var since: Date?
    /// When the turn began: the message it answers.
    var turnStart: Date?
    /// Steps taken this turn, the running one included.
    var steps = 0
    /// "2.7k tokens", from the agent's status line.
    var tokens: String?

    var isStep: Bool { if case .step = phase { true } else { false } }

    /// How long the agent may go without a token, a step or any output while it thinks or
    /// writes before the row says nothing new came. A running step can take any time.
    static let quietAfter: TimeInterval = 45

    /// The activity at the end of `blocks`, read back to the message the turn answers.
    static func make(blocks: [ChatBlock], status: String?) -> TurnActivity {
        let start = blocks.lastIndex { if case .user = $0.content { true } else { false } }
        let turn = blocks[((start.map { $0 + 1 }) ?? max(blocks.count - 40, 0))...]
        var activity = TurnActivity(phase: .thinking, title: "Thinking")
        activity.turnStart = start.flatMap { blocks[$0].date }
        activity.since = turn.last.flatMap(Self.end) ?? activity.turnStart
        activity.tokens = status.flatMap(Self.tokens)
        let calls = turn.flatMap { block -> [ToolCall] in
            if case .tools(let calls) = block.content { calls } else { [] }
        }
        // Counting needs the turn's start; a turn older than the thread's loaded tail has none.
        if start != nil { activity.steps = calls.filter { $0.category != .thinking }.count }
        if let newest = calls.last(where: { $0.category == .thinking && !$0.detail.isEmpty }), let preview = Self.preview(of: newest.detail) {
            activity.thought = Thought(full: newest.detail.trimmingCharacters(in: .whitespacesAndNewlines), preview: preview)
        }
        guard let last = turn.last else { return activity }
        switch last.content {
        case .tools(let calls):
            guard let call = calls.last else { break }
            if call.category == .thinking {
                activity.since = call.finishedAt ?? last.date
            } else if call.result == nil {
                activity.phase = .step(call.category)
                activity.title = Self.ongoing(call)
                activity.detail = Self.command(of: call)
                activity.since = call.startedAt ?? last.date
            } else {
                activity.since = call.finishedAt ?? call.startedAt ?? last.date
            }
            // agy names the step it takes on screen before its transcript records it.
            if !activity.isStep, let action = status.flatMap(Self.action) { activity.title = action }
        case .assistant:
            activity.phase = .writing
            activity.title = "Writing"
            activity.since = last.date
        default:
            break
        }
        return activity
    }

    /// The step in words as it runs: "Running the tests", or a plain name for a step whose
    /// summary is its command line.
    static func ongoing(_ call: ToolCall) -> String {
        let summary = call.summary.trimmingCharacters(in: .whitespaces)
        if call.category == .command, summary.isEmpty || summary == firstLine(call.detail) { return "Running a command" }
        if let words = StepWords.ongoing(summary) { return words }
        switch call.category {
        case .command: return summary
        case .read: return "Reading"
        case .edit: return "Editing"
        case .search: return "Searching"
        case .web: return "Looking it up"
        case .agent: return summary.isEmpty ? "Running an agent" : summary
        case .plan: return "Updating the plan"
        case .question: return "Asking you"
        case .thinking: return "Thinking"
        case .other: return summary.isEmpty ? "Using a tool" : "Using \(summary)"
        }
    }

    /// The command a running step runs, shown under its title, unless the title is it.
    private static func command(of call: ToolCall) -> Detail? {
        guard call.category == .command else { return nil }
        let line = firstLine(call.detail)
        return line.isEmpty ? nil : .command(line)
    }

    /// The start of a thought for a short look: whole paragraphs from the first while they fit
    /// in `limit`, or a first paragraph too long alone in its opening sentences, with "…" after
    /// when there is more to open.
    static func preview(of thought: String, limit: Int = 600) -> String? {
        let paragraphs = thought.components(separatedBy: "\n\n")
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
        guard let first = paragraphs.first else { return nil }
        let kept = fitting(paragraphs, in: limit, gap: 2)
        if !kept.isEmpty {
            let text = kept.joined(separator: "\n\n")
            return kept.count < paragraphs.count ? text + " …" : text
        }
        var sentences: [String] = []
        var start = first.startIndex
        for end in first.matches(of: #/[.!?]["')\]]?\s+/#) {
            sentences.append(first[start..<end.range.lowerBound] + first[end.range].trimmingCharacters(in: .whitespaces))
            start = end.range.upperBound
        }
        if start < first.endIndex { sentences.append(String(first[start...])) }
        let opening = fitting(sentences, in: limit, gap: 1)
        return (opening.isEmpty ? String(first.prefix(limit)) : opening.joined(separator: " ")) + " …"
    }

    /// The most pieces from the start that fit in `limit` together, each set apart by `gap`.
    private static func fitting(_ pieces: [String], in limit: Int, gap: Int) -> [String] {
        var kept: [String] = []
        var length = 0
        for piece in pieces {
            guard length + piece.count + (kept.isEmpty ? 0 : gap) <= limit else { break }
            length += piece.count + (kept.isEmpty ? 0 : gap)
            kept.append(piece)
        }
        return kept
    }

    /// The step a status line names, as agy's "Reading file…" or "Running command… 19s": two
    /// words or more before the ellipsis, the first a verb in -ing. Claude's one-word spinner
    /// ("Flummoxing…") and plain "Thinking…" name none.
    static func action(in status: String) -> String? {
        let head = status.components(separatedBy: "…").first ?? ""
        let words = head.split(whereSeparator: \.isWhitespace)
        guard words.count >= 2, words.count <= 5, let verb = words.first, verb.hasSuffix("ing"),
              verb.first?.isUppercase == true, !["Thinking", "Generating", "Working"].contains(String(verb)) else { return nil }
        return words.joined(separator: " ")
    }

    /// "2.7k tokens" in a status line such as "Hatching… 42s · ↓ 2.7k tokens" or
    /// "Thinking… (4s, 241 tokens)".
    static func tokens(in status: String) -> String? {
        guard let match = status.firstMatch(of: #/([\d.,]+k?)\s*tokens/#) else { return nil }
        return "\(match.output.1) tokens"
    }

    /// What in a status line shows the agent moving: everything but the time it counts, so a
    /// spinner ticking seconds isn't news, and tokens arriving are.
    static func progress(in status: String?) -> String {
        guard let status else { return "" }
        return status.replacing(#/\b\d+(?:\.\d+)?[hms]\b/#, with: "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// "36s", "1m 12s", "1h 4m".
    static func elapsed(_ seconds: TimeInterval) -> String {
        let s = max(Int(seconds), 0)
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(String(format: "%02d", s % 60))s" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }

    private static func end(of block: ChatBlock) -> Date? {
        if case .tools(let calls) = block.content, let call = calls.last { return call.finishedAt ?? call.startedAt ?? block.date }
        return block.date
    }

    private static func firstLine(_ s: String) -> String {
        (s.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? "").trimmingCharacters(in: .whitespaces)
    }
}
