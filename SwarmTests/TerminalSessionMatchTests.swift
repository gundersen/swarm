import Foundation
import Testing
@testable import Swarm

/// A terminal belongs to one tmux session, not to its name: one closed and started again by
/// the same name gets a new terminal.
@MainActor
struct TerminalSessionMatchTests {
    private let host = Host(name: "mini", address: "mini", user: "me")

    private func session(created: Date) -> TmuxSession {
        TmuxSession(host: "mini", socket: nil, name: "api", windows: 1, attached: false, activity: created,
                    created: created, command: "zsh", path: "/tmp", tail: [])
    }

    @Test func aSessionStartedAgainByItsNameGetsANewTerminal() {
        let registry = TerminalRegistry()
        let first = session(created: Date(timeIntervalSince1970: 1_000))
        let terminal = registry.terminal(for: first, host: host, fontSize: 13)
        #expect(registry.terminal(for: first, host: host, fontSize: 13) === terminal)
        let again = session(created: Date(timeIntervalSince1970: 1_600))
        let next = registry.terminal(for: again, host: host, fontSize: 13)
        #expect(next !== terminal)
        #expect(registry.terminal(for: again, host: host, fontSize: 13) === next)
        registry.close(first.id)
    }

    @Test func aTerminalThatStartedItsSessionTakesTheFirstOneListed() {
        let registry = TerminalRegistry()
        let (terminal, _) = registry.newSession(name: "api", directory: nil, host: host, fontSize: 13)
        let listed = session(created: Date(timeIntervalSince1970: 2_000))
        #expect(registry.terminal(for: listed, host: host, fontSize: 13) === terminal)
        #expect(terminal.created == listed.created)
        registry.close(listed.id)
    }
}
