// swarm: tmux sessions as the Swarm app shows them, on this host and, through the app, on every
// host it reaches. Installed by Swarm as ~/.cache/swarm/bin/swarm on macOS hosts; other hosts get
// Swarm/Tmux/HostKit/swarm-command.sh, which does the same for this host. Keep the two in step.
import Foundation
import SwarmHost

let paths = Paths()
let environment = ProcessInfo.processInfo.environment

func printError(_ text: String) {
    FileHandle.standardError.write(Data((text.hasSuffix("\n") ? text : text + "\n").utf8))
}

func fail(_ message: String) -> Never {
    printError("swarm: " + message)
    exit(1)
}

func usage(_ code: Int32, _ message: String? = nil) -> Never {
    if let message { printError("swarm: " + message) }
    print(SwarmCommand.usageText)
    exit(code)
}

let command: SwarmCommand
do {
    command = try SwarmCommand.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
    usage(2, error.message)
}

let socket = Tmux.socket(environment: environment)
let pane = environment["TMUX_PANE"].flatMap { $0.isEmpty ? nil : $0 }
func key(_ name: String) -> String { "\(socket)/\(name)" }
func now() -> Int { Int(Date().timeIntervalSince1970) }
func stateLog() -> String { Files.read(paths.stateLog) ?? "" }

func note(_ line: String) {
    Files.ensurePrivateDirectory(paths.state)
    try? Files.append(line, to: paths.stateLog)
}

/// The session this command runs in, when it runs in tmux.
let mySession: String? = pane == nil ? nil : Tmux.sessionName(pane: pane)

// MARK: - Through the app

/// The name the app gives this host, so `host/name` for this host runs here, not through the app.
let thisHost = Files.read(paths.hostName)?.trimmingCharacters(in: .whitespacesAndNewlines)

func throughApp(_ command: SwarmCommand) -> Never {
    var command = command
    // A session started on another host goes in this session's group, as one started here would.
    if case let .new(target, dir, nil, run) = command, let mine = mySession,
       let group = StateLogLine.last("group", for: key(mine), in: stateLog()), !group.isEmpty {
        command = .new(target, dir: dir, group: group, command: run)
    }
    guard let request = Request(command) else { fail("that command runs only on this host") }
    switch RequestClient.send(request, session: mySession.map(key) ?? "", paths: paths) {
    case .success(let reply):
        if !reply.out.isEmpty { print(reply.out, terminator: reply.out.hasSuffix("\n") ? "" : "\n") }
        if !reply.err.isEmpty { printError(reply.err) }
        exit(reply.code)
    case .failure(let failure):
        fail(RequestClient.message(failure))
    }
}

// MARK: - Usage

/// This host's usage, from the files the agents leave: Claude's status line hook writes
/// limits.json; Codex's newest rollout ends with its rate limits.
func localUsage() -> UsageReport {
    var agents: [UsageReport.AgentUsage] = []
    if let claude = UsageReport.claude(paths: paths) { agents.append(claude) }
    if let codex = newestCodexUsage() { agents.append(codex) }
    return UsageReport(agents: agents)
}

/// The last rate limits in the newest of the past week's Codex rollouts.
func newestCodexUsage() -> UsageReport.AgentUsage? {
    let root = paths.home + "/.codex/sessions"
    let fm = FileManager.default
    guard let walker = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.contentModificationDateKey]) else { return nil }
    var newest: (URL, Date)?
    let since = Date().addingTimeInterval(-8 * 86_400)
    for case let url as URL in walker where url.lastPathComponent.hasPrefix("rollout-") && url.pathExtension == "jsonl" {
        guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date > since else { continue }
        if newest == nil || date > newest!.1 { newest = (url, date) }
    }
    guard let (url, date) = newest, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    let size = (try? handle.seekToEnd()) ?? 0
    try? handle.seek(toOffset: size > 400_000 ? size - 400_000 : 0)
    let tail = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
    guard let line = tail.split(separator: "\n").last(where: { $0.contains("\"type\":\"token_count\"") && $0.contains("rate_limits") }) else { return nil }
    return UsageReport.codex(tokenCount: Data(line.utf8), reportedAt: date.timeIntervalSince1970)
}

/// Colored only for a person at a terminal, and never with NO_COLOR set.
let colorOut = isatty(STDOUT_FILENO) == 1 && environment["NO_COLOR"] == nil

