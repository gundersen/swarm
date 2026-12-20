import Foundation
import Observation
import SwiftUI

/// An agent's conversation in a tmux session, as the views show it. Wires three parts together:
/// `TranscriptReader` follows the transcript, `ScreenReader` reads the pane, and `AgentInput`
/// sends to it. Holds only what the views read, and writes a property only when its value
/// changed: every write redraws the views that read it, and updates come every second or so.
@MainActor
@Observable
final class Conversation: ScreenShowing {
    let host: Host
    let session: TmuxSession
    let agent: any AgentPlugin
    private let source: any TranscriptSource
    @ObservationIgnored private let reader: TranscriptReader
    @ObservationIgnored private let input: AgentInput
    private let extras: AgentExtrasReader

    // MARK: - The transcript

    private(set) var items: [ChatItem] = []
    /// The items grouped into rows, by the reader, as they change.
    private(set) var blocks: [ChatBlock] = []
    /// Bumped whenever the blocks change, for views that act on a change.
    private(set) var blocksVersion = 0
    /// Image paths in the messages you sent, so a tool reading one doesn't show it again.
    @ObservationIgnored private(set) var sentImagePaths: Set<String> = []
    private(set) var title: String?
    private(set) var todos: [Todo] = []
    /// What the agent runs in the background: running ones oldest first, the latest finished.
    private(set) var runningTasks: [BackgroundTask] = []
    private(set) var finishedTasks: [BackgroundTask] = []
    /// The agent's working directory from its transcript, often deeper than the session's.
    private(set) var agentFolder: String?
    /// Permissions the transcript records, such as Codex's approval and sandbox policy.
    private(set) var permissions: String?
    private(set) var hasEarlier = false
    private(set) var loading = true
    private(set) var error: String?
    @ObservationIgnored private(set) var conversationID: String?
    /// The version of the reader's last change shown.
    @ObservationIgnored private var shownVersion = 0
    @ObservationIgnored private var unreadCache: (readTo: Double, version: Int, value: (id: String, count: Int)?)?
    /// Merged queued user turns split back into individual bubbles, keyed by the transcript block id.
    @ObservationIgnored private var mergedUserSplits: [String: [String]] = [:]

    // MARK: - The screen

    private(set) var working = false
    /// What the agent's screen says it is doing right now ("Reading file…").
    private(set) var status: String?
    /// When the agent last showed it was moving: a new item in its thread, tokens or other
    /// news on its status line, or starting to work. Not the seconds its spinner counts.
    private(set) var movedAt = Date.now
    @ObservationIgnored private var shownProgress = ""
    private(set) var prompt: AgentPrompt?
    private(set) var signIn: AgentSignIn?
    private(set) var notice: String?
    /// Another of the agent's conversations waiting on you, off screen, as agy's Agent View lists it.
    private(set) var waiting: String?
    private(set) var suggestion: String?
    private(set) var screenTail: [String] = []
    private(set) var activeAgents: [String] = []
    private(set) var backgroundCount = 0
    private(set) var footer: [String] = []
    private(set) var screenQueued: [String] = []
    private(set) var mode: AgentMode?
    /// The model and effort from the agent's screen or transcript, for agents without a status line.
    private(set) var screenModel: String?
    private(set) var screenEffort: String?
    /// A model or effort just picked here, shown until the agent's own report moves: Claude's
    /// status line only catches up after its next reply, and its transcript doesn't record it.
    private var pickedModel: Picked?
    private var pickedEffort: Picked?
    @ObservationIgnored private var pane: String?

    // MARK: - The views' own

    /// Material handed to the composer for a reply, which the composer takes.
    var replyWith: ReplyMaterial?
    /// The sheet open over the conversation on iPhone and iPad. Held here, not in the footer
    /// buttons, since the footer comes and goes with the keyboard and would take the sheet with it.
    var sheet: ConversationSheet?

    init?(host: Host, session: TmuxSession) {
        guard let agent = session.agent, let source = agent.transcripts else { return nil }
        self.host = host
        self.session = session
        self.agent = agent
        self.source = source
        reader = TranscriptReader(host: host, session: session, source: source)
        extras = AgentExtrasReader(host: host, project: session.path, agent: agent.kind, source: source)
        input = AgentInput(pane: PaneInput(host: host, tmux: TmuxCommand(session), source: source),
                           agent: agent, source: source, reader: reader)
        input.screen = self
    }

