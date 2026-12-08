import Foundation
import Testing
@testable import Swarm

/// Reopen Closed Session: what is kept when a session ends, and what the end dialog names.
struct ClosedSessionsTests {
    private static func session(_ name: String = "padi", command: String = "zsh", socket: String? = nil,
                                run: AgentRun? = nil) -> TmuxSession {
        var s = TmuxSession(host: "mini", socket: socket, name: name, windows: 1, attached: false,
                            activity: .now, created: .now, command: command, path: "~/Developer", tail: [])
        s.run = run
        return s
    }

    private static func run(_ kind: String, conversation: String) -> AgentRun {
        AgentRun(kind: AgentKind(kind), pid: 1, conversation: conversation, status: "idle", pane: "%1")
    }

    @Test func claudeResumesItsConversation() {
        let closed = ClosedSession(Self.session(command: "2.1.339", run: Self.run("claude", conversation: "b82dc085")))
        #expect(closed?.run == "claude --resume 'b82dc085'")
        #expect(closed?.path == "~/Developer")
    }

    @Test func codexAndPiResumeTheirs() {
        #expect(ClosedSession(Self.session(command: "codex", run: Self.run("codex", conversation: "c1")))?.run == "codex resume 'c1'")
        #expect(ClosedSession(Self.session(command: "pi", run: Self.run("pi", conversation: "p1")))?.run == "pi --session 'p1'")
    }

    @Test func anAgentWithNoConversationYetStartsFresh() {
        #expect(ClosedSession(Self.session(command: "2.1.339", run: Self.run("claude", conversation: "")))?.run == "claude")
    }

    @Test func aPlainShellReopensEmpty() {
        #expect(ClosedSession(Self.session())?.run == nil)
    }

    @Test func aSessionOnItsOwnSocketIsNotKept() {
        #expect(ClosedSession(Self.session(socket: "other")) == nil)
    }

    @Test func reopensNewestFirstWithoutDuplicates() {
        var list = ClosedSessions()
        list.push(ClosedSession(host: "mini", name: "a", path: "~", run: nil))
        list.push(ClosedSession(host: "mini", name: "b", path: "~", run: nil))
        list.push(ClosedSession(host: "mini", name: "a", path: "~/x", run: nil))
        #expect(list.pop()?.path == "~/x")
        #expect(list.pop()?.name == "b")
        #expect(list.pop() == nil)
    }

    @Test func keepsOnlyTheNewest() {
        var list = ClosedSessions()
        for n in 0..<(ClosedSessions.limit + 5) { list.push(ClosedSession(host: "mini", name: "s\(n)", path: "~", run: nil)) }
        #expect(list.items.count == ClosedSessions.limit)
        #expect(list.items.first?.name == "s5")
    }

    @Test func theDialogNamesWhatIsRunning() {
        #expect(ClosedSessions.running(in: Self.session(command: "2.1.339", run: Self.run("claude", conversation: "x"))) == "Claude Code")
        #expect(ClosedSessions.running(in: Self.session(command: "node")) == "node")
        #expect(ClosedSessions.running(in: Self.session(command: "-zsh")) == nil)
    }
}
