import Foundation

/// A transcript as read so far: its items, their rows, and what it says about the session.
/// `TranscriptReader` keeps it and sends copies, so parsing and grouping stay off the main actor.
struct TranscriptThread: Sendable {
    private enum Limits {
        static let imagesPerStep = 4
        static let toolResultCharacters = 6000
    }

    private(set) var items: [ChatItem] = []
    private(set) var blocks = ChatBlocks()
    /// Image paths in the messages you sent, so a tool reading one doesn't show it again.
    private(set) var sentImagePaths: Set<String> = []
    private(set) var title: String?
    private(set) var todos: [Todo] = []
    /// What the agent runs in the background, by task id.
    private(set) var tasks: [String: BackgroundTask] = [:] {
        didSet {
            runningTasks = BackgroundTask.running(in: tasks, now: .now)
            finishedTasks = BackgroundTask.finished(in: tasks)
        }
    }
    /// Sorted when the tasks change, not on every read: the footer and the background button
    /// read them often.
    private(set) var runningTasks: [BackgroundTask] = []
    private(set) var finishedTasks: [BackgroundTask] = []
    /// The agent's working directory from its transcript, often deeper than the session's.
    private(set) var agentFolder: String?

    private let source: any TranscriptSource
    private var toolIndex: [String: Int] = [:]
    /// Results whose call isn't read yet: the first window can start between a call and its
    /// result, and the call comes in later with earlier history.
    private var unmatchedResults: [String: UnmatchedResult] = [:]
    private struct UnmatchedResult {
        var text: String?
        var isError = false
        var images: [Data] = []
        var at: Date?
    }
    /// When the line being read was recorded: the items it makes take this time.
    private var lineDate: Date?
    /// The first item changed since the blocks were last grouped.
    private var changedFrom: Int?

    init(source: any TranscriptSource) {
        self.source = source
    }

    /// Plays events of lines read after the thread's end.
    mutating func append(_ events: [TranscriptEvent], imagesIn path: String?) -> TranscriptNews {
        let news = play(events, history: false, imagesIn: path)
        regroup()
        return news
    }

    /// Plays events of lines read before the thread's start, in front of it. Older history never
    /// overrides what newer lines set: the title, the plan, the working directory.
    mutating func prepend(_ events: [TranscriptEvent], imagesIn path: String?) -> TranscriptNews {
        let recent = items, keptTitle = title, keptDate = lineDate
        items = []
        toolIndex = [:]
        let news = play(events, history: true, imagesIn: path)
        items += recent
        if let keptTitle { title = keptTitle }
        lineDate = keptDate
        toolIndex = Dictionary(items.enumerated().compactMap { i, item in
            if case .tool(let t) = item.kind { (t.id, i) } else { nil }
        }, uniquingKeysWith: { _, b in b })
        changedFrom = 0
        regroup()
        return news
    }

    /// Merges news of a background task read apart from the lines, such as from the whole file.
    mutating func merge(_ updates: [(id: String, update: BackgroundTask.Update)]) {
        for (id, update) in updates { mergeTask(id, update, history: false) }
    }

    /// Empties the thread for a transcript read again from the start. The session's details stay
    /// when it's the same transcript, rewritten or compacted, until its lines say otherwise.
    mutating func reset(keepingDetails: Bool) {
        items = []
        toolIndex = [:]
        unmatchedResults = [:]
        sentImagePaths = []
        changedFrom = nil
        lineDate = nil
        blocks.removeAll()
        guard !keepingDetails else { return }
        title = nil
        todos = []
        tasks = [:]
    }

    // MARK: - Playing

    private mutating func play(_ events: [TranscriptEvent], history: Bool, imagesIn path: String?) -> TranscriptNews {
        var news = TranscriptNews()
        func located(_ images: [Data]) -> [Data] {
            guard let path, !images.isEmpty else { return images }
            return TranscriptImage.located(images, in: path)
        }
        for event in events {
            switch event {
            case .lineDate(let date):
                lineDate = date
            case .title(let title):
                self.title = title
            case .user(let text, let images, let id):
                append(.user(text, images: located(images)), id: id)
                if !history { news.arrivals.append(.message(id: id, text: text, images: images.count)) }
            case .imageSource(let path):
                if !history { news.arrivals.append(.imageSource(path)) }
            case .assistant(let text, let id):
                append(.assistant(text), id: id)
            case .thinking(let text, let id):
                append(.thinking(text), id: id)
            case .tool(let call, let id):
                tool(call, id: id)
            case .toolResult(let toolID, let text, let isError):
                if let call = result(of: toolID, text: text, isError: isError), !history, !text.isEmpty,
                   let message = source.message(inResult: text, of: call) {
                    news.arrivals.append(.answer(message))
                }
            case .toolImages(let toolID, let images):
                toolImages(of: toolID, located(images))
            case .event(let text, let id):
                append(.event(text), id: id)
            case .summary(let text, let id):
                append(.summary(text), id: id)
            case .skill(let name, let body, let id):
                append(.skill(name, body), id: id)
            case .report(let text, let from, let id):
                append(.report(text, from: from), id: id)
            case .plan(let todos):
                if !history || self.todos.isEmpty { self.todos = todos }
            case .workingDirectory(let path):
                if !history || agentFolder == nil { agentFolder = path }
            case .backgroundTask(let id, let update):
                mergeTask(id, update, history: history)
            case .taskList(let ids, let at):
                // An old list can't speak for tasks that later lines, already read, moved on.
                guard !history else { break }
                for id in BackgroundTask.unlisted(in: tasks, listed: ids, at: at) {
                    mergeTask(id, BackgroundTask.Update(status: .completed, at: at))
                }
            case .settings(let model, let effort, let permissions):
                news.settings.model = model ?? news.settings.model
                news.settings.effort = effort ?? news.settings.effort
                news.settings.permissions = permissions ?? news.settings.permissions
            }
        }
        return news
    }

