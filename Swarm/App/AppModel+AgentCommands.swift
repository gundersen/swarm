import Foundation
import os

/// What agents ask of the app with the `swarm` command, as `HostCommands` reads it from their host.
extension AppModel {
    func run(_ command: HostCommands.Command) {
        switch command.verb {
        case "open": showFile(command.argument, in: command.id)
        case AgentRequest.commandVerb: answer(command)
        default: break
        }
    }

    /// `swarm open <path>`: shows a file or folder in the Files panel of the agent's session.
    /// The session stays where it is in the list: one you're looking at shows the file at once,
    /// another has it waiting when you open it.
    func showFile(_ path: String, in id: String) {
        Task {
            // A session started moments ago, or since the last scan, isn't in the list yet:
            // scan once before giving up on it.
            if session(id: id) == nil { await sessions.refresh() }
            guard let s = session(id: id), let host = hosts.host(named: s.host) else {
                Logger.files.notice("swarm open for \(id, privacy: .public): no such session")
                return
            }
            Logger.files.notice("swarm open for \(id, privacy: .public)")
            await files.openLink(path, from: [s.path], for: s, host: host, reveal: true)
        }
    }

    /// A request for another host, or for every host (`AgentRequest`). Checked before anything runs;
    /// taken on the asking host first, so with Swarm open on several devices only one runs it.
    func answer(_ command: HostCommands.Command) {
        let names = Set(hosts.hosts.map(\.name))
        let now = Date.now.timeIntervalSince1970
        let pool = ConnectionPool.shared
        let request: AgentRequest
        switch AgentRequest.parse(command, hosts: names, now: now) {
        case .success(let r): request = r
        case .failure(let invalid):
            Logger.ssh.notice("refused a swarm request from \(command.id, privacy: .public): \(String(describing: invalid), privacy: .public)")
            // Says no, so the command doesn't wait 15 seconds and blame the app.
            guard let to = AgentRequest.replyTo(command, hosts: names, now: now), let origin = hosts.host(named: to.from) else { return }
            Task {
                guard (try? await pool.run(AgentRequest.claim(to.id), on: origin)) == true else { return }
                let reply = AgentRequest.Reply.failure("Swarm refused the request (\(invalid)); run swarm help for the forms it takes")
                try? await pool.run(AgentRequest.write(reply, id: to.id), on: origin)
            }
            return
        }
        guard let origin = hosts.host(named: request.from) else { return }
        let configured = hosts.hosts
        let states = configured.map { (name: $0.name, state: sessions.hostState[$0.name]) }
        Task {
            guard (try? await pool.run(AgentRequest.claim(request.id), on: origin)) == true else { return }
            let reply: AgentRequest.Reply
            switch (request.verb, request.host) {
            case ("hosts", _):
                reply = AgentRequest.hostsReply(states, from: request.from)
            case ("list", nil):
                reply = AgentRequest.listAllReply(await Self.everyHost(configured, ["list"]))
            case ("usage", nil):
                reply = AgentRequest.usageAllReply(await Self.everyHost(configured, ["usage", "--json"]))
            case (_, let name?):
                if let target = configured.first(where: { $0.name == name }) {
                    let ran = try? await pool.run(AgentRequest.run([request.verb] + request.args, writes: request.writes), on: target)
                    reply = ran ?? .failure("\(name) didn't answer")
                } else {
                    reply = .failure("no host named \(name)")
                }
            default:
                reply = .failure("can't do that")
            }
            try? await pool.run(AgentRequest.write(reply.fitted(keepingEnd: request.verb == "read"), id: request.id), on: origin)
        }
    }

    /// A read-only `swarm` command on every host at once, each given 8 seconds, so one slow host
    /// can't stall the rest. In the hosts' order; nil for a host that didn't answer.
    private static func everyHost(_ hosts: [Host], _ args: [String]) async -> [(host: String, reply: AgentRequest.Reply?)] {
        let pool = ConnectionPool.shared
        return await withTaskGroup(of: (Int, AgentRequest.Reply?).self) { group in
            for (i, host) in hosts.enumerated() {
                group.addTask { (i, try? await pool.run(AgentRequest.run(args, writes: false, timeout: 8), on: host)) }
            }
            var found: [Int: AgentRequest.Reply?] = [:]
            for await (i, reply) in group { found[i] = reply }
            return hosts.indices.map { (host: hosts[$0].name, reply: found[$0] ?? nil) }
        }
    }
}
