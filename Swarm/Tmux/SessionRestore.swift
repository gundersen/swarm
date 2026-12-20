import Foundation

/// Brings a machine's sessions back after it restarts. Each scan's sessions are kept here with
/// the machine's boot. A scan with another boot means tmux went down with the machine: the
/// sessions it no longer has start again in their folders, each agent on its conversation, and
/// take back their group, tag, icon and place in the list once they show up.
@MainActor
final class SessionRestore {
    /// A session as it was, to start again.
    struct Saved: Codable, Equatable, Sendable {
        var socket: String?
        var name: String
        var path: String
        /// The command that opens its agent's conversation again; nil for a shell.
        var resume: String?
        var group: String?
        var tag: SessionTag?
        var icon: String?
        var hidden = false
        /// Dragged into place, so new sessions go below it.
        var placed = false
        /// The session listed just before it, to put it back after.
        var after: String?

        func id(host: String) -> String { TmuxSession.id(host: host, socket: socket, name: name) }
    }

    struct Machine: Codable, Equatable, Sendable {
        var boot: String
        var sessions: [Saved]
    }

    private let url: URL?
    private(set) var machines: [String: Machine]
    /// Sessions started again, by id, until a scan shows them and they take their marks back.
    private var coming: [String: (saved: Saved, since: Date)] = [:]
    private var saving: Task<Void, Never>?

    /// Kept in a file of the app's own, or only in memory without one, as in tests.
    init(file: URL? = SessionRestore.defaultFile) {
        url = file
        machines = file.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: Machine].self, from: $0) } ?? [:]
    }

    nonisolated static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Swarm/restore-v1.json")
    }

    /// A host's sessions as they'd be started again, in list order.
    nonisolated static func saved(_ found: [TmuxSession], order: [String], placed: Set<String>, marks: (String) -> Marks) -> [Saved] {
        let index = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return found.sorted { (index[$0.id] ?? .max) < (index[$1.id] ?? .max) }.map { s in
            let m = marks(s.id)
            let resume = s.run.flatMap { run in
                run.conversation.isEmpty ? nil : s.agent?.resumeCommand(conversation: run.conversation)
            }
            let after = index[s.id].flatMap { $0 > 0 ? order[$0 - 1] : nil }
            return Saved(socket: s.socket, name: s.name, path: s.path, resume: resume,
                         group: m.group.value, tag: m.tag.value, icon: m.icon.value, hidden: m.hidden.value,
                         placed: placed.contains(s.id), after: after)
        }
    }

    /// Takes in a host's scan. When the machine restarted since the last one, returns the
    /// sessions it had then and lacks now, to start again; any other time, keeps the sessions.
    func note(host: String, boot: String?, sessions now: [Saved]) -> [Saved] {
        guard let boot else { return [] }
        guard let was = machines[host], was.boot != boot else {
            keep(host, Machine(boot: boot, sessions: now))
            return []
        }
        let live = Set(now.map { $0.id(host: host) })
        keep(host, Machine(boot: boot, sessions: was.sessions))
        return was.sessions.filter { !live.contains($0.id(host: host)) }
    }

    /// Notes the sessions the restore started, to give them their marks once they show up.
    func started(_ sessions: [Saved], host: String) {
        for s in sessions { coming[s.id(host: host)] = (s, .now) }
    }

    /// The sessions of a scan that were started again, each once, with what they had.
    func arrived(_ found: [TmuxSession]) -> [(id: String, saved: Saved)] {
        coming = coming.filter { Date.now.timeIntervalSince($0.value.since) < 600 }
        guard !coming.isEmpty else { return [] }
        return found.compactMap { s in coming.removeValue(forKey: s.id).map { (s.id, $0.saved) } }
    }

    /// The order with `id` put back after the session it followed, else on top.
    nonisolated static func order(_ order: [String], putting id: String, after: String?) -> [String] {
        var out = order.filter { $0 != id }
        let at = after.flatMap { out.firstIndex(of: $0).map { $0 + 1 } } ?? 0
        out.insert(id, at: at)
        return out
    }

    /// The script that starts the sessions again (see `TmuxCommand.startAgain`).
    nonisolated static func script(_ sessions: [Saved], boot: String?) -> String {
        TmuxCommand.startAgain(sessions.map { ($0.socket, $0.name, $0.path, $0.resume) }, boot: boot)
    }

    /// The script as a command, read into the ids of the sessions it started.
    nonisolated static func command(_ sessions: [Saved], host: String, boot: String?) -> RemoteCommand<Set<String>> {
        RemoteCommand(.script(script(sessions, boot: boot)), timeout: 60, retry: .unsent) { out in
            Set(out.split(separator: "\n").compactMap { line -> String? in
                let f = line.components(separatedBy: "~|~")
                guard f.count == 3, f[0] == "@R" else { return nil }
                return TmuxSession.id(host: host, socket: f[1].isEmpty ? nil : f[1], name: f[2])
            })
        }
    }

    // MARK: - Saving

    private func keep(_ host: String, _ machine: Machine) {
        guard machines[host] != machine else { return }
        machines[host] = machine
        guard let url else { return }
        let all = machines
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .utility) {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if let data = try? JSONEncoder().encode(all) { try? data.write(to: url, options: .atomic) }
            }.value
        }
    }
}
