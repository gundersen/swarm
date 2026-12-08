import SwiftUI

/// Which agent: the id every plugin, scan line and cache entry uses.
struct AgentKind: RawRepresentable, Codable, Hashable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ rawValue: String) { self.rawValue = rawValue }
}

/// A coding agent: how to spot it in a tmux pane, read its screen and follow its
/// conversation. Everything past spotting is optional.
protocol AgentPlugin: Sendable {
    var kind: AgentKind { get }
    /// The product's name, e.g. "Claude Code".
    var name: String { get }
    /// The name used in a sentence, e.g. "Reply to Claude".
    var shortName: String { get }
    /// The command that starts it, e.g. "claude".
    var command: String { get }
    var mark: AgentMark { get }

    /// Whether the pane's foreground process is this agent.
    func matches(process: String) -> Bool
    /// Run on every host in each scan; prints one line per live agent run:
    /// `@A~|~<kind>~|~<pid>~|~<parent pid>~|~<status>~|~<conversation id>~|~<tmux pane, e.g. cli:@4.%4>~|~<name>~|~<title as a JSON string, base64>~|~<ISO date of the last message>`.
    /// Nil for an agent with no registry; then only its process identifies it.
    var scanScript: String? { get }

    /// Reads the screen: working, the latest news, a question waiting.
    func read(screen lines: [String]) -> AgentScreen
    /// The agent's suggested reply, from the screen with its styles (escape codes).
    func suggestion(styled lines: [String]) -> String?
    /// The screen without chrome that changes by itself (input box, status line);
    /// what counts as news.
    func content(of lines: [String]) -> [String]
    /// What the agent is doing, from its registry status and its screen.
    func state(status: String?, screen: AgentScreen) -> AgentState
    /// The keys that pick `option` in the agent's menu.
    func keys(choosing option: AgentPrompt.Option, in prompt: AgentPrompt) -> [String]
    /// The choice that sends a form's answers from its review. Nil leaves the form for the
    /// user to submit.
    func submitChoice(inReview prompt: AgentPrompt) -> AgentPrompt.Option?
    /// Lowercased text that is never news, even after the agent quits (a resume hint),
    /// matched anywhere in a line.
    var boilerplate: [String] { get }
    /// The lines under the input box as the app shows them, given the subagents the
    /// transcript has running.
    func footer(_ lines: [String], runningAgents: [BackgroundTask], now: Date) -> [String]

    /// The command that starts the agent again on a saved conversation, for Reopen Closed Session.
    func resumeCommand(conversation: String) -> String?
    /// How to follow the agent's conversation, or nil to show only its terminal.
    var transcripts: (any TranscriptSource)? { get }
}

/// An agent's mark: a system symbol or a custom drawing, in the surrounding text color.
struct AgentMark: Sendable {
    private let draw: @Sendable (CGFloat) -> Image

    static func symbol(_ name: String) -> AgentMark { AgentMark { _ in Image(systemName: name) } }
    static func drawn(_ draw: @escaping @Sendable (CGFloat) -> Image) -> AgentMark { AgentMark(draw: draw) }

    func image(size: CGFloat) -> Image { draw(size) }

    func view(size: CGFloat) -> some View { draw(size).font(.system(size: size)) }
}

extension AgentPlugin {
    var scanScript: String? { nil }
    var transcripts: (any TranscriptSource)? { nil }
    var boilerplate: [String] { [] }
    func resumeCommand(conversation: String) -> String? { nil }

    func read(screen lines: [String]) -> AgentScreen {
        AgentScreen(headline: ScreenText.lastProse(lines))
    }
    func suggestion(styled lines: [String]) -> String? { nil }
    func content(of lines: [String]) -> [String] { lines }
    func submitChoice(inReview prompt: AgentPrompt) -> AgentPrompt.Option? { nil }
    func footer(_ lines: [String], runningAgents: [BackgroundTask], now: Date) -> [String] { lines }
    /// Most menus take the choice's number; one without numbers is walked with the arrows.
    func keys(choosing option: AgentPrompt.Option, in prompt: AgentPrompt) -> [String] {
        if option.key.isEmpty || prompt.cursorInField { return prompt.arrowKeys(to: option) }
        return prompt.needsEnter ? [option.key, "Enter"] : [option.key]
    }

    func state(status: String?, screen: AgentScreen) -> AgentState {
        if screen.prompt != nil || screen.signIn != nil { return .needsYou }
        if screen.working { return .working }
        return .idle
    }
}
