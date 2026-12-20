import Foundation

/// What the conversation shows of the agent's terminal screen.
struct ScreenState: Equatable, Sendable {
    var working = false
    /// What the agent is doing right now, from its spinner ("Reading file…").
    var status: String?
    var prompt: AgentPrompt?
    var signIn: AgentSignIn?
    /// A warning or error printed only to the agent's terminal, such as a quota or rate limit.
    var notice: String?
    /// Another of the agent's conversations waiting on you, off screen.
    var waiting: String?
    /// The agent's suggested next message, shown dim in its empty input box.
    var suggestion: String?
    /// The last lines without blanks and borders, shown when the agent waits on something the
    /// prompt card can't read.
    var tail: [String] = []
    /// Subagents the agent's footer lists as running now.
    var activeAgents: [String] = []
    /// The agent's own count of background tasks.
    var backgroundCount = 0
    /// The lines under the agent's input box.
    var footer: [String] = []
    /// Queued messages shown above the agent's input box.
    var queued: [String] = []
    /// How freely the agent acts, from its footer.
    var mode: AgentMode?
    /// The model and effort from the footer, for agents without a status line.
    var model: String?
    var effort: String?

    /// This screen read over `shown`. A modal menu or permission dialog takes the input box's place,
    /// its border read as the box's, so the footer, queued messages and mode stay as they were before it.
    func shown(over shown: ScreenState) -> ScreenState {
        guard let prompt, !prompt.allowsTyping else { return self }
        var next = self
        next.footer = shown.footer
        next.queued = shown.queued
        next.mode = shown.mode
        return next
    }
}

/// Reads the agent's pane: captures it with styles, since a suggested reply is dim text in the
/// agent's input box, and reads the capture through the agent's plugin off the main actor.
struct ScreenReader: Sendable {
    private enum Limits {
        /// Tall surveys and wrapped subagent approval banners on narrow panes can exceed 60 lines.
        static let linesRead = 80
        static let tailLines = 10
    }

    let host: Host
    let tmux: TmuxCommand
    let agent: any AgentPlugin

    /// The command that captures the pane, which the transcript stream also runs.
    static func captureCommand(_ tmux: TmuxCommand) -> String { tmux.capturePane(styled: true, last: Limits.linesRead) }

    /// The screen now, or nil when the capture failed.
    func read() async -> ScreenState? {
        let agent = self.agent
        // A capture only reads the pane, so it may run again. The pool parses off the main actor.
        let capture = RemoteCommand(.line(Self.captureCommand(tmux)), retry: .idempotent) { Self.state(of: $0, agent: agent) }
        return try? await ConnectionPool.shared.run(capture, on: host)
    }

    /// The screen now as the plugin reads it, the input box included, or nil when the capture
    /// failed. For checks made while typing into the box.
    func readAgentScreen() async -> AgentScreen? {
        let agent = self.agent
        let capture = RemoteCommand(.line(Self.captureCommand(tmux)), retry: .idempotent) { out in
            agent.read(screen: out.split(separator: "\n", omittingEmptySubsequences: false).map { ScreenText.plain(String($0)) })
        }
        return try? await ConnectionPool.shared.run(capture, on: host)
    }

    /// A capture, from a read or the stream, read off the main actor: dozens of lines through the
    /// plugin's patterns on every poll.
    func read(_ capture: String) async -> ScreenState {
        let agent = self.agent
        return await Task.detached(priority: .userInitiated) { Self.state(of: capture, agent: agent) }.value
    }

    static func state(of capture: String, agent: any AgentPlugin) -> ScreenState {
        let styled = capture.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let lines = styled.map(ScreenText.plain)
        let screen = agent.read(screen: lines)
        let tail = lines.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.unicodeScalars.allSatisfy { "─━│┃╭╮╰╯ ".unicodeScalars.contains($0) } }
            .suffix(Limits.tailLines)
        let status = screen.status?.trimmingCharacters(in: .whitespaces)
        return ScreenState(
            working: screen.working, status: status?.isEmpty == false ? status : nil,
            prompt: screen.prompt, signIn: screen.signIn, notice: screen.notice, waiting: screen.waiting,
            suggestion: agent.suggestion(styled: styled), tail: Array(tail),
            activeAgents: screen.activeAgents, backgroundCount: screen.backgroundCount,
            footer: screen.footer, queued: screen.queued, mode: screen.mode, model: screen.model, effort: screen.effort)
    }
}
