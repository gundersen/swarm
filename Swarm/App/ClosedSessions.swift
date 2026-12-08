import Foundation

/// A session ended from the app, kept so Reopen Closed Session can start it again: the same
/// name and folder, and its agent on the same conversation. What else ran in it is gone.
struct ClosedSession: Equatable {
    let host: String
    let name: String
    let path: String
    /// Typed into the new session's shell, or nil for a plain shell.
    let run: String?

    /// Nil for a session on its own tmux socket, which the app doesn't start.
    init?(_ s: TmuxSession) {
        guard s.socket == nil else { return nil }
        host = s.host
        name = s.name
        path = s.path
        // An agent that hasn't registered its conversation yet reports an empty id: start it fresh.
        let conversation = s.run?.conversation ?? ""
        run = (conversation.isEmpty ? nil : s.agent?.resumeCommand(conversation: conversation)) ?? s.agent?.command
    }

    init(host: String, name: String, path: String, run: String?) {
        self.host = host
        self.name = name
        self.path = path
        self.run = run
    }
}

/// The sessions ended in this run of the app, newest last.
struct ClosedSessions {
    static let limit = 20
    private(set) var items: [ClosedSession] = []

    mutating func push(_ s: ClosedSession) {
        items.removeAll { $0.host == s.host && $0.name == s.name }
        items.append(s)
        if items.count > Self.limit { items.removeFirst(items.count - Self.limit) }
    }

    mutating func pop() -> ClosedSession? { items.popLast() }

    /// What the end dialog says is running: the agent, or a program other than the shell.
    static func running(in s: TmuxSession) -> String? {
        if let agent = s.agent { return agent.name }
        let command = s.command.trimmingCharacters(in: CharacterSet(charactersIn: "- "))
        let shells: Set<String> = ["zsh", "bash", "sh", "fish", "dash", "ksh", "tcsh", "login", "tmux", ""]
        return shells.contains(command.lowercased()) ? nil : command
    }
}