    /// The model to show: one just picked here, else the status line's, else the screen's or
    /// transcript's.
    var modelName: String? { pickedModel.shown(over: reportedModel) }
    var effortName: String? { pickedEffort.shown(over: reportedEffort) }
    private var reportedModel: String? { usage?.model ?? screenModel }
    private var reportedEffort: String? { usage?.effort ?? screenEffort }

    /// A value picked here and what the agent reported when it was picked.
    struct Picked: Equatable {
        let value: String
        let over: String?
    }

    /// Drops a pick once the agent reports something else than it did then, so a later
    /// change made in the terminal shows, even one back to the old value.
    private func settlePicks() {
        if let pick = pickedModel, pick.over != reportedModel { set(\.pickedModel, nil) }
        if let pick = pickedEffort, pick.over != reportedEffort { set(\.pickedEffort, nil) }
    }
    var usage: SessionUsage? { extras.usage }
    var account: AgentAccount? { extras.account }
    var apiKeyNote: APIKeyNote? { source.apiKeyNote }
    var slashCommands: [SlashCommand] { extras.slashCommands }
    var pending: [PendingMessage] { input.pending.all }
    var tookPendingPlace: Set<String> { input.pending.tookPlace }
    var isAnswering: Bool { input.isAnswering }
    var sendingQueued: Bool { input.sendingQueued }
    var sendingQueuedID: PendingMessage.ID? { input.sendingQueuedID }

    /// One of your messages split into typed words and pasted blocks, the way this agent records pastes.
    func segments(of text: String) -> [MessageSegment] { source.segments(of: text) }
    var blocked: Bool { input.blocked }
    var shownFooter: [String] { agent.footer(footer, runningAgents: runningTasks.filter { $0.kind == .agent }, now: .now) }
    /// Screen-listed subagents not already represented by a running `.agent` task in the transcript,
    /// avoiding duplicate rows and double-counting when the terminal footer truncates a subagent's title.
    var unrecordedActiveAgents: [String] {
        Self.deduplicatedAgents(screen: activeAgents, recorded: runningTasks)
    }

    nonisolated static func deduplicatedAgents(screen: [String], recorded: [BackgroundTask]) -> [String] {
        let known = recorded.filter { $0.kind == .agent }.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return screen.filter { line in
            let key = line.trimmingCharacters(in: CharacterSet(charactersIn: ".… ")).lowercased()
            guard !key.isEmpty else { return false }
            return !known.contains { $0 == key || $0.hasPrefix(key) || key.hasPrefix($0) }
        }
    }

    /// Anything running beside the conversation: background tasks or subagents.
    var hasBackgroundWork: Bool { !footer.isEmpty || !runningTasks.isEmpty || !unrecordedActiveAgents.isEmpty || backgroundCount > 0 }
    /// An incomplete plan checklist from the agent.
    var hasActivePlan: Bool { !todos.isEmpty && todos.contains { $0.status != .completed } }
    /// Finished tasks still fresh enough to show at `now`. Never expire while the agent is actively working.
    func visibleFinishedTasks(at now: Date) -> [BackgroundTask] {
        BackgroundTask.isFinishedExpired(finishedTasks, hasRunning: hasBackgroundWork || working, now: now) ? [] : finishedTasks
    }
    /// Whether the activity strip above the composer has anything to show at `now`.
    func showsActivityStrip(at now: Date) -> Bool {
        hasActivePlan || hasBackgroundWork || !visibleFinishedTasks(at: now).isEmpty
    }
    /// How many things run beside the conversation: the agent's own count, which includes its
    /// subagents, or the app's count when that is larger.
    var backgroundWorkCount: Int { max(runningTasks.count + unrecordedActiveAgents.count, backgroundCount) }
    var canSwitchMode: Bool { source.modeKey != nil }
    var models: [(name: String, title: String)] { source.models }
    var effortLevels: [String] { source.effortLevels }
    var canCycleModel: Bool { source.nextModelKey != nil }

    // MARK: - Following

