import Foundation
import Testing
@testable import Swarm

/// Antigravity end to end against a real host: the first test writes the scripts the app sends to
/// the folder in `SWARM_AGY_DUMP`; scripts/antigravity-check.sh runs them where agy runs in a tmux
/// session, and the second test reads what they printed, in `SWARM_AGY_RESULTS`, with the app's own
/// parsers, then reads the conversation the way the app does. Both skip without their folder.
struct AntigravityLive {
    static let dump = ProcessInfo.processInfo.environment["SWARM_AGY_DUMP"]
    static let results = ProcessInfo.processInfo.environment["SWARM_AGY_RESULTS"]
    /// The session agy runs in, and its folder, as the check sets them up.
    static let session = "agy-test"
    static let folder = ProcessInfo.processInfo.environment["SWARM_AGY_FOLDER"] ?? "/tmp/agy-test"

    @Test(.enabled(if: dump != nil)) func dumpsTheScripts() throws {
        let dir = URL(fileURLWithPath: Self.dump!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var session = TmuxSession(host: "check", name: Self.session, windows: 1, attached: false, activity: .now, created: .now,
                                  command: "agy", path: Self.folder, tail: [])
        session.path = Self.folder
        let scripts = [
            "scan.sh": HostScan.script(sockets: [], log: .skip, cleanup: false),
            "locate.sh": AntigravityTranscripts().locateScript(session: session),
            // The conversation id comes from the locate output; the check puts it in for @ID@.
            "usage.sh": AntigravityTranscripts.usageScript(conversation: "@ID@"),
        ]
        for (name, text) in scripts { try Data(text.utf8).write(to: dir.appendingPathComponent(name)) }
    }

    @Test(.enabled(if: results != nil)) func readsTheLiveSession() throws {
        let dir = URL(fileURLWithPath: Self.results!)
        func read(_ name: String) throws -> String { try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8) }
        var report: [String] = []
        defer { try? Data(report.joined(separator: "\n").utf8).write(to: dir.appendingPathComponent("report.txt")) }
        func log(_ line: String) { report.append(line) }

        // The scan finds agy in its session, with the folder's conversation, its title and last reply.
        let sessions = HostScan.parse(try read("scan.out"), host: "check")
        let s = try #require(sessions.first { $0.name == Self.session }, "no \(Self.session) in \(sessions.map(\.name))")
        let run = try #require(s.run, "agy wasn't found in the session")
        #expect(run.kind == AgentKind("antigravity"))
        #expect(s.agent is AntigravityPlugin)
        #expect(s.hasConversation)
        #expect(run.conversation.count == 36)
        #expect(run.title?.isEmpty == false, "no title")
        #expect(run.lastReply?.isEmpty == false, "no last reply")
        #expect(run.lastMessage != nil)
        log("scan: \(run.conversation) “\(run.title ?? "")” state \(s.state) model \(s.screen.model ?? "-") \(s.screen.effort ?? "-") mode \(s.screen.mode.map(\.rawValue) ?? "-")")
        log("news: \(s.news ?? "-")")

        // Locating gives the same conversation and its transcript.
        let location = try #require(TranscriptLocation(locateOutput: try read("locate.out")))
        #expect(location.conversationID == run.conversation)
        #expect(location.path?.hasSuffix("/\(run.conversation)/.system_generated/logs/transcript_full.jsonl") == true)

        // The whole transcript, read as the app reads it.
        let data = try Data(contentsOf: dir.appendingPathComponent("transcript.jsonl"))
        let events = TranscriptRecorder.events(of: data, with: AntigravityTranscripts().makeParser())
        var thread = TranscriptThread(source: AntigravityTranscripts())
        _ = thread.append(events, imagesIn: nil)
        let users = thread.items.filter { if case .user = $0.kind { true } else { false } }
        let replies = thread.items.filter { if case .assistant = $0.kind { true } else { false } }
        let tools = thread.items.compactMap { if case .tool(let call) = $0.kind { call } else { nil } }
        #expect(!users.isEmpty)
        #expect(!replies.isEmpty)
        // Every call has its result: the pairing never slipped.
        let open = tools.filter { $0.result == nil }
        #expect(open.count <= 1, "calls without results: \(open.map { $0.summary })")
        log("thread: \(users.count) messages, \(replies.count) replies, \(tools.count) steps, \(thread.todos.count) todos, \(thread.tasks.count) tasks")
        for call in tools { log("  \(call.category) \(call.summary) → \((call.result ?? "nil").prefix(60).replacingOccurrences(of: "\n", with: " "))") }

        // The plan's usage, from agy itself.
        let usage = try #require(AntigravityTranscripts.usage(from: try read("usage.out")))
        #expect(usage.limits.contains { $0.key == "five_hour" })
        #expect(usage.limits.contains { $0.key == "seven_day" })
        #expect(usage.model?.isEmpty == false)
        log("usage: \(usage.model ?? "-") \(usage.effort ?? "-") \(usage.limits.map { "\($0.label) \($0.percent)%" })")
    }
}
