import Foundation
import Observation
import SwiftUI

/// What input needs of the conversation's screen: the screen as shown, a fresh read of it,
/// and a way to show at once what keys just sent will change.
@MainActor
protocol ScreenShowing: AnyObject {
    var screen: ScreenState { get }
    func readScreen() async
    /// Shows the screen with `change` until the next read shows it as it is.
    func assume(_ change: (inout ScreenState) -> Void)
}

/// Why a message from the composer couldn't be delivered to the agent.
enum AgentSendError: Error, Equatable {
    case promptOpen

    var message: String {
        switch self {
        case .promptOpen:
            "Answer or cancel the prompt first. Your message is back in the field."
        }
    }
}

/// The input half of a conversation: messages, answers, menu choices, modes and queue recalls,
/// sent through the agent's pane one at a time, and the messages still on their way.
@MainActor
@Observable
final class AgentInput {
    private enum Timing {
        static let afterCode: Duration = .milliseconds(500)
        /// Between the interrupt and Enter, on the host: the agent needs a moment to put the queue back.
        static let interruptToEnter: Double = 0.7
        /// How long to wait for the agent to stop working after an interrupt, or to start working
        /// after sending a promoted message, before re-queueing the remaining messages.
        static let waitForIdle: Duration = .milliseconds(2500)
        static let waitForWorking: Duration = .milliseconds(3000)
        static let initialStateWait: Duration = .milliseconds(400)
        static let pollStep: Duration = .milliseconds(250)
        /// The longest the queue shows as sending when the agent doesn't take it up.
        static let sendingQueued: Duration = .seconds(10)
        static let afterChoice: Duration = .milliseconds(400)
        static let afterKey: Duration = .milliseconds(300)
        static let afterStep: Duration = .milliseconds(350)
        static let menuKeyPause: Double = 0.1
        /// For the agent to draw its recalled queue, or a box after erasing or Enter.
        static let afterRecall: Duration = .milliseconds(400)
        static let afterErase: Duration = .milliseconds(200)
        static let afterEnter: Duration = .milliseconds(600)
    }

    /// Messages sent from here that the transcript doesn't show yet.
    private(set) var pending: PendingMessages
    /// An answer to the question card is on its way.
    private(set) var isAnswering = false
    /// The queued message currently being sent now, if any.
    private(set) var sendingQueuedID: PendingMessage.ID?
    /// Send Now is on its way for a queued message.
    var sendingQueued: Bool { sendingQueuedID != nil }
    /// A message didn't get through: the send failed, or the agent idles with it unread because
    /// a terminal menu took the keys. Shown as a dot on the terminal button.
    private(set) var blocked = false

    /// The pane keys go to, which the transcript's registry names.
    @ObservationIgnored var pane: PaneInput
    /// The screen input reads and waits on: the conversation, which owns this.
    @ObservationIgnored weak var screen: (any ScreenShowing)?
    @ObservationIgnored private var sendFailed = false
    /// The latest send; each send waits for the one before, so messages go out in order.
    @ObservationIgnored private var lastSend: Task<Void, Never>?
    private let source: any TranscriptSource
    private let agent: any AgentPlugin
    private let reader: TranscriptReader

    init(pane: PaneInput, agent: any AgentPlugin, source: any TranscriptSource, reader: TranscriptReader) {
        self.pane = pane
        self.agent = agent
        self.source = source
        self.reader = reader
        pending = PendingMessages { [source] in source.textForMatching($0) }
    }

    private var shown: ScreenState { screen?.screen ?? ScreenState() }

    private func readScreen() async { await screen?.readScreen() }

    // MARK: - Pending messages

    /// Whether any arrival in `arrivals` settles a currently pending message.
    func wouldSettle(_ arrivals: [TranscriptArrival]) -> Bool {
        pending.wouldSettle(arrivals)
    }

    /// Settles pending messages that arrived in the transcript.
    func settle(_ arrivals: [TranscriptArrival]) {
        for arrival in arrivals where !pending.isEmpty { pending.settle(with: arrival) }
        updateBlocked()
    }

    func splitMerged(_ text: String) -> [String]? { pending.splitMerged(text) }

    func markTookPlace(_ ids: [String]) { pending.markTookPlace(ids) }

    /// Forgets what was on its way, for a transcript that started over.
    func reset(keepingMessages: Bool) {
        pending.reset(keepingMessages: keepingMessages)
    }