    /// The views showing the conversation, each once. SwiftUI can show a new view before the old
    /// one goes, so the old one's stop came after the new one's start and left nothing following;
    /// and a view can appear twice without going, which a plain count kept as a watcher forever,
    /// so the session went on following in the background and the app slowed the longer it ran.
    @ObservationIgnored private var watchers: Set<UUID> = []
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var screenTask: Task<Void, Never>?
    @ObservationIgnored private var extrasTask: Task<Void, Never>?
    @ObservationIgnored private var lastExtrasCheck = Date.distantPast

    /// Follows the conversation while any view shows it.
    func start(for watcher: UUID) {
        #if DEBUG
        if DemoMode.isOn { return }
        #endif
        watchers.insert(watcher)
        resume()
    }

    /// Resumes following if any view is still showing this conversation.
    func resume() {
        #if DEBUG
        if DemoMode.isOn { return }
        #endif
        guard !watchers.isEmpty, following == nil else { return }
        let updates = reader.updates()
        following = Task { [weak self] in
            for await update in updates {
                guard let self else { return }
                await self.apply(update)
            }
        }
    }

    /// Pauses following and in-flight child reads while the app is suspended, keeping `watchers`.
    func pause() {
        following?.cancel()
        following = nil
        screenTask?.cancel()
        screenTask = nil
        extrasTask?.cancel()
        extrasTask = nil
    }

    /// A view showing the conversation went: following stops with the last one.
    func stop(for watcher: UUID) {
        watchers.remove(watcher)
        if watchers.isEmpty { end() }
    }

    /// Stops following it, whoever shows it: the session ended or changed.
    func end() {
        watchers = []
        pause()
    }

    /// Updates in order, each applied before the next: a screen read off the main actor is awaited
    /// so an older screen never lands after a newer one.
    private func apply(_ update: TranscriptUpdate) async {
        switch update {
        case .changed(let change):
            if change.kind == .arrival, change.thread.blocks.version != blocksVersion {
                if input.wouldSettle(change.news.arrivals) {
                    // Swap the pending bubble for its transcript row in one unanimated frame:
                    // animating the swap keeps the removed pending row in layout beside the new
                    // row for the duration of the animation, making the message jump from below.
                    var quiet = Transaction()
                    quiet.disablesAnimations = true
                    withTransaction(quiet) { show(change) }
                } else {
                    withAnimation(Motion.quick) { show(change) }
                }
            } else {
                show(change)
            }
        case .screen(let capture):
            show(await screenReader.read(capture))
        case .status(let status):
            show(status)
        case .located(let conversationID, let pane):
            self.conversationID = conversationID
            self.pane = pane
            input.pane = PaneInput(host: host, tmux: TmuxCommand(session, pane: pane), source: source)
        case .polled:
            if screenTask == nil {
                screenTask = Task { [weak self] in
                    defer { self?.screenTask = nil }
                    await self?.readScreen()
                }
            }
            checkExtrasIfDue()
        case .streamed:
            // A quiet stream still beats every few seconds, which is when a message sent a while
            // ago counts as stuck.
            input.updateBlocked()
            checkExtrasIfDue()
        }
    }

    /// Checks whether extras (usage, account, commands) are due at most every 5s instead of
    /// spawning a task on every stream chunk.
    private func checkExtrasIfDue() {
        guard extrasTask == nil, Date.now.timeIntervalSince(lastExtrasCheck) >= 5 else { return }
        lastExtrasCheck = .now
        let id = conversationID
        extrasTask = Task { [weak self] in
            defer { self?.extrasTask = nil }
            await self?.extras.readDue(conversationID: id)
            self?.settlePicks()
        }
    }

    func show(_ status: TranscriptStatus) {
        set(\.loading, status.loading)
        set(\.error, status.error)
    }

    /// Your messages a change's thread holds after the last block this conversation showed. The
    /// update that brought them may have gone to no one: when the app goes inactive or the view
    /// goes mid-read, following stops, the reader goes on, and the arrival is lost, so its pending
    /// copy stayed queued for good. Checked on every change, since settling twice does nothing. A
    /// thread with none of the old blocks was read anew, and gives none, so an old message can't
    /// settle a new one with the same words.
    nonisolated static func missedArrivals(in new: [ChatBlock], after old: [ChatBlock], splits: Set<String>) -> [TranscriptArrival] {
        let known = Set(old.map(\.id)).union(splits)
        guard let last = new.lastIndex(where: { known.contains($0.id) }) else { return [] }
        return new[(last + 1)...].compactMap { block in
            guard case .user(let text, let images) = block.content else { return nil }
            return .message(id: block.id, text: text, images: images.count)
        }
    }

