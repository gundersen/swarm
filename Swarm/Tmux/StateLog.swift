import Foundation

/// Syncs session marks across devices through an append-only log on each host
/// (~/.cache/swarm/state.log). Appending means concurrent writers can't clobber each other.
@MainActor
final class StateLog {
    /// What a host's log says, folded: the latest line per session and field.
    struct SharedState: Equatable, Sendable {
        /// Each session's synced marks. Only the synced fields are set.
        var sessions: [String: Marks] = [:]
        /// Sessions an agent started with `swarm new`, and the session it ran in.
        var from: [String: Stamped<String>] = [:]
        var order: Order?
        /// The session opened last on any device, with its host.
        var open: Stamped<String>?
        var lines = 0
        /// The part of the file these lines came from, from the scan's `@L` line; nil without a log.
        var read: Read?

        /// Adds lines read after these, by the same rules `parse` folds lines with: the later wins a tie.
        mutating func fold(_ newer: SharedState) {
            for (id, theirs) in newer.sessions { sessions[id, default: Marks()].adopt(synced: theirs, tiesWin: true) }
            from.merge(newer.from) { _, new in new }
            if let o = newer.order, o.at >= order?.at ?? 0 { order = o }
            if let o = newer.open, o.at >= open?.at ?? 0 { open = o }
            lines += newer.lines
            read = newer.read
        }
    }

    /// The list order as a device shared it.
    struct Order: Equatable, Sendable {
        var ids: [String]
        var placed: [String]
        var at: Double
    }

    /// Where a scan read a host's log: up to the cursor, starting at byte `from`.
    struct Read: Equatable, Sendable {
        var cursor: Cursor
        var from: Int
    }

    /// Where the app has read a host's log to: the file's inode, since folding replaces the file,
    /// and the byte offset of the end of the last full line read.
    struct Cursor: Equatable, Sendable {
        var inode: String
        var end: Int
    }

    /// Each host's log as read so far, folded. Where the next scan reads from is `HostMonitor`'s
    /// to keep, since scans reach it first and in order.
    private var folded: [String: SharedState] = [:]

    /// Adds what a scan read of a host's log to what was read before. Returns the whole log
    /// folded, or nil when nothing new came, since merging the same lines again changes nothing.
    func absorb(_ chunk: SharedState, host: String) -> SharedState? {
        Self.absorb(chunk, into: &folded[host])
    }

    /// `absorb` as a pure function of the host's log so far, for tests.
    nonisolated static func absorb(_ chunk: SharedState, into folded: inout SharedState?) -> SharedState? {
        guard let read = chunk.read else {
            // No log on the host: start over once one appears.
            let had = folded != nil
            folded = nil
            return had ? nil : chunk
        }
        if read.from == 0 {
            folded = chunk
            return chunk
        }
        // Only the end of a log this launch never read from the start: use it, but read it whole
        // next time. No line count, which would fold the file by the wrong number of lines.
        guard folded != nil else {
            var part = chunk
            part.lines = 0
            return part
        }
        guard chunk.lines > 0 else {
            folded?.read = read
            return nil
        }
        folded?.fold(chunk)
        return folded
    }

    private let hosts: HostStore
    private let marks: SessionMarks
    private let pool = ConnectionPool.shared
    var arrange: @MainActor () -> Void = {}

    init(hosts: HostStore, marks: SessionMarks) {
        self.hosts = hosts
        self.marks = marks
    }

    /// The host that keeps the list order when only one is needed: the first configured host.
    static var layoutHost: String? { Host.defaults.first?.name }
    var resolvedLayoutHost: String? { Self.layoutHost ?? hosts.hosts.first?.name }

    // MARK: - Lines

    /// The id without its host, since the log is stored on that host.
    nonisolated private static func key(_ id: String) -> String {
        clean(String(id.drop { $0 != "/" }.dropFirst()))
    }

    nonisolated static func seenLine(_ id: String, at t: Double, screen: String) -> String {
        "seen~|~\(key(id))~|~\(Int(t))~|~\(screen)"
    }

    nonisolated static func hideLine(_ id: String, hidden: Bool, at t: Double) -> String {
        "hide~|~\(key(id))~|~\(hidden ? 1 : 0)~|~\(Int(t))"
    }

    nonisolated static func tagLine(_ id: String, tag: SessionTag?, at t: Double) -> String {
        "tag~|~\(key(id))~|~\(tag?.rawValue ?? "")~|~\(Int(t))"
    }

    nonisolated static func iconLine(_ id: String, icon: String?, at t: Double) -> String {
        "icon~|~\(key(id))~|~\(icon ?? "")~|~\(Int(t))"
    }

