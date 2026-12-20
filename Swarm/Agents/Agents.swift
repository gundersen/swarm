import Foundation

/// Every agent Swarm knows. A new agent is a folder in Agents/ and a line here.
enum Agents {
    static let all: [any AgentPlugin] = [
        TerminalAgent(kind: AgentKind("aider"), name: "Aider", command: "aider", symbol: "wand.and.stars"),
        AntigravityPlugin(),
        ClaudePlugin(),
        CodexPlugin(),
        DesertAntPlugin(),
        PiPlugin(),
    ]

    private static let byKind = Dictionary(uniqueKeysWithValues: all.map { ($0.kind, $0) })

    static func plugin(_ kind: AgentKind) -> (any AgentPlugin)? { byKind[kind] }

    /// Whose run a scan line reports: the agent that runs inside `kind` on `provider`, if one
    /// does, else `kind` itself.
    static func kind(of kind: AgentKind, provider: String) -> AgentKind {
        guard !provider.isEmpty else { return kind }
        return all.first { $0.runsInside?.agent == kind && $0.runsInside?.provider == provider }?.kind ?? kind
    }

    /// Every agent's boilerplate, since a pane keeps showing it after its agent quits.
    static let boilerplate = all.flatMap(\.boilerplate)

    /// The agent a pane's foreground process is, if any.
    static func plugin(forProcess process: String) -> (any AgentPlugin)? {
        all.first { $0.matches(process: process) }
    }
}

/// An agent that is spotted and labeled but shown only as its terminal.
struct TerminalAgent: AgentPlugin {
    let kind: AgentKind
    let name: String
    let command: String
    let symbol: String
    var shortName: String { name }
    var mark: AgentMark { .symbol(symbol) }

    func matches(process: String) -> Bool { process.lowercased().hasPrefix(command) }
}
