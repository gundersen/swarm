import Foundation
import Testing
@testable import Swarm

/// The scan's output, read back into sessions, agent runs and the state log's lines.
struct HostScanTests {
    private static let s = "~|~"

    private static func b64(_ text: String) -> String { Data(text.utf8).base64EncodedString() }

    /// A session line as the scan prints it: socket, the list-sessions fields less the pane pid,
    /// busy, the screen's tail in base64, and the branch.
    private static func sessionLine(socket: String = "", name: String, command: String = "zsh", path: String = "/Users/me/web",
                                    busy: Bool = false, tail: [String] = ["$ "], branch: String = "") -> String {
        [socket, name, "1", "0", "1700000100", "1700000000", command, path, busy ? "1" : "0",
         b64(tail.joined(separator: "\n")), branch].joined(separator: s)
    }

    private static func paneLine(socket: String = "", pane: String, session: String, pid: Int, active: Bool = true) -> String {
        ["@P", socket, pane, session, String(pid), active ? "11" : "10"].joined(separator: s)
    }

    private static func agentLine(pid: Int, ppid: Int, status: String = "busy", conversation: String = "c-1",
                                  tmux: String, name: String = "", title: String = "", last: String = "", reply: String = "") -> String {
        ["@A", "claude", String(pid), String(ppid), status, conversation, tmux, name, title, last, reply].joined(separator: s)
    }

    @Test func readsSessionFields() {
        let out = Self.sessionLine(name: "web", command: "vim", busy: true, tail: ["one", "two"], branch: "main")
        let sessions = HostScan.parse(out, host: "mini")
        #expect(sessions.count == 1)
        let web = sessions[0]
        #expect(web.id == "mini//web")
        #expect(web.socket == nil)
        #expect(web.windows == 1)
        #expect(web.attached == false)
        #expect(web.activity == Date(timeIntervalSince1970: 1_700_000_100))
        #expect(web.created == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(web.command == "vim")
        #expect(web.path == "/Users/me/web")
        #expect(web.busy == true)
        #expect(web.tail == ["one", "two"])
        #expect(web.branch == "main")
        #expect(web.screenDigest == HostScan.screenHash(web))
    }

    @Test func keepsTheSocketAndDropsAnEmptyBranch() {
        let sessions = HostScan.parse(Self.sessionLine(socket: "work", name: "api"), host: "mini")
        #expect(sessions.first?.socket == "work")
        #expect(sessions.first?.id == "mini/work/api")
        #expect(sessions.first?.branch == nil)
    }

    @Test func skipsMalformedLines() {
        let out = ["garbage", "a~|~b", Self.sessionLine(name: ""), "@P~|~short", "@A~|~claude~|~notapid"].joined(separator: "\n")
        #expect(HostScan.parse(out, host: "mini").isEmpty)
    }

    /// Claude Code at the folder trust check, before it's in its registry: the scan's line has
    /// no status or conversation, and the session still has Claude, for the conversation view.
    @Test func readsAClaudeRunNotRegisteredYet() {
        let out = [Self.sessionLine(name: "web", command: "2.1.337"),
                   Self.paneLine(pane: "%20", session: "web", pid: 400),
                   "@A~|~claude~|~401~|~400~|~~|~~|~web:@20.%20~|~~|~~|~~|~"].joined(separator: "\n")
        let web = HostScan.parse(out, host: "mini").first
        #expect(web?.run?.kind == AgentKind("claude"))
        #expect(web?.run?.conversation == "")
        #expect(web?.hasConversation == true)
    }

    /// agy after Agent View opened another conversation in its terminal: the scan names the one
    /// the process started with, from its log, and that one's title.
    @Test func agyKnowsTheConversationItStartedWith() {
        func session(open: String, home: String, title: String) -> TmuxSession? {
            let out = [Self.sessionLine(name: "kernels-inkling", command: "agy"),
                       Self.paneLine(pane: "%59", session: "kernels-inkling", pid: 900),
                       ["@A", "antigravity", "901", "900", "idle", open, "kernels-inkling:@59.%59", "", "", "", "", "",
                        home, title.isEmpty ? "" : Self.b64("\"\(title)\"")].joined(separator: Self.s)]
                .joined(separator: "\n")
            return HostScan.parse(out, host: "mini").first
        }
        let away = session(open: "ba71d583", home: "07c9427f", title: "Execute Kernels Inkling Briefing")
        #expect(away?.run?.home == "07c9427f")
        #expect(away?.run?.homeTitle == "Execute Kernels Inkling Briefing")
        #expect(away?.run?.awayFromHome == true)
        #expect(session(open: "07c9427f", home: "07c9427f", title: "")?.run?.awayFromHome == false)
        // An older scan, or a process whose log has no conversation yet, names none.
        #expect(session(open: "07c9427f", home: "", title: "")?.run?.awayFromHome == false)
    }