    nonisolated static func groupLine(_ id: String, group: String?, at t: Double) -> String {
        "group~|~\(key(id))~|~\(clean(group ?? ""))~|~\(Int(t))"
    }

    /// The session `id` was started from `origin`, on the same host, as `swarm new` notes it.
    nonisolated static func fromLine(_ id: String, origin: String, at t: Double) -> String {
        "from~|~\(key(id))~|~\(key(origin))~|~\(Int(t))"
    }

    /// Marked unread from `readTo` on, or nil once opened again.
    nonisolated static func unreadLine(_ id: String, readTo: Double?, at t: Double) -> String {
        "unread~|~\(key(id))~|~\(readTo.map { String(format: "%.3f", $0) } ?? "")~|~\(Int(t))"
    }

    /// A name safe in a log line: no field separator, tabs or line breaks.
    nonisolated static func clean(_ name: String) -> String {
        name.replacingOccurrences(of: "~|~", with: " ")
            .components(separatedBy: .newlines).joined(separator: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// The session opened last, kept with its host on the layout host.
    nonisolated static func openLine(_ id: String, at t: Double) -> String {
        "open~|~\(clean(id))~|~\(Int(t))"
    }

    nonisolated static func orderLine(_ order: [String], placed: Set<String>, at t: Double) -> String {
        "order~|~\(order.joined(separator: "\t"))~|~\(placed.sorted().joined(separator: "\t"))~|~\(Int(t))"
    }

    /// One session's lines, enough to rebuild its synced marks.
    nonisolated static func lines(_ id: String, _ m: Marks) -> [String] {
        var lines: [String] = []
        if let t = m.seen { lines.append(seenLine(id, at: t, screen: m.seenScreen ?? "")) }
        if m.hidden.isSet { lines.append(hideLine(id, hidden: m.hidden.value, at: m.hidden.at)) }
        if m.tag.isSet { lines.append(tagLine(id, tag: m.tag.value, at: m.tag.at)) }
        if m.icon.isSet { lines.append(iconLine(id, icon: m.icon.value, at: m.icon.at)) }
        if m.group.isSet { lines.append(groupLine(id, group: m.group.value, at: m.group.at)) }
        if m.unread.isSet { lines.append(unreadLine(id, readTo: m.unread.value, at: m.unread.at)) }
        return lines
    }

    // MARK: - Reading

    /// Folds a host's `@S` log lines, keeping the latest entry per session and field.
    nonisolated static func parse(_ out: String, host: String) -> SharedState {
        var shared = SharedState()
        for line in out.split(separator: "\n") where line.hasPrefix("@S~|~") || line.hasPrefix("@L~|~") {
            let f = line.components(separatedBy: "~|~")
            if f[0] == "@L" {
                if f.count >= 4, let end = Int(f[2]), let from = Int(f[3]) {
                    shared.read = Read(cursor: Cursor(inode: f[1], end: end), from: from)
                }
                continue
            }
            shared.lines += 1
            guard f.count >= 4 else { continue }
            let id = "\(host)/\(f[2])"
            // `seen` and `open` have their time third; the rest have it last, after a value.
            let at = Double(f[3])
            let stamped = f.count >= 5 ? Double(f[4]) : nil
            var theirs = Marks()
            switch f[1] {
            case "seen":
                guard let at else { continue }
                theirs.seen = at
                if f.count >= 5, !f[4].isEmpty { theirs.seenScreen = f[4] }
            case "hide":
                guard let stamped else { continue }
                theirs.hidden = Stamped(f[3] == "1", at: stamped)
            case "tag":
                guard let stamped else { continue }
                theirs.tag = Stamped(SessionTag(rawValue: f[3]), at: stamped)
            case "icon":
                guard let stamped else { continue }
                theirs.icon = Stamped(f[3].isEmpty ? nil : f[3], at: stamped)
            case "group":
                guard let stamped else { continue }
                theirs.group = Stamped(f[3].isEmpty ? nil : f[3], at: stamped)
            case "unread":
                guard let stamped else { continue }
                theirs.unread = Stamped(Double(f[3]), at: stamped)
            case "from":
                guard let stamped else { continue }
                shared.from[id] = Stamped("\(host)/\(f[3])", at: stamped)
                continue
            case "open":
                guard let at, at >= shared.open?.at ?? 0 else { continue }
                shared.open = Stamped(f[2], at: at)
                continue
            case "order":
                guard let stamped, stamped >= shared.order?.at ?? 0 else { continue }
                func ids(_ s: String) -> [String] { s.split(separator: "\t").map(String.init) }
                shared.order = Order(ids: ids(f[2]), placed: ids(f[3]), at: stamped)
                continue
            default: continue
            }
            shared.sessions[id, default: Marks()].adopt(synced: theirs, tiesWin: true)
        }
        return shared
    }

    // MARK: - Merging

    private var offered: Set<String> = []

    /// How many lines a log holds before it's rewritten folded. Scans read only new lines, but a
    /// launch reads the whole log, and each `order` line holds the whole list.
    static let foldAfter = 500

    /// Merges a host's log into this device's marks. Marks from before syncing are offered
    /// dated 1, so any later change wins; a log over `foldAfter` lines is rewritten folded.
    func merge(_ remote: SharedState, host: String, live: Set<String> = []) {
        marks.adopt(remote.sessions)
        let isLayoutHost = host == resolvedLayoutHost
        if isLayoutHost, let open = remote.open { marks.adoptOpen(open) }
        if let order = remote.order, marks.adoptOrder(order, live: live) { arrange() }
        if offered.insert(host).inserted {
            marks.offerUntimed(on: host)
            if isLayoutHost, remote.order == nil { marks.offerUntimedOrder() }
        }
        guard remote.lines > Self.foldAfter else { return }
        var lines = marks.sessions.filter { $0.key.hasPrefix(host + "/") }.flatMap { Self.lines($0.key, $0.value) }
        if marks.orderAt > 0 { lines.append(Self.orderLine(marks.order, placed: marks.placed, at: marks.orderAt)) }
        if isLayoutHost, let open = marks.openSession, marks.open.isSet {
            lines.append(Self.openLine(open, at: marks.open.at))
        }
        // Only when folding at least halves it: marks that are never dropped could otherwise
        // fold to more than `foldAfter` lines and rewrite the log on every scan.
        if lines.count * 2 < remote.lines { rewrite(host, lines, replacing: remote.lines) }
    }

    // MARK: - Writing

    /// Lines waiting to go to each host, sent together a moment later.
    private var outbox: [String: [String]] = [:]
    private var flushing: Task<Void, Never>?

    /// Queues a line for every configured host, so sidebar order syncs through any shared host
    /// even when one machine is offline or devices have different host lists.
    func shareAll(_ line: String) {
        let targets = hosts.hosts.map(\.name)
        if targets.isEmpty, let home = Self.layoutHost {
            share(home, line)
            return
        }
        for name in targets { share(name, line) }
    }

    /// Queues a line for a host; a failed write goes back to the front of the queue and is
    /// sent with the next line queued.
    func share(_ host: String, _ line: String) {
        outbox[host, default: []].append(line)
        guard flushing == nil else { return }
        flushing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            await self?.flushOutbox()
        }
    }

    /// Sends any queued state log lines right away, for app backgrounding.
    func flushNow() {
        guard !outbox.isEmpty else { return }
        flushing?.cancel()
        flushing = nil
        Task { [weak self] in await self?.flushOutbox() }
    }

    private func flushOutbox() async {
        let batch = outbox
        outbox = [:]
        flushing = nil
        for (name, lines) in batch {
            guard let host = hosts.host(named: name) else { continue }
            do {
                try await pool.run(Self.append(lines), on: host)
            } catch {
                outbox[name, default: []].insert(contentsOf: lines, at: 0)
            }
        }
    }

    /// Replaces the first `count` lines, the ones folded, and keeps any another device
    /// appended since they were read.
    private func rewrite(_ name: String, _ lines: [String], replacing count: Int) {
        guard let host = hosts.host(named: name) else { return }
        let command = Self.rewrite(lines, replacing: count)
        Task { try? await pool.run(command, on: host) }
    }

    /// Appends lines to the host's log. Not retried once sent: a line written twice would count
    /// twice toward folding.
    nonisolated static func append(_ lines: [String]) -> RemoteCommand<Void> {
        let quoted = lines.map(shellQuoted).joined(separator: " ")
        return RemoteCommand(.line("umask 077; mkdir -p ~/.local/state/swarm && chmod 700 ~/.local/state/swarm && printf '%s\\n' \(quoted) >> \(path)"),
                             timeout: RemoteTimeout.short, retry: .unsent)
    }

    /// Writes the folded lines in place of the first `count`. Not retried: a second run would
    /// replace lines it never read.
    nonisolated static func rewrite(_ lines: [String], replacing count: Int) -> RemoteCommand<Void> {
        let b64 = Data((lines.joined(separator: "\n") + "\n").utf8).base64EncodedString()
        return RemoteCommand(.line("mkdir -p ~/.local/state/swarm && { echo \(b64) | base64 -d; tail -n +\(count + 1) \(path); } > \(path).new && mv \(path).new \(path)"),
                             timeout: RemoteTimeout.short, retry: .unsent)
    }

    /// In the state folder (`HostPaths`), so cleaning the cache doesn't lose it.
    nonisolated private static let path = "~/.local/state/swarm/state.log"
}
