import Foundation
import Testing
@testable import Swarm

/// Sessions started again after their machine restarted.
@MainActor
struct SessionRestoreTests {
    private static func session(_ name: String, path: String = "/src/app", agent: AgentKind? = nil) -> TmuxSession {
        var s = TmuxSession(host: "mini", socket: nil, name: name, windows: 1, attached: false, activity: .now,
                            created: .now, command: agent == nil ? "zsh" : "claude", path: path, tail: [])
        if let agent {
            s.run = AgentRun(kind: agent, pid: 1, conversation: "c-\(name)", status: "idle", pane: "%1")
        }
        return s
    }

    private static func saved(_ names: String...) -> [SessionRestore.Saved] {
        names.map { SessionRestore.Saved(name: $0, path: "/src/app") }
    }

    @Test func sessionsLostToARestartComeBackOnce() {
        let restore = SessionRestore(file: nil)
        #expect(restore.note(host: "mini", boot: "100", sessions: Self.saved("api", "web")).isEmpty)
        // Closed by hand on the same boot: kept closed.
        #expect(restore.note(host: "mini", boot: "100", sessions: Self.saved("api", "web", "docs")).isEmpty)
        // The machine restarted and a session was started by hand since: the rest come back.
        let lost = restore.note(host: "mini", boot: "200", sessions: Self.saved("web"))
        #expect(lost.map(\.name) == ["api", "docs"])
        #expect(restore.note(host: "mini", boot: "200", sessions: []).isEmpty)
    }

    @Test func aScanWithoutABootKeepsNothing() {
        let restore = SessionRestore(file: nil)
        #expect(restore.note(host: "mini", boot: nil, sessions: Self.saved("api")).isEmpty)
        #expect(restore.machines.isEmpty)
    }

    @Test func savedSessionsResumeTheirAgentAndKeepTheirMarks() {
        let found = [Self.session("shell"), Self.session("agent", agent: AgentKind("claude"))]
        var marks = Marks()
        marks.group = Stamped("Work", at: 5)
        let saved = SessionRestore.saved(found, order: ["mini//agent", "mini//shell"], placed: ["mini//shell"]) {
            $0 == "mini//agent" ? marks : Marks()
        }
        #expect(saved.map(\.name) == ["agent", "shell"])
        #expect(saved[0].resume == "claude --resume 'c-agent'")
        #expect(saved[0].group == "Work")
        #expect(saved[0].after == nil)
        #expect(saved[1].resume == nil)
        #expect(saved[1].after == "mini//agent")
        #expect(saved[1].placed)
    }

    @Test func startedSessionsArriveOnce() {
        let restore = SessionRestore(file: nil)
        restore.started(Self.saved("api"), host: "mini")
        #expect(restore.arrived([Self.session("web")]).isEmpty)
        #expect(restore.arrived([Self.session("api")]).map(\.id) == ["mini//api"])
        #expect(restore.arrived([Self.session("api")]).isEmpty)
    }

    @Test func aSessionGoesBackAfterTheOneItFollowed() {
        #expect(SessionRestore.order(["a", "b"], putting: "x", after: "a") == ["a", "x", "b"])
        #expect(SessionRestore.order(["a", "b"], putting: "x", after: nil) == ["x", "a", "b"])
        #expect(SessionRestore.order(["a", "b"], putting: "x", after: "gone") == ["x", "a", "b"])
    }

    @Test func theScriptStartsEachSessionOnceForTheBoot() {
        var api = SessionRestore.Saved(name: "api's", path: "/src/my app")
        api.resume = "claude --resume 'c1'"
        let script = SessionRestore.script([api], boot: "200")
        #expect(script.contains(#"mkdir "$st/restored-"'200'"#))
        #expect(script.contains(#"start '' 'api'\''s' '/src/my app' 'claude --resume '\''c1'\'''"#))
        let parse = SessionRestore.command([api], host: "mini", boot: "200").parse
        #expect(parse("@R~|~~|~api's\n@R~|~work~|~b\nnoise") == ["mini//api's", "mini/work/b"])
    }

    @Test func theScanReadsTheBoot() {
        #expect(HostScan.boot(in: "@K~|~missing\n@B~|~1796337029\nx") == "1796337029")
        #expect(HostScan.boot(in: "x") == nil)
    }
}