    /// Shows a change's news, and its thread unless a later change's is shown: earlier history
    /// comes straight from the reader, ahead of updates still on their way.
    func show(_ change: TranscriptChange) {
        if change.kind == .newTranscript {
            input.reset(keepingMessages: false)
            mergedUserSplits = [:]
        }
        // Older history never overrides a model the screen or newer lines show.
        let settings = change.news.settings
        if change.kind != .history || screenModel == nil {
            if let model = settings.model { set(\.screenModel, model) }
            if let effort = settings.effort { set(\.screenEffort, effort) }
            if let permissions = settings.permissions { set(\.permissions, permissions) }
            settlePicks()
        }
        var addedSplit = false
        for arrival in change.news.arrivals {
            if case .message(let id, let text, let images) = arrival, images == 0,
               let parts = input.splitMerged(text) {
                mergedUserSplits[id] = parts
                input.markTookPlace(parts.indices.map { "\(id)-q\($0)" })
                addedSplit = true
            }
        }
        var arrivals = change.news.arrivals
        if change.kind == .reread || change.kind == .arrival, change.version > shownVersion {
            arrivals += Self.missedArrivals(in: change.thread.blocks.all, after: blocks, splits: Set(mergedUserSplits.keys))
        }
        input.settle(arrivals)
        guard change.version > shownVersion else { return }
        shownVersion = change.version
        let thread = change.thread
        if thread.blocks.version != blocksVersion || addedSplit {
            items = thread.items
            blocks = Self.expandingSplits(thread.blocks.all, splits: mergedUserSplits)
            movedAt = .now
            blocksVersion = thread.blocks.version
            sentImagePaths = thread.sentImagePaths
        }
        set(\.title, thread.title)
        set(\.todos, thread.todos)
        set(\.runningTasks, thread.runningTasks)
        set(\.finishedTasks, thread.finishedTasks)
        set(\.agentFolder, thread.agentFolder)
        set(\.hasEarlier, change.hasEarlier)
    }

    /// Replaces any single user block that came from flushed queued messages with individual bubbles.
    private static func expandingSplits(_ blocks: [ChatBlock], splits: [String: [String]]) -> [ChatBlock] {
        guard !splits.isEmpty else { return blocks }
        var out: [ChatBlock] = []
        out.reserveCapacity(blocks.count + splits.count)
        for block in blocks {
            if case .user(_, let images) = block.content, images.isEmpty, let parts = splits[block.id] {
                for (i, part) in parts.enumerated() {
                    out.append(ChatBlock(id: "\(block.id)-q\(i)", content: .user(part, []), date: block.date))
                }
            } else {
                out.append(block)
            }
        }
        return out
    }

    /// Reads the history just above what's shown and puts it in front, before it returns.
    func loadEarlier() async {
        guard hasEarlier, let change = await reader.loadEarlier() else { return }
        show(change)
    }

    /// The first block that arrived after `readTo`, and how many messages came from there on.
    /// Kept until the blocks or the read mark change, since the view asks for it for every row.
    func unread(after readTo: Double) -> (id: String, count: Int)? {
        // Read first, so a view asking observes the blocks even when the answer is cached.
        let blocks = self.blocks
        if let cached = unreadCache, cached.readTo == readTo, cached.version == blocksVersion { return cached.value }
        let value = ChatBlocks.unread(in: blocks, after: readTo)
        unreadCache = (readTo, blocksVersion, value)
        return value
    }

    // MARK: - The screen

    private var screenReader: ScreenReader { ScreenReader(host: host, tmux: TmuxCommand(session, pane: pane), agent: agent) }

    var screen: ScreenState {
        ScreenState(working: working, status: status, prompt: prompt, signIn: signIn, notice: notice, waiting: waiting,
                    suggestion: suggestion, tail: screenTail,
                    activeAgents: activeAgents, backgroundCount: backgroundCount, footer: footer, queued: screenQueued, mode: mode,
                    model: screenModel, effort: screenEffort)
    }

    /// The terminal opened another conversation: find the transcript again now.
    func terminalSwitched() async {
        await reader.commandSent()
    }

    func readScreen() async {
        guard let state = await screenReader.read() else { return }
        show(state)
    }

