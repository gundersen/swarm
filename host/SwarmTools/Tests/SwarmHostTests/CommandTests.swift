import Foundation
import Testing
@testable import SwarmHost

struct CommandTests {
    private func parse(_ line: String) throws -> SwarmCommand {
        try SwarmCommand.parse(line.split(separator: " ").map(String.init))
    }

    @Test func todaysCommandsParseAsBefore() throws {
        #expect(try parse("new api -d /tmp -g Tests npm run dev") ==
                .new(Target(name: "api"), dir: "/tmp", group: "Tests", command: ["npm", "run", "dev"]))
        #expect(try parse("new api") == .new(Target(name: "api"), dir: nil, group: nil, command: []))
        #expect(try parse("close api") == .close(Target(name: "api")))
        #expect(try parse("group api Tests") == .group(Target(name: "api"), group: "Tests"))
        #expect(try parse("group api") == .group(Target(name: "api"), group: nil))
        #expect(try parse("list") == .list(all: false, host: nil))
        #expect(try parse("read api") == .read(Target(name: "api"), lines: 60))
        #expect(try parse("read api 200") == .read(Target(name: "api"), lines: 200))
        #expect(try parse("send api run the tests") == .send(Target(name: "api"), text: "run the tests"))
        #expect(try parse("open README.md") == .open(path: "README.md"))
        #expect(try parse("notify tests passed") == .notify(text: "tests passed"))
        #expect(try SwarmCommand.parse([]) == .help)
        #expect(try parse("help") == .help)
    }

    @Test func aCommandAfterDoubleDashKeepsItsOwnOptions() throws {
        #expect(try parse("new t -- ls -d /") == .new(Target(name: "t"), dir: nil, group: nil, command: ["ls", "-d", "/"]))
    }

    @Test func hostQualifiedNames() throws {
        #expect(try parse("read studio/api") == .read(Target(host: "studio", name: "api"), lines: 60))
        #expect(try parse("read studio//api 5") == .read(Target(host: "studio", name: "api"), lines: 5))
        #expect(try parse("send --host studio api hi there") == .send(Target(host: "studio", name: "api"), text: "hi there"))
        #expect(try parse("group --host=studio api Tests") == .group(Target(host: "studio", name: "api"), group: "Tests"))
        #expect(try parse("close studio/api") == .close(Target(host: "studio", name: "api")))
        #expect(try parse("new --host studio api -g T") == .new(Target(host: "studio", name: "api"), dir: nil, group: "T", command: []))
        #expect(try parse("new api --host studio") == .new(Target(host: "studio", name: "api"), dir: nil, group: nil, command: []))
        // With --host, a slash belongs to the name.
        #expect(try parse("read --host mini a/b") == .read(Target(host: "mini", name: "a/b"), lines: 60))
        #expect(try parse("list --host studio") == .list(all: false, host: "studio"))
        #expect(try parse("list --all") == .list(all: true, host: nil))
        #expect(try parse("hosts") == .hosts)
    }

    @Test func badArgumentsAreUsageErrors() {
        for line in ["new", "close", "read", "send api", "read api many", "read api 0", "open", "notify", "bogus", "read --host"] {
            #expect(throws: SwarmCommand.UsageError.self, "\(line)") { try parse(line) }
        }
    }

    @Test func localArgumentsDropTheHost() throws {
        let new = try parse("new studio/api -d /srv -g Web npm start")
        #expect(new.host == "studio")
        #expect(new.onTargetHost.localArguments == ["new", "api", "-d", "/srv", "-g", "Web", "--", "npm", "start"])
        #expect(try parse("send studio/api hi").onTargetHost.localArguments == ["send", "api", "hi"])
        #expect(try parse("read studio/api").onTargetHost.localArguments == ["read", "api", "60"])
        #expect(try parse("group studio/api").onTargetHost.localArguments == ["group", "api"])
        // The local form parses back to the same command.
        #expect(try SwarmCommand.parse(new.onTargetHost.localArguments) == new.onTargetHost)
    }

    @Test func requestsCarryTheTargetHost() throws {
        let read = try #require(Request(try parse("read studio/api 10")))
        #expect(read.verb == "read" && read.host == "studio" && read.args == ["api", "10"])
        let all = try #require(Request(.list(all: true, host: nil)))
        #expect(all.verb == "list" && all.host == nil)
        #expect(Request(.hosts)?.verb == "hosts")
        #expect(Request(try parse("read api")) == nil)
        #expect(Request(.open(path: "/x")) == nil)
    }
}

struct RequestTests {
    @Test func requestLineRoundTrips() throws {
        let request = Request(id: "0123abcd-ef", verb: "send", host: "studio", args: ["api", "a ~|~ b\nline two\t'quoted'"])
        let line = request.line(at: 1_700_000_000, session: "/agent")
        let f = line.components(separatedBy: "~|~")
        #expect(f.count == 4)
        #expect(f[0] == "1700000000" && f[1] == "/agent" && f[2] == "request")
        #expect(!f[3].contains("\n"))
        #expect(Request.decode(f[3]) == request)
    }

    @Test func ids() {
        #expect(Request.isValidID(Request.newID()))
        #expect(!Request.isValidID("../../etc"))
        #expect(!Request.isValidID("short"))
        #expect(!Request.isValidID("abcdefgh;rm"))
    }

