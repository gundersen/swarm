import Foundation
import Testing
@testable import Swarm

/// Reopen Closed Session: what is kept when a session ends, how it starts again, and what the
/// end dialog names.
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

    private static func saved(_ s: TmuxSession, group: String? = nil) -> SessionRestore.Saved? {
        SessionRestore.saved([s], order: ["mini//x", s.id], placed: []) { _ in
            var m = Marks()
            if let group { m.group = Stamped<String?>(group, at: 1) }
            return m
        }.first
    }

    private static func closed(_ name: String, path: String = "~") -> ClosedSession {
        ClosedSession(host: "mini", saved: SessionRestore.Saved(name: name, path: path))
    }

    @Test func claudeResumesItsConversationInItsFolder() {
        let s = Self.saved(Self.session(command: "2.1.339", run: Self.run("claude", conversation: "b82dc085")))
        #expect(s?.resume == "claude --resume 'b82dc085'")
        #expect(s?.path == "~/Developer")
        #expect(s?.after == "mini//x")
    }

    @Test func aPlainShellReopensEmpty() {
        #expect(Self.saved(Self.session())?.resume == nil)
    }

    @Test func itKeepsItsGroup() {
        #expect(Self.saved(Self.session(), group: "Tests")?.group == "Tests")
    }

    @Test func aReopenTakesNoBootLock() {
        let script = SessionRestore.script([SessionRestore.Saved(name: "api", path: "/src")], boot: nil)
        #expect(!script.contains("restored-"))
        #expect(script.contains("start '' 'api' '/src' ''"))
    }

    @Test func reopensNewestFirstWithoutDuplicates() {
        var list = ClosedSessions()
        list.push(Self.closed("a"))
        list.push(Self.closed("b"))
        list.push(Self.closed("a", path: "~/x"))
        #expect(list.pop()?.saved.path == "~/x")
        #expect(list.pop()?.saved.name == "b")
        #expect(list.pop() == nil)
    }

    @Test func keepsOnlyTheNewest() {
        var list = ClosedSessions()
        for n in 0..<(ClosedSessions.limit + 5) { list.push(Self.closed("s\(n)")) }
        #expect(list.items.count == ClosedSessions.limit)
        #expect(list.items.first?.saved.name == "s5")
    }

    @Test func theDialogNamesWhatIsRunning() {
        #expect(ClosedSessions.running(in: Self.session(command: "2.1.339", run: Self.run("claude", conversation: "x"))) == "Claude Code")
        #expect(ClosedSessions.running(in: Self.session(command: "node")) == "node")
        #expect(ClosedSessions.running(in: Self.session(command: "-zsh")) == nil)
    }
}