    private mutating func append(_ kind: ChatItem.Kind, id: String) {
        // Live-streaming transcripts (such as Desert Ant) update the active thinking/assistant
        // item in place by repeating its id; replace within the recent tail to avoid duplicates.
        switch kind {
        case .assistant, .thinking:
            let floor = max(items.count - 4, 0)
            if let index = items[floor...].lastIndex(where: { $0.id == id }) {
                replace(index, with: kind)
                return
            }
        default:
            break
        }
        changedFrom = min(changedFrom ?? items.count, items.count)
        items.append(ChatItem(id: id, kind: kind, date: lineDate))
    }

    /// A call, with its result when that was read first.
    private mutating func tool(_ call: ToolCall, id: String) {
        var call = call
        call.startedAt = call.startedAt ?? lineDate
        if let early = unmatchedResults.removeValue(forKey: call.id) {
            if let text = early.text { attach(text, isError: early.isError, at: early.at, to: &call) }
            if !early.images.isEmpty { call.images = Array(early.images.prefix(Limits.imagesPerStep)) }
        }
        toolIndex[call.id] = items.count
        append(.tool(call), id: id)
    }

    /// Joins a result to its call and returns the call, or keeps the result for the call when
    /// that isn't read yet.
    private mutating func result(of toolID: String, text: String, isError: Bool) -> ToolCall? {
        guard let index = toolIndex[toolID], index < items.count, case .tool(var call) = items[index].kind else {
            unmatchedResults[toolID, default: UnmatchedResult()].text = text
            unmatchedResults[toolID]?.isError = isError
            unmatchedResults[toolID]?.at = lineDate
            return nil
        }
        attach(text, isError: isError, at: lineDate, to: &call)
        replace(index, with: .tool(call))
        return call
    }

    private mutating func toolImages(of toolID: String, _ images: [Data]) {
        guard !images.isEmpty else { return }
        guard let index = toolIndex[toolID], index < items.count, case .tool(var call) = items[index].kind else {
            unmatchedResults[toolID, default: UnmatchedResult()].images = images
            return
        }
        call.images = Array(images.prefix(Limits.imagesPerStep))
        replace(index, with: .tool(call))
    }

    private func attach(_ result: String, isError: Bool, at: Date?, to call: inout ToolCall) {
        let kept = String(result.prefix(Limits.toolResultCharacters))
        call.result = kept
        call.isError = isError
        call.finishedAt = at
        if !call.questions.isEmpty { call.questions = source.answers(inResult: kept, to: call.questions) }
    }

    private mutating func replace(_ index: Int, with kind: ChatItem.Kind) {
        changedFrom = min(changedFrom ?? index, index)
        items[index].kind = kind
    }

    private mutating func mergeTask(_ id: String, _ update: BackgroundTask.Update, history: Bool = false) {
        let task = BackgroundTask.merging(update, into: tasks[id], id: id, history: history)
        if tasks[id] != task { tasks[id] = task }
    }

    private mutating func regroup() {
        guard let from = changedFrom else { return }
        changedFrom = nil
        for block in blocks.regroup(items, from: from) {
            if case .user(let text, _) = block.content { sentImagePaths.formUnion(MediaItem.paths(in: text)) }
        }
    }
}

/// What newly read lines brought besides the thread itself.
struct TranscriptNews: Sendable {
    /// Messages and answers that may settle pending ones, in order.
    var arrivals: [TranscriptArrival] = []
    /// The model, effort and permissions the lines recorded, the latest of each.
    var settings = TranscriptSettings()
}

/// The model, effort and permissions a transcript records, for agents whose screen doesn't
/// show them.
struct TranscriptSettings: Equatable, Sendable {
    var model: String?
    var effort: String?
    var permissions: String?
}