    @Test func replyRoundTrips() throws {
        let reply = Reply(code: 1, out: "a\tb\n", err: "swarm: no session named x")
        #expect(Reply.decode(reply.encoded) == reply)
        #expect(Reply.decode(Data("nope".utf8)) == nil)
    }

    /// The app reads the same JSON; SwarmTests has the matching fixture.
    @Test func wireFormatIsStable() {
        let request = Request(id: "abcdefgh-1234", verb: "read", host: "mini", args: ["web", "60"])
        let json = String(decoding: Data(base64Encoded: request.encoded)!, as: UTF8.self)
        #expect(json == #"{"args":["web","60"],"host":"mini","id":"abcdefgh-1234","verb":"read"}"#)
    }

    @Test func waitsForTheReply() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("swarm-tools-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: home) }
        let paths = Paths(home: home)
        let request = Request(verb: "hosts", host: nil, args: [])
        let reply = Reply(code: 0, out: "mini\tconnected\t3", err: "")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            try? Files.write(reply.encoded, to: paths.reply(request.id))
        }
        let result = RequestClient.send(request, session: "", paths: paths, timeout: 3)
        #expect(result == .success(reply))
        let written = try #require(Files.read(paths.commands))
        #expect(written.hasSuffix("~|~~|~request~|~\(request.encoded)\n"))
        #expect(!FileManager.default.fileExists(atPath: paths.reply(request.id)))
    }

    @Test func noAppAndSlowHostSayWhich() {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("swarm-tools-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: home) }
        let paths = Paths(home: home)
        #expect(RequestClient.send(Request(verb: "hosts", host: nil, args: []), session: "", paths: paths, timeout: 0.3) == .failure(.noApp))
        let request = Request(verb: "read", host: "studio", args: ["x"])
        Files.ensurePrivateDirectory(paths.replies)
        mkdir(paths.claim(request.id), 0o700)
        #expect(RequestClient.send(request, session: "", paths: paths, timeout: 0.3) == .failure(.slow(host: "studio")))
        #expect(RequestClient.message(.noApp) == "Swarm isn't open on any device")
    }
}

struct LineTests {
    @Test func stateLogLines() {
        #expect(StateLogLine.made("/api", true, at: 5) == "made~|~/api~|~1~|~5")
        #expect(StateLogLine.made("sock/api", false, at: 6) == "made~|~sock/api~|~0~|~6")
        #expect(StateLogLine.group("/api", group: " Te~|~sts\n", at: 7) == "group~|~/api~|~Te sts~|~7")
        #expect(StateLogLine.from("/api", parent: "/agent", at: 8) == "from~|~/api~|~/agent~|~8")
    }

    @Test func theLastValueWins() {
        let log = """
        group~|~/api~|~Web~|~1
        made~|~/api~|~1~|~1
        group~|~/other~|~X~|~2
        group~|~/api~|~~|~3
        made~|~/api~|~0~|~4
        """
        #expect(StateLogLine.last("group", for: "/api", in: log) == "")
        #expect(StateLogLine.last("made", for: "/api", in: log) == "0")
        #expect(StateLogLine.last("group", for: "/other", in: log) == "X")
        #expect(StateLogLine.last("group", for: "/none", in: log) == nil)
    }

    @Test func commandsLines() throws {
        #expect(CommandsLine.make(at: 9, session: "/api", verb: "open", argument: "/a b") == "9~|~/api~|~open~|~/a b")
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("swarm-tools-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: home) }
        let paths = Paths(home: home)
        for i in 0...CommandsLine.rotateAfter { try CommandsLine.append("line \(i)", paths: paths) }
        #expect(Files.lineCount(paths.commands) == CommandsLine.rotateAfter + 1)
        try CommandsLine.append("next", paths: paths)
        #expect(Files.read(paths.commands) == "next\n")
        #expect(FileManager.default.fileExists(atPath: paths.commands + ".old"))
    }

    @Test func socketFromTmuxVariable() {
        #expect(Tmux.socket(environment: [:]) == "")
        #expect(Tmux.socket(environment: ["TMUX": "/private/tmp/tmux-501/default,123,0"]) == "")
        #expect(Tmux.socket(environment: ["TMUX": "/private/tmp/tmux-501/reachy,123,0"]) == "reachy")
    }

    @Test func screenTrimsAndSqueezes() {
        let captured = "one  \n\n\n\ntwo\t\nthree\n\n"
        #expect(Tmux.screen(captured, lines: 60) == "one\n\ntwo\nthree")
        #expect(Tmux.screen(captured, lines: 2) == "two\nthree")
    }
}

struct OpenPathTests {
    @Test func aPathUnderTMPDIRLosesItsDoubleSlash() {
        #expect(OpenPath.clean("/var/folders/z5/abc/T//compare.html") == "/var/folders/z5/abc/T/compare.html")
    }

    @Test func dotsAreResolvedWithoutTouchingTheDisk() {
        #expect(OpenPath.clean("/Users/me/project/./docs/../README.md") == "/Users/me/project/README.md")
        #expect(OpenPath.clean("/../etc/hosts") == "/etc/hosts")
        #expect(OpenPath.clean("/tmp/") == "/tmp")
        #expect(OpenPath.clean("/") == "/")
    }
}
