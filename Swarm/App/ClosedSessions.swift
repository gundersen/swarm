import Foundation

/// A session ended from the app, kept so Reopen Closed Session can start it again as the restore
/// after a reboot would: in its folder, its agent on the same conversation, with its group, tag,
/// icon and place in the list. What else ran in it is gone.
struct ClosedSession: Equatable {
    let host: String
    let saved: SessionRestore.Saved
}

/// The sessions ended in this run of the app, newest last.
struct ClosedSessions {
    static let limit = 20
    private(set) var items: [ClosedSession] = []

    mutating func push(_ s: ClosedSession) {
        items.removeAll { $0.host == s.host && $0.saved.id(host: $0.host) == s.saved.id(host: s.host) }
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