    func updateBlocked() {
        let now = sendFailed || !shown.working && pending.hasStuck(now: .now)
        if now != blocked { blocked = now }
    }

    /// Reconciles queued messages visible on the agent's screen when no queue operation is mid-flight.
    func syncQueued(_ queued: [String]) {
        guard !sendingQueued, !isAnswering else { return }
        pending.syncFromScreen(queued)
    }

    // MARK: - Sending

    enum SendAction: Equatable {
        case sendToPane
        case answerFreeText(AgentPrompt.Option)
        case blockedByPrompt
    }

    /// Decides what a send should do against the live prompt on screen. Typing into a modal menu
    /// without a free-text row drops the keys in the terminal while leaving a fake sent bubble.
    nonisolated static func sendAction(isCommand: Bool, prompt: AgentPrompt?) -> SendAction {
        guard let prompt else { return .sendToPane }
        if prompt.allowsTyping { return .sendToPane }
        if !isCommand, let other = prompt.options.first(where: \.isFreeText) {
            return .answerFreeText(other)
        }
        return .blockedByPrompt
    }

    /// Sends a message or command through the pane. Reads the live screen inside the send queue
    /// before typing so a newly opened survey or prompt never swallows a message as a fake sent bubble.
    /// `queued` says it waits its turn, for messages put back in the agent's queue: going in
    /// behind one the agent hasn't started on yet, they read the screen as idle and lost their label.
    func send(_ text: String, queued: Bool? = nil) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let isCommand = source.isCommand(trimmed)
        let optimistic: PendingMessage?
        if !isCommand, shown.prompt == nil || shown.prompt?.allowsTyping == true {
            let echo = PendingMessage(text: trimmed, queued: queued ?? shown.working)
            withAnimation(Motion.quick) { pending.add(echo) }
            optimistic = echo
        } else {
            optimistic = nil
        }
        try await serialized {
            await readScreen()
            switch Self.sendAction(isCommand: isCommand, prompt: shown.prompt) {
            case .answerFreeText(let other):
                if let optimistic { pending.remove(optimistic.id) }
                if await answerUnlocked(trimmed, in: other, finishingForm: true, refresh: false) { return }
                if shown.prompt != nil {
                    throw sendFailed ? CancellationError() : AgentSendError.promptOpen
                }
                let echo = PendingMessage(text: trimmed, queued: queued ?? shown.working)
                withAnimation(Motion.quick) { pending.add(echo) }
                try await sendToPane(trimmed, isCommand: isCommand, echoID: echo.id)
            case .blockedByPrompt:
                if let optimistic { pending.remove(optimistic.id) }
                throw AgentSendError.promptOpen
            case .sendToPane:
                let echoID: PendingMessage.ID?
                if let optimistic {
                    echoID = optimistic.id
                } else if !isCommand {
                    let echo = PendingMessage(text: trimmed, queued: queued ?? shown.working)
                    withAnimation(Motion.quick) { pending.add(echo) }
                    echoID = echo.id
                } else {
                    echoID = nil
                }
                try await sendToPane(trimmed, isCommand: isCommand, echoID: echoID)
            }
        }
    }

    private func sendToPane(_ text: String, isCommand: Bool, echoID: PendingMessage.ID?) async throws {
        do {
            try await type(text, isCommand: isCommand)
            sendFailed = false
        } catch {
            if let echoID { pending.remove(echoID) }
            sendFailed = true
            updateBlocked()
            throw error
        }
        if isCommand { await reader.commandSent(text) }
        await readScreen()
    }

    /// Runs `body` after any prior send finishes, so pane keys never interleave.
    private func serialized<T>(_ body: () async throws -> T) async rethrows -> T {
        let previous = lastSend
        let (done, finish) = AsyncStream<Void>.makeStream()
        lastSend = Task { for await _ in done {} }
        defer { finish.finish() }
        await previous?.value
        return try await body()
    }

    /// Enters a sign-in code into the agent's waiting field.
    func enterCode(_ code: String) async {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await serialized {
            guard await runKeys({ try await $0.enterCode(trimmed) }) else { return }
            screen?.assume { $0.signIn = nil }
            try? await Task.sleep(for: Timing.afterCode)
            await readScreen()
        }
    }

    func press(_ key: String) async {
        await serialized {
            guard await runKeys({ try await $0.press(key) }) else { return }
            screen?.assume { $0.prompt = nil }
            try? await Task.sleep(for: Timing.afterKey)
            await readScreen()
        }
    }

    func interrupt() async { await press(source.interruptKey) }

    /// Sends one queued message now, the oldest without `message`, and leaves the rest queued in
    /// order. Interrupting the agent makes it take its whole queue, so with more than one queued,
    /// the queue is recalled and cleared first, the agent is interrupted until idle, only the chosen
    /// message is sent, and the remaining messages are re-queued only once the agent is working again.
    func sendQueuedNow(_ message: PendingMessage? = nil) async {
        guard !sendingQueued else { return }
        await serialized {
            let queued = pending.all.filter(\.queued)
            let chosen: PendingMessage?
            if let message {
                chosen = queued.first { $0.id == message.id }
            } else {
                chosen = queued.first
            }
            guard let chosen else { return }
            guard queued.count > 1, source.recallQueue(length: 1) != nil else {
                await sendAllQueuedNow(chosen.id)
                return
            }
            sendingQueuedID = chosen.id
            defer { endSendingQueued() }
            let rest = queued.filter { $0.id != chosen.id }
            guard await takeBackQueue(queued) else {
                await readScreen()
                return
            }
            guard await runKeys({ try await $0.press([source.interruptKey], pause: 0) }) else { return }
            await waitForWorking(false, timeout: Timing.waitForIdle)
            withAnimation(Motion.quick) { pending.promote(chosen.id) }
            let isCommand = source.isCommand(chosen.text)
            do {
                try await type(chosen.text, isCommand: isCommand)
                sendFailed = false
            } catch {
                sendFailed = true
                updateBlocked()
                return
            }
            if isCommand { await reader.commandSent(chosen.text) }
            await waitForWorking(true, timeout: Timing.waitForWorking)
            for m in rest where pending.contains(m.id) {
                do {
                    try await type(m.text, isCommand: false)
                    sendFailed = false
                } catch {
                    pending.remove(m.id)
                    sendFailed = true
                    updateBlocked()
                    break
                }
            }
            await readScreen()
        }
    }

    /// Send Now is done: the queue the screen shows now counts again. Its last read came while
    /// the sync was held, so a row the agent had already taken stayed until the screen next changed.
    private func endSendingQueued() {
        sendingQueuedID = nil
        syncQueued(shown.queued)
    }

    /// Interrupts the agent so it takes up the single queued message, then Enter in case it put
    /// the message back in its input box.
    /// Both keys go in one command, the pause on the host: two round trips and a wait here
    /// made it feel stuck over a phone link.
    private func sendAllQueuedNow(_ id: PendingMessage.ID) async {
        guard !sendingQueued else { return }
        // An agent that shows its queue and shows none has taken the message already: an
        // interrupt now would only stop its work.
        if agent.readsInputBox, let now = await screenReader.readAgentScreen(), now.input != nil, now.queued.isEmpty {
            await readScreen()
            return
        }
        sendingQueuedID = id
        defer { endSendingQueued() }
        guard await runKeys({ try await $0.press([source.interruptKey, "Enter"], pause: Timing.interruptToEnter) }) else {
            return
        }
        screen?.assume { $0.prompt = nil }
        await readScreen()
        let deadline = ContinuousClock.now + Timing.sendingQueued
        while ContinuousClock.now < deadline, pending.contains(id) {
            try? await Task.sleep(for: Timing.pollStep)
        }
    }

    /// Takes queued messages back: one, or all of them. The agent keeps one queue, so taking one
    /// back recalls them all and queues the rest again, in order.
    func deleteQueued(_ message: PendingMessage? = nil) async {
        await serialized {
            let queued = pending.all.filter(\.queued)
            let target = queued.isEmpty ? pending.all : queued
            guard !target.isEmpty else { return }
            let keep = message.map { m in target.filter { $0.id != m.id } } ?? []
            let remove = message.map { [$0.id] } ?? target.map(\.id)
            guard await takeBackQueue(target) else {
                await readScreen()
                return
            }
            withAnimation(Motion.quick) {
                for id in remove { pending.remove(id) }
            }
            for m in keep where pending.contains(m.id) {
                do {
                    try await type(m.text, isCommand: false)
                    sendFailed = false
                } catch {
                    pending.remove(m.id)
                    sendFailed = true
                    updateBlocked()
                    break
                }
            }
            await readScreen()
        }
    }

    /// Waits for `shown.working` to reach `target`, polling the screen up to `timeout`.
    private func waitForWorking(_ target: Bool, timeout: Duration) async {
        let deadline = ContinuousClock.now + timeout
        try? await Task.sleep(for: Timing.initialStateWait)
        await readScreen()
        while shown.working != target, ContinuousClock.now < deadline {
            try? await Task.sleep(for: Timing.pollStep)
            await readScreen()
        }
    }

    /// Backspace count to clear a recalled queue, with margin for newlines and pasted tokens.
    // MARK: - The input box

    private var screenReader: ScreenReader { ScreenReader(host: pane.host, tmux: pane.tmux, agent: agent) }

    /// Types a message or command, then, for an agent whose box the app reads, checks it went:
    /// an Enter that lands while the agent redraws can be lost, leaving the message in the box
    /// to go out joined to the next one.
    private func type(_ text: String, isCommand: Bool) async throws {
        try await pane.send(text, isCommand: isCommand)
        guard agent.readsInputBox, !isCommand else { return }
        try? await Task.sleep(for: Timing.afterEnter)
        guard let box = await screenReader.readAgentScreen()?.input, Self.boxHolds(box, text) else { return }
        try await pane.press("Enter")
    }

    /// Whether the input box still shows the start of `text`, spacing aside, since the box wraps.
    nonisolated static func boxHolds(_ box: String, _ text: String) -> Bool {
        func squeezed(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let start = String(squeezed(text).prefix(40))
        return !start.isEmpty && squeezed(box).hasPrefix(start)
    }

    /// Takes the agent's queue back into its input box and empties the box. False when nothing
    /// was taken back, so the caller sends nothing.
    ///
    /// For an agent whose box the app reads, Up goes only when the screen shows a queue, since
    /// with none it brings back the agent's history; and the box is erased by what it shows, read
    /// again until it's empty. A count from the app's own copies left part of a longer recall
    /// there, which went out with the next message. Other agents get the counted erase.
    private func takeBackQueue(_ messages: [PendingMessage]) async -> Bool {
        guard agent.readsInputBox else {
            var recalled = false
            return await runKeys({ recalled = try await $0.recallQueue(length: Self.recallLength(for: messages)) }) && recalled
        }
        guard let before = await screenReader.readAgentScreen(), let empty = before.input, !before.queued.isEmpty else {
            return false
        }
        var recalled = false
        guard await runKeys({ recalled = try await $0.pressRecall() }), recalled else { return false }
        var erased = false
        for _ in 0..<5 {
            try? await Task.sleep(for: erased ? Timing.afterErase : Timing.afterRecall)
            guard let box = await screenReader.readAgentScreen()?.input else { return false }
            if box.isEmpty || box == empty {
                // Empty before any erase: the agent hasn't drawn the queue yet.
                if erased { return true }
                continue
            }
            guard await runKeys({ try await $0.erase(box.count + 8) }) else { return false }
            erased = true
        }
        return false
    }

    nonisolated static func recallLength(for messages: [PendingMessage]) -> Int {
        messages.map { max($0.text.count, 32) }.reduce(0, +) + messages.count * 4 + 16
    }

    // MARK: - Menus

    /// Picks a menu choice with the keys the plugin gives.
    func choose(_ option: AgentPrompt.Option) async {
        await serialized {
            await chooseUnlocked(option)
        }
    }

    private func chooseUnlocked(_ option: AgentPrompt.Option, refresh: Bool = true) async {
        await answeringUnlocked(refresh: refresh) { prompt in
            guard let option = prompt.matching(option) else { return false }
            let keys = agent.keys(choosing: option, in: prompt)
            guard !keys.isEmpty else { return false }
            return await runKeys { try await $0.press(keys, pause: Timing.menuKeyPause) }
        }
    }

    /// Types an answer into the question's free-text row and submits it. False when it didn't
    /// go: the question closed, or another answer is on its way. `finishingForm`, for a message
    /// typed as the answer: when the question is one of several, the form goes in with it.
    @discardableResult
    func answer(_ text: String, in option: AgentPrompt.Option, finishingForm: Bool = false) async -> Bool {
        guard !text.isEmpty else { return false }
        return await serialized {
            await answerUnlocked(text, in: option, finishingForm: finishingForm, refresh: true)
        }
    }

    @discardableResult
    private func answerUnlocked(_ text: String, in option: AgentPrompt.Option, finishingForm: Bool, refresh: Bool) async -> Bool {
        guard !text.isEmpty, !isAnswering else { return false }
        isAnswering = true
        defer { isAnswering = false }
        if refresh { await readScreen() }
        guard let prompt = shown.prompt, let option = prompt.matching(option) else { return false }
        let inForm = prompt.inForm
        let moving = agent.keysToFocusFreeText(option, in: prompt)
        // Typing ticks a checkbox field, and Enter on it would untick it: its Submit row, under
        // it, moves on instead.
        let submit = prompt.isMultiSelect ? ["Down", "Enter"] : ["Enter"]
        guard await runKeys({ try await $0.answer(text, moving: moving, submit: submit) }) else { return false }
        try? await Task.sleep(for: Timing.afterChoice)
        await readScreen()
        if finishingForm, inForm { await submitFormUnlocked() }
        return true
    }

    /// Sends a form after one answer, the others left unanswered, as a message answers the whole
    /// form: Tab steps to the review, whose submit choice sends it.
    private func submitFormUnlocked() async {
        for _ in 0..<8 {
            guard let prompt = shown.prompt, prompt.inForm else { return }
            if prompt.isReview {
                if let submit = agent.submitChoice(inReview: prompt) {
                    let keys = agent.keys(choosing: submit, in: prompt)
                    if !keys.isEmpty, await runKeys({ try await $0.press(keys, pause: Timing.menuKeyPause) }) {
                        try? await Task.sleep(for: Timing.afterChoice)
                        await readScreen()
                    }
                }
                return
            }
            guard await runKeys({ try await $0.press("Tab") }) else { return }
            try? await Task.sleep(for: Timing.afterChoice)
            await readScreen()
        }
    }

    /// Runs one answer at a time against the screen as it is now, not as last polled: a stale
    /// cursor or a second tap once sent number keys into the free-text field. The card stays,
    /// marked busy, until the screen shows the next question or none.
    @discardableResult
    private func answeringUnlocked(refresh: Bool = true, _ send: (AgentPrompt) async -> Bool) async -> Bool {
        guard !isAnswering else { return false }
        isAnswering = true
        defer { isAnswering = false }
        if refresh { await readScreen() }
        guard let prompt = shown.prompt, await send(prompt) else { return false }
        try? await Task.sleep(for: Timing.afterChoice)
        await readScreen()
        return true
    }

    // MARK: - Settings

    /// Steps through the agent's modes until the footer shows `target`, as Shift-Tab does by
    /// hand; gives up after a full cycle when the agent doesn't offer it.
    func setMode(_ target: AgentMode) async {
        guard let key = source.modeKey else { return }
        for _ in 0..<AgentMode.allCases.count {
            if shown.mode == target { return }
            guard await runKeys({ try await $0.press(key) }) else { return }
            try? await Task.sleep(for: Timing.afterStep)
            await readScreen()
        }
    }

    func setModel(_ model: String) async {
        guard let command = source.modelCommand(model) else { return }
        try? await send(command)
    }

    /// Sets the effort by command, or by cycling until the footer shows it.
    func setEffort(_ level: String) async {
        if let command = source.effortCommand(level) {
            try? await send(command)
        } else if let key = source.effortCycleKey {
            for _ in 0..<max(source.effortLevels.count, 1) {
                if shown.effort?.lowercased() == level.lowercased() { return }
                guard await runKeys({ try await $0.press(key) }) else { return }
                try? await Task.sleep(for: Timing.afterStep)
                await readScreen()
            }
        }
    }

    func nextModel() async {
        guard let key = source.nextModelKey else { return }
        await press(key)
    }

    /// Sends keys through the pane; on failure marks the conversation blocked and returns false.
    private func runKeys(_ keys: (PaneInput) async throws -> Void) async -> Bool {
        do {
            try await keys(pane)
            sendFailed = false
            return true
        } catch {
            sendFailed = true
            updateBlocked()
            return false
        }
    }

    #if DEBUG
    /// Shows a message as pending without sending it, for demo mode.
    func demoPending(_ text: String) {
        withAnimation(Motion.quick) { pending.add(PendingMessage(text: text, queued: shown.working)) }
    }
    #endif
}