    func assume(_ change: (inout ScreenState) -> Void) {
        var state = screen
        change(&state)
        show(state)
    }

    private func show(_ read: ScreenState) {
        let state = read.shown(over: screen)
        let signedIn = signIn != nil && state.signIn == nil
        let progress = TurnActivity.progress(in: state.working ? state.status : nil)
        if state.working != working || progress != shownProgress {
            shownProgress = progress
            movedAt = .now
        }
        set(\.working, state.working)
        set(\.status, state.working ? state.status : nil)
        set(\.prompt, state.prompt)
        set(\.signIn, state.signIn)
        set(\.notice, !state.working && state.prompt == nil && state.signIn == nil ? state.notice : nil)
        set(\.waiting, state.prompt == nil ? state.waiting : nil)
        // A sign-in that ended may have changed the account, and with it the plan.
        if signedIn { extras.signInEnded(conversationID: conversationID) }
        set(\.suggestion, state.suggestion)
        set(\.screenTail, state.tail)
        set(\.activeAgents, state.activeAgents)
        set(\.backgroundCount, state.backgroundCount)
        set(\.footer, state.footer)
        set(\.screenQueued, state.queued)
        input.syncQueued(state.queued)
        set(\.mode, state.mode)
        if let model = state.model { set(\.screenModel, model) }
        if let effort = state.effort { set(\.screenEffort, effort) }
        settlePicks()
        input.updateBlocked()
    }

    /// Rereads slash commands at most once a minute, so new skills on the host show up.
    func refreshCommands() { Task { await extras.readCommands() } }
    func refreshUsage() { extras.refresh(conversationID: conversationID) }

    /// Writes only a changed value. Every write redraws the views that read the property, even
    /// of the same value.
    private func set<Value: Equatable>(_ property: ReferenceWritableKeyPath<Conversation, Value>, _ value: Value) {
        if self[keyPath: property] != value { self[keyPath: property] = value }
    }

    // MARK: - Talking to the agent

    func send(_ text: String) async throws { try await input.send(text) }
    func enterCode(_ code: String) async { await input.enterCode(code) }
    /// When the user last interrupted the agent, so stopping manually doesn't trigger a finished haptic.
    @ObservationIgnored private(set) var lastInterruptedAt: Date?

    func interrupt() async {
        lastInterruptedAt = .now
        await input.interrupt()
    }
    func sendQueuedNow(_ message: PendingMessage? = nil) async { await input.sendQueuedNow(message) }
    func deleteQueued(_ message: PendingMessage? = nil) async { await input.deleteQueued(message) }
    func choose(_ option: AgentPrompt.Option) async { await input.choose(option) }
    @discardableResult
    func answer(_ text: String, in option: AgentPrompt.Option, finishingForm: Bool = false) async -> Bool {
        await input.answer(text, in: option, finishingForm: finishingForm)
    }
    func setMode(_ target: AgentMode) async { await input.setMode(target) }
    func setModel(_ model: String) async {
        settlePicks()
        let title = models.first { $0.name == model }?.title ?? model
        // One already in use keeps its full name, as "Opus 5.5" rather than "Opus".
        if source.modelCommand(model) != nil, reportedModel?.lowercased().contains(model) != true {
            set(\.pickedModel, Picked(value: title, over: reportedModel))
        }
        await input.setModel(model)
    }
    func setEffort(_ level: String) async {
        settlePicks()
        if source.effortCommand(level) != nil, reportedEffort?.lowercased() != level {
            set(\.pickedEffort, Picked(value: level.capitalized, over: reportedEffort))
        }
        await input.setEffort(level)
    }
    func nextModel() async { await input.nextModel() }
    func press(_ key: String) async { await input.press(key) }

    #if DEBUG
    /// The made-up transcript demo mode shows; see `loadDemo`.
    @ObservationIgnored var demo: DemoTranscript?
    func showPending(_ text: String) { input.demoPending(text) }
    #endif
}

enum ConversationSheet: String, Identifiable {
    case settings
    var id: String { rawValue }
}

extension Optional where Wrapped == Conversation.Picked {
    /// The picked value while the agent still reports what it did when it was picked.
    func shown(over reported: String?) -> String? {
        if let pick = self, pick.over == reported { return pick.value }
        return reported
    }
}