/// Another host's usage, or every host's, through the app, printed here so it can be in color.
func usageThroughApp(_ command: SwarmCommand, json: Bool) -> Never {
    guard let request = Request(command) else { fail("that command runs only on this host") }
    switch RequestClient.send(request, session: mySession.map(key) ?? "", paths: paths) {
    case .success(let reply):
        if !reply.err.isEmpty { printError(reply.err) }
        guard reply.code == 0 else { exit(reply.code) }
        if json { print(reply.out); exit(0) }
        let data = Data(reply.out.utf8)
        if let all = try? JSONDecoder().decode(HostsUsage.self, from: data) {
            UsageReport.lines(hosts: all.hosts.map { ($0.host, $0.report) }, color: colorOut).forEach { print($0) }
        } else if let one = try? JSONDecoder().decode(UsageReport.self, from: data) {
            let lines = one.lines(color: colorOut)
            print(lines.isEmpty ? "no usage reported on \(command.host ?? "that host")" : lines.joined(separator: "\n"))
        } else {
            fail("the app's answer wasn't usage")
        }
        exit(0)
    case .failure(let failure):
        fail(RequestClient.message(failure))
    }
}

switch command {
case let .usage(all, host, json) where all || (host != nil && host != thisHost):
    usageThroughApp(command, json: json)
case .hosts, .list(all: true, _):
    throughApp(command)
default:
    if let host = command.host, host != thisHost { throughApp(command) }
}

// MARK: - On this host

switch command.onTargetHost {
case let .new(target, dir, group, run):
    let name = target.name
    if Tmux.exists(name) { fail("a session named \(name) already exists") }
    let from = mySession
    let folder = dir ?? FileManager.default.currentDirectoryPath
    let made = Tmux.run(["new-session", "-d", "-s", name, "-c", folder] + run)
    guard made.ok else {
        if !made.err.isEmpty { printError(made.err) }
        exit(1)
    }
    let t = now()
    if let from { note(StateLogLine.from(key(name), parent: key(from), at: t)) }
    if let group, !group.isEmpty { note(StateLogLine.group(key(name), group: group, at: t)) }
    note(StateLogLine.made(key(name), true, at: t))
    print(name)

case .close(let target):
    let name = target.name
    guard Tmux.exists(name) else { fail("no session named \(name)") }
    guard StateLogLine.last("made", for: key(name), in: stateLog()) == "1" else {
        fail("\(name) wasn't started with swarm new; ask before closing it")
    }
    guard Tmux.run(["kill-session", "-t", "=" + name]).ok else { exit(1) }
    note(StateLogLine.made(key(name), false, at: now()))

case let .group(target, group):
    let name = target.name
    guard Tmux.exists(name) else { fail("no session named \(name)") }
    note(StateLogLine.group(key(name), group: group ?? "", at: now()))

case .list:
    let listed = Tmux.run(["list-sessions", "-F", "#{session_name}\t#{pane_current_command}\t#{pane_current_path}"])
    let log = stateLog()
    for line in listed.out.split(separator: "\n") {
        let f = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard let name = f.first, !name.isEmpty else { continue }
        let group = StateLogLine.last("group", for: key(name), in: log) ?? ""
        print([name, f.count > 1 ? f[1] : "", f.count > 2 ? f[2] : "", group].joined(separator: "\t"))
    }

case let .read(target, lines):
    let captured = Tmux.run(["capture-pane", "-p", "-J", "-t", "=\(target.name):"])
    let screen = Tmux.screen(captured.out, lines: lines)
    if !screen.isEmpty { print(screen) }

case let .send(target, text):
    let name = target.name
    guard Tmux.exists(name) else { fail("no session named \(name)") }
    guard Tmux.run(["send-keys", "-t", "=\(name):", "-l", text]).ok else { exit(1) }
    usleep(300_000)
    guard Tmux.run(["send-keys", "-t", "=\(name):", "Enter"]).ok else { exit(1) }

case .open(var path):
    guard pane != nil else { fail("open shows a file in this tmux session's Files panel; run it inside one") }
    if !path.hasPrefix("/") { path = FileManager.default.currentDirectoryPath + "/" + path }
    path = OpenPath.clean(path)
    guard FileManager.default.fileExists(atPath: path) else { fail("no file or folder at \(path)") }
    guard access(path, R_OK) == 0 else { fail("can't read \(path)") }
    guard let name = mySession else { exit(1) }
    do {
        try CommandsLine.append(CommandsLine.make(at: now(), session: key(name), verb: "open", argument: path), paths: paths)
    } catch {
        fail("can't write to ~/.cache/swarm/commands")
    }

case .notify(let text):
    let push = paths.bin + "/swarm-push"
    guard FileManager.default.isExecutableFile(atPath: push) else { fail("push isn't set up on this machine") }
    let argv = [push, "--message", text].map { strdup($0) } + [nil]
    execv(push, argv)
    fail("can't run swarm-push")

case let .usage(_, _, json):
    let report = localUsage()
    if json {
        print(report.json)
    } else {
        let lines = report.lines(color: colorOut)
        print(lines.isEmpty ? "no usage reported on this machine yet: Claude Code reports it once a session replies" : lines.joined(separator: "\n"))
    }

case .clipboard(let watch):
    if watch { Clipboard.watch() } else { Clipboard.set() }

case .version:
    print("swarm \(SwarmTools.version)")

case .help:
    print(SwarmCommand.usageText)

case .hosts:
    exit(1)
}