    /// Switching agy back checks the screen before each key: Escape outside Agent View's list
    /// would cancel the turn, and Enter on a row that only mentions the title opens another.
    @Test func agySwitchesBackOnlyFromItsListAndToTheRightRow() throws {
        let session = TmuxSession(host: "mini", socket: nil, name: "kernels-inkling", windows: 1, attached: false,
                                  activity: .now, created: .now, command: "agy", path: "/tmp", tail: [])
        let script = try #require(AntigravityTranscripts().openConversationScript(titled: "Execute Kernels Inkling Briefing",
                                                                                   in: TmuxCommand(session)))
        let lines = script.components(separatedBy: "\n")
        let list = try #require(lines.firstIndex { $0.contains(#"*"◆ Agent View"*"alt+] chat"*) ;; *) exit 3"#) })
        let escape = try #require(lines.firstIndex { $0.contains("Search:") && $0.contains("Escape") })
        let row = try #require(lines.firstIndex { $0.contains("grep '^›'") })
        let enter = try #require(lines.firstIndex { $0.contains("'Enter'") })
        #expect(list < escape && escape < row && row < enter)
        #expect(script.contains("r='Execute Kernels Inkl'"))
        #expect(AntigravityTranscripts().openConversationScript(titled: "  ", in: TmuxCommand(session)) == nil)
    }

    /// Pi on the desert-ant provider, as Pi's scan prints it with the provider last, is a Desert
    /// Ant session, even while the pane's process reads as Pi; on another provider it stays Pi.
    @Test func piOnDesertAntIsADesertAntSession() {
        func session(provider: String, command: String) -> TmuxSession? {
            let out = [Self.sessionLine(name: "notes", command: command),
                       Self.paneLine(pane: "%7", session: "notes", pid: 700),
                       "@A~|~pi~|~701~|~700~|~~|~01a2~|~notes:@7.%7~|~~|~~|~2026-12-16T21:30:00.000Z~|~~|~\(provider)"]
                .joined(separator: "\n")
            return HostScan.parse(out, host: "mb").first
        }
        let ant = session(provider: "desert-ant", command: "pi")
        #expect(ant?.run?.kind == AgentKind("desert-ant"))
        #expect(ant?.run?.lastReply == nil)
        #expect(ant?.agent?.name == "Desert Ant")
        #expect(ant?.agent?.rowLabel == "desert ant")
        #expect(ant?.agent?.transcripts != nil)
        #expect(session(provider: "desert-ant", command: "zsh")?.agent?.name == "Desert Ant")
        #expect(session(provider: "anthropic", command: "pi")?.agent?.name == "Pi")
        #expect(session(provider: "", command: "pi")?.run?.kind == AgentKind("pi"))
    }

    @Test func joinsAnAgentRunToThePaneWhoseShellIsItsParent() {
        let title = Self.b64(#""Fix the login bug""#)
        let reply = Self.b64(#""**Done.** The tests pass now\nand more"#)
        let out = [
            Self.sessionLine(name: "web", command: "claude"),
            Self.sessionLine(name: "api"),
            Self.paneLine(pane: "%1", session: "web", pid: 500),
            Self.paneLine(pane: "%2", session: "api", pid: 600),
            Self.agentLine(pid: 501, ppid: 500, tmux: "web:@1.%1", name: "fixer", title: title,
                           last: "2026-12-01T10:00:00.000Z", reply: reply),
        ].joined(separator: "\n")
        let sessions = HostScan.parse(out, host: "mini")
        let web = sessions.first { $0.name == "web" }
        let run = web?.run
        #expect(run?.kind == AgentKind("claude"))
        #expect(run?.pid == 501)
        #expect(run?.status == "busy")
        #expect(run?.conversation == "c-1")
        #expect(run?.pane == "%1")
        #expect(run?.name == "fixer")
        #expect(run?.title == "Fix the login bug")
        #expect(run?.lastMessage == HostScan.isoDate("2026-12-01T10:00:00.000Z"))
        #expect(run?.lastReply == "Done. The tests pass now")
        #expect(sessions.first { $0.name == "api" }?.run == nil)
    }

    /// Pane ids repeat across tmux servers: the run goes to the pane in the session its registry names.
    @Test func picksThePaneByRegistrySessionAcrossServers() {
        let out = [
            Self.sessionLine(name: "web"),
            Self.sessionLine(socket: "other", name: "notes"),
            Self.paneLine(pane: "%1", session: "web", pid: 500),
            Self.paneLine(socket: "other", pane: "%1", session: "notes", pid: 700),
            Self.agentLine(pid: 901, ppid: 1, tmux: "notes:@3.%1"),
        ].joined(separator: "\n")
        let sessions = HostScan.parse(out, host: "mini")
        #expect(sessions.first { $0.name == "notes" }?.run?.pid == 901)
        #expect(sessions.first { $0.name == "web" }?.run == nil)
    }

    @Test func ignoresARunWhosePaneIsntKnown() {
        let out = [Self.sessionLine(name: "web"), Self.agentLine(pid: 1, ppid: 1, tmux: "web:@1.%9")].joined(separator: "\n")
        #expect(HostScan.parse(out, host: "mini").first?.run == nil)
    }

    @Test func decodesTitlesAndReplies() {
        #expect(HostScan.decodeTitle(Self.b64(#"  "  A title  ""#)) == "A title")
        #expect(HostScan.decodeTitle(Self.b64("\"\"")) == nil)
        #expect(HostScan.decodeTitle("not base64!") == nil)
        // Cut inside an escape: what's left of it goes.
        #expect(HostScan.decodeReply(Self.b64(###""## Heading \u00"###)) == "Heading")
        #expect(HostScan.decodeReply(Self.b64(#""- `code` item""#)) == "code item")
        #expect(HostScan.decodeReply(Self.b64(#""\n\n  ""#)) == nil)
        // Markdown links (including truncated tails) and code fences clean up for sidebar previews.
        #expect(HostScan.decodeReply(Self.b64(#""Rebuilt View 01 in [index.html](file:///Users/me/app/index.html) ([app.css](file:///Users/me/app/app.css), [data.j""#))
                == "Rebuilt View 01 in index.html (app.css, data.j")
        #expect(HostScan.decodeReply(Self.b64(#""Updated [README.md](file:///Users/me/app/RE""#)) == "Updated README.md")
        #expect(HostScan.decodeReply(Self.b64(#""```swift\nlet x = 1""#)) == "let x = 1")
    }

    @Test func screenHashIsStable() {
        let a = HostScan.parse(Self.sessionLine(name: "web", tail: ["same"]), host: "mini")[0]
        let b = HostScan.parse(Self.sessionLine(name: "web", tail: ["same"]), host: "other")[0]
        let c = HostScan.parse(Self.sessionLine(name: "web", tail: ["different"]), host: "mini")[0]
        #expect(HostScan.screenHash(a) == HostScan.screenHash(b))
        #expect(HostScan.screenHash(a) != HostScan.screenHash(c))
    }

    /// The scan's parse leaves state log lines to `StateLog.parse`, which reads the `@L` line too.
    @Test func stateLogLinesArentSessions() {
        let out = [
            Self.sessionLine(name: "web"),
            "@L~|~1234~|~80~|~0",
            "@S~|~seen~|~/web~|~100~|~abc",
        ].joined(separator: "\n")
        #expect(HostScan.parse(out, host: "mini").count == 1)
        let log = StateLog.parse(out, host: "mini")
        #expect(log.read?.cursor == StateLog.Cursor(inode: "1234", end: 80))
        #expect(log.read?.from == 0)
        #expect(log.lines == 1)
    }

    @Test func scriptKeepsItsStderrShut() {
        let script = HostScan.script(sockets: ["work"])
        #expect(script.hasPrefix("exec 2>/dev/null"))
        #expect(script.contains("'work'"))
    }
}
