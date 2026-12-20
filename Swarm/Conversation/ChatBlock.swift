import Foundation

/// A row of the conversation; consecutive tool calls and thoughts fold into one "steps" block.
struct ChatBlock: Identifiable, Equatable, Sendable {
    enum Content: Equatable, Sendable { case user(String, [Data]), assistant(String), tools([ToolCall]), answers(ToolCall), event(String), summary(String), skill(String, String), report(String, from: String?) }
    let id: String
    let content: Content
    /// When its first item was recorded.
    var date: Date? = nil

    /// The words a search looks through, lowercased: messages, replies and each step's summary and detail.
    /// Built once with the block, since Find ran it for every block on every keystroke.
    let searchText: String
    /// Precomputed linkified markdown for assistant replies, built off the main actor.
    let linkified: String?
    /// Precomputed image paths in an assistant reply, built off the main actor.
    let assistantImages: [String]
    /// Precomputed copyable paths and inline code for context menus, built off the main actor.
    let copyables: [FileLinks.Copyable]

    init(id: String, content: Content, date: Date? = nil) {
        self.id = id
        self.content = content
        self.date = date
        searchText = Self.searchText(of: content).lowercased()
        switch content {
        case .assistant(let t):
            linkified = MarkdownDepth.bounded(FileLinks.linkify(t))
            assistantImages = ThreadMedia.assistantPaths(t)
            copyables = FileLinks.copyables(in: t)
        case .user(let t, _), .summary(let t), .skill(_, let t), .report(let t, _):
            linkified = nil
            assistantImages = []
            copyables = FileLinks.copyables(in: t)
        default:
            linkified = nil
            assistantImages = []
            copyables = []
        }
    }

    static func == (a: ChatBlock, b: ChatBlock) -> Bool {
        a.id == b.id && a.content == b.content && a.date == b.date
    }

    private static func searchText(of content: Content) -> String {
        switch content {
        case .user(let t, _), .assistant(let t), .event(let t), .summary(let t), .report(let t, _): t
        case .skill(let name, let t): name + "\n" + t
        case .tools(let calls): calls.map { [$0.summary, $0.detail, $0.result ?? ""].joined(separator: "\n") }.joined(separator: "\n")
        case .answers(let call): call.questions.map { [$0.header, $0.text, $0.answer ?? ""].joined(separator: "\n") }.joined(separator: "\n")
        }
    }

    /// A message or reply, the kinds the unread count counts.
    var isMessage: Bool {
        switch content { case .user, .assistant: true; default: false }
    }

    /// The conversation's items grouped, a run of tool calls becoming one block.
    static func group(_ items: [ChatItem]) -> [ChatBlock] { group(items[...]).map(\.block) }

    /// When an item ended: a step when its result came, anything else when it was recorded.
    static func end(of item: ChatItem) -> Date? {
        if case .tool(let call) = item.kind { return call.finishedAt ?? call.startedAt ?? item.date }
        return item.date
    }

    /// Items grouped from where a block starts, each block with the index of its first item.
    /// Starting at a block's first item gives the same blocks as grouping from the top, which
    /// lets the conversation regroup only its end as items arrive.
    static func group(_ items: ArraySlice<ChatItem>, after before: Date? = nil) -> [(block: ChatBlock, start: Int)] {
        var out: [(block: ChatBlock, start: Int)] = []
        var run: [ToolCall] = []
        var runID = ""
        var runDate: Date?
        var runStart = 0
        // When the last item before this one was recorded, or its step ended: where a thought began.
        var previous = before
        func flush() {
            if !run.isEmpty { out.append((ChatBlock(id: runID, content: .tools(run), date: runDate), runStart)) }
            run = []
        }
        for (index, item) in zip(items.indices, items) {
            let date = item.date
            func add(_ content: Content) { flush(); out.append((ChatBlock(id: item.id, content: content, date: date), index)) }
            switch item.kind {
            case .tool(let call) where !call.questions.isEmpty:
                // Answered questions read as their own row; open ones show as the question card.
                flush()
                if call.result != nil { out.append((ChatBlock(id: item.id, content: .answers(call), date: date), index)) }
            case .tool(let call):
                if run.isEmpty { runID = item.id; runDate = date; runStart = index }
                run.append(call)
            case .user(let t, let images): add(.user(t, images))
            case .assistant(let t): add(.assistant(t))
            case .thinking(let t):
                if run.isEmpty { runID = item.id; runDate = date; runStart = index }
                var thought = ToolCall(id: item.id, name: "thinking", category: .thinking,
                                       summary: ToolCall.thoughtPreview(t), detail: t, detailIsProse: true)
                thought.startedAt = previous ?? date
                thought.finishedAt = date
                run.append(thought)
            case .event(let t): add(.event(t))
            case .summary(let t): add(.summary(t))
            case .skill(let name, let t): add(.skill(name, t))
            case .report(let t, let from): add(.report(t, from: from))
            }
            previous = end(of: item) ?? previous
        }
        flush()
        return out
    }
}

/// The conversation's rows, regrouped from the first changed item instead of from the top:
/// an arrival usually touches only the last block, a tool result the block of its call. The
/// view grouped every item dozens of times per redraw before the rows were kept.
struct ChatBlocks: Equatable, Sendable {
    private(set) var all: [ChatBlock] = []
    /// The index of each block's first item.
    private var starts: [Int] = []
    /// Bumped on every change, for views that act on one.
    private(set) var version = 0

    /// Regroups `items` from the block holding item `changed`, or from the top when no block
    /// starts at or before it: an open question makes no block, and one first in the window
    /// was skipped when its answer came in. Returns the blocks grouped again.
    @discardableResult
    mutating func regroup(_ items: [ChatItem], from changed: Int) -> ArraySlice<ChatBlock> {
        let k = starts.lastIndex { $0 <= changed }
        let start = k.map { starts[$0] } ?? 0
        let from = min(start, items.count)
        let grouped = ChatBlock.group(items[from...], after: from > 0 ? items[..<from].lazy.compactMap(ChatBlock.end).last : nil)
        all.replaceSubrange((k ?? 0)..., with: grouped.map(\.block))
        starts.replaceSubrange((k ?? 0)..., with: grouped.map(\.start))
        version += 1
        return all[(k ?? 0)...]
    }

    mutating func removeAll() {
        all = []
        starts = []
        version += 1
    }

    /// The block that shows a transcript entry: an entry's items are its id, or its id and a
    /// block number. Nil until the entry is read.
    static func block(showing entry: String, items: [ChatItem], blocks: [ChatBlock]) -> String? {
        guard let index = items.lastIndex(where: { $0.id == entry || $0.id.hasPrefix(entry + "-") }) else { return nil }
        let starts = Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        return blocks.last { (starts[$0.id] ?? .max) <= index }?.id
    }

    /// The first block recorded after `readTo`, and how many messages came from there on. A
    /// second's grace, since tmux keeps activity in whole seconds.
    static func unread(in blocks: [ChatBlock], after readTo: Double) -> (id: String, count: Int)? {
        guard let first = blocks.firstIndex(where: { ($0.date?.timeIntervalSince1970 ?? 0) > readTo + 1 }) else { return nil }
        return (blocks[first].id, max(blocks[first...].filter(\.isMessage).count, 1))
    }
}
