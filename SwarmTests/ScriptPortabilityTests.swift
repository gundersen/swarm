import Foundation
import Testing
@testable import Swarm

/// The host scripts run on macOS (BSD tools), GNU/Linux and busybox alike, so they keep to what
/// all three share. These catch the usual slips without a host; scripts/linux-check/run.sh runs
/// them for real.
struct ScriptPortabilityTests {
    private static let session = TmuxSession(host: "h", name: "web", windows: 1, attached: false, activity: .now,
                                             created: .now, command: "zsh", path: "/Users/me/web", tail: [])

    /// Every shell script the app runs on a host, by name.
    private static var shellScripts: [(name: String, text: String)] {
        var all: [(String, String)] = [
            ("scan", HostScan.script(sockets: ["work"], log: .from(StateLog.Cursor(inode: "1", end: 2)))),
            ("stream", HostScan.streamScript(sockets: ["work"], log: nil)),
            ("commands", HostCommands.stream.script),
            ("statelog append", StateLog.append(["x"]).shellLine),
            ("statelog rewrite", StateLog.rewrite(["x"], replacing: 3).shellLine),
            ("restore", SessionRestore.script([SessionRestore.Saved(socket: "work", name: "web", path: "/src/web",
                                                                     resume: "claude --resume 'c1'")], boot: "1")),
        ]
        if let ant = HostKit.antScript { all.append(("swarm-ant", ant)) }
        for agent in Agents.all {
            if let scan = agent.scanScript { all.append(("\(agent.kind) scan", scan)) }
            if let source = agent.transcripts {
                all.append(("\(agent.kind) locate", source.locateScript(session: session)))
                if let newer = source.newerScript(than: "/Users/me/x/a.jsonl", since: .now) { all.append(("\(agent.kind) newer", newer)) }
            }
        }
        return all
    }

    /// Flags one family of tools has and another lacks, with what to use instead.
    private static let unportable: [(pattern: String, why: String)] = [
        (#"\bsed -i"#, "BSD sed -i needs a suffix argument; write to a file and mv"),
        (#"\bsed -r"#, "use sed -E"),
        (#"\bgrep -[A-Za-z]*P"#, "no -P in BSD grep or busybox"),
        (#"\bcat -s"#, "busybox cat has no -s"),
        (#"\bdate -d"#, "GNU only"),
        (#"\breadlink -f"#, "not on older macOS"),
        (#"\bbase64 -D\b"#, "macOS only; -d works everywhere"),
        (#"\bbase64 --"#, "long options differ"),
        (#"\b(head|tail|ls|sort|cut|wc) --"#, "GNU long options"),
        (#"(^|[;&|(]\s*)timeout "#, "macOS has no timeout; use perl's alarm"),
        (#"\btac\b"#, "not on macOS"),
        (#"\bxargs -r"#, "GNU only"),
        (#"-printf\b"#, "find -printf is GNU only"),
        (#"\bsort -V"#, "not in busybox"),
    ]

    @Test func scriptsAvoidFlagsOneSystemLacks() {
        for (name, text) in Self.shellScripts {
            for (pattern, why) in Self.unportable {
                #expect(text.firstMatch(of: try! Regex(pattern).anchorsMatchLineEndings()) == nil, "\(name): \(pattern): \(why)")
            }
        }
    }

    /// GNU stat takes -c, BSD stat -f; GNU stat -f means something else and exits 1 with output.
    /// So -c goes first, BSD's form after it.
    @Test func statTriesGNUFirstThenBSD() {
        for (name, text) in Self.shellScripts where text.contains("stat -") {
            #expect(text.contains("stat -c") && text.contains("stat -f"), "\(name)")
            if let c = text.range(of: "stat -c"), let f = text.range(of: "stat -f") {
                #expect(c.lowerBound < f.lowerBound, "\(name): stat -f before stat -c")
            }
        }
    }

    /// busybox ps takes neither -ax nor -p: every ps goes through `procs` or comes after the
    /// scan's own process list, and lsof (often missing on Linux) after /proc.
    @Test func psAndLsofHaveFallbacks() {
        for (name, text) in Self.shellScripts {
            for line in text.split(separator: "\n") where line.contains("ps -ax") {
                #expect(line.contains("procs()"), "\(name): ps -ax outside procs: \(line)")
            }
            for line in text.split(separator: "\n") where line.contains("lsof ") && !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
                #expect(line.contains("/proc/"), "\(name): lsof without /proc first: \(line)")
            }
        }
    }

    /// BSD grep and regcomp refuse a repetition count over 255 (RE_DUP_MAX), and the refusal
    /// goes to stderr, which fails the whole command.
    @Test func repetitionCountsFitBSDRegex() {
        let count = #/\{([0-9]+)(?:,([0-9]*))?\}/#
        for (name, text) in Self.shellScripts {
            for m in text.matches(of: count) {
                let low = Int(m.output.1) ?? 0
                let high = m.output.2.flatMap { Int($0) } ?? low
                #expect(low <= 255 && high <= 255, "\(name): \(m.output.0)")
            }
        }
    }

    /// Writes to the tmux server that runs every agent on the machine: never from a script. The
    /// restore is the one that does, as New Session does: it types into sessions it just started.
    @Test func scriptsLeaveTheTmuxServerAlone() {
        let all = Self.shellScripts.filter { $0.name != "restore" } + [("follow", TranscriptStream.command(following: "/x", from: 0,
                                                                         screenCommand: ScreenReader.captureCommand(TmuxCommand(Self.session))).script)]
        for (name, text) in all {
            for word in ["set-hook", "refresh-client", "kill-server", "kill-session", "send-keys", "set-option", "rename-session"] {
                #expect(!text.contains(word), "\(name) runs tmux \(word)")
            }
        }
    }

    /// Citadel fails a command on any stderr, so the long-lived scripts shut it first.
    @Test func longScriptsShutStderrFirst() {
        #expect(HostScan.script(sockets: []).hasPrefix("exec 2>/dev/null\n"))
        #expect(HostScan.streamScript(sockets: [], log: nil).hasPrefix("exec 2>/dev/null\n"))
        #expect(HostScan.script(sockets: [], log: .skip, cleanup: false).hasPrefix("exec 2>/dev/null\n"))
    }

    /// A fractional sleep is POSIX-optional; the stream falls back to whole seconds.
    @Test func fractionalSleepsHaveAFallback() {
        for (name, text) in Self.shellScripts {
            for line in text.split(separator: "\n") where line.firstMatch(of: #/\bsleep [0-9]*\.[0-9]/#) != nil {
                #expect(line.contains("|| sleep "), "\(name): \(line)")
            }
        }
    }
}
