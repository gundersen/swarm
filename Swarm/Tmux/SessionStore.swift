import Foundation
import Observation
import os

/// Every tmux session on every host, kept fresh while the app is open.
/// Starts from the cached last scan; each host's answer replaces its rows as it arrives.
@MainActor
@Observable
final class SessionStore {
    private enum Timing {
        /// How long a failing host keeps its rows.
        static let staleHostRemoval: TimeInterval = 600
        static let publishDelay: Duration = .milliseconds(400)
    }

    private(set) var sessions: [TmuxSession] = [] {
        didSet { index() }
    }
    /// Each session by id, so a lookup isn't a walk through the list.
    private(set) var byID: [String: TmuxSession] = [:]
    /// Each session's identity, written only when a session comes, goes or changes identity.
    /// For views that need to know which session an id is, but not what it's doing, so a scan
    /// that only changes screens doesn't redraw them.
    private(set) var identities: [String: Identity] = [:]

    /// What makes a session the one a view was built for: tmux's creation time and the agent
    /// (a new session under an old name, or another agent, is a different one), plus the
    /// name and branch a pane's header shows.
    struct Identity: Equatable {
        var created: Date
        var agent: AgentKind?
        var name: String
        var branch: String?

        init(_ s: TmuxSession) {
            created = s.created
            agent = s.agent?.kind
            name = s.name
            branch = s.branch
        }

        /// Whether the agent's conversation can be shown, as `TmuxSession.hasConversation`.
        var hasConversation: Bool { agent.flatMap(Agents.plugin)?.transcripts != nil }
    }

    func session(id: String) -> TmuxSession? { byID[id] }
    func identity(of id: String) -> Identity? { identities[id] }

    private func index() {
        byID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let next = byID.mapValues(Identity.init)
        if next != identities { identities = next }
    }

    /// The list as the sidebar draws it.
    private(set) var sidebar = Sidebar()
    /// Whether the sidebar lists hidden sessions too. Not saved: they hide again next launch.
    var showHidden = false {
        didSet { refreshSidebar() }
    }
    @ObservationIgnored private var sidebarGeneration = 0

    /// Works the sidebar out again now, and again whenever anything it read changes. Actions
    /// call it at once, so a change made in an animation animates; scans and other devices'
    /// changes come through the tracking, coalesced into one pass on the next turn.
    func refreshSidebar() {
        sidebarGeneration += 1
        let generation = sidebarGeneration
        let next = withObservationTracking { makeSidebar() } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, generation == self.sidebarGeneration else { return }
                self.refreshSidebar()
            }
        }
        if next != sidebar { sidebar = next }
    }

    private(set) var hostState: [String: HostState] = [:]
    /// Whether any host has answered or failed since launch. A flag, not the scan's time: that
    /// changed on every scan and redrew every view that checked it.
    private(set) var hasScanned = false

    /// Whether the row comes from an earlier scan because its host hasn't answered since launch or is unreachable.
    func isStale(_ s: TmuxSession) -> Bool {
        switch hostState[s.host] {
        case .ok: false
        default: true
        }
    }

    enum HostState: Equatable {
        case scanning
        case ok(Int)
        case failed(String)
    }


    private let hosts: HostStore
    private let interval: @MainActor @Sendable () -> Double
    private let pool = ConnectionPool.shared
    let marks: SessionMarks
    @ObservationIgnored private let log: StateLog
    @ObservationIgnored private let cache = SessionCache()
    @ObservationIgnored private let restore = SessionRestore()
    /// Called once a burst of host answers settles, for notifications and the Live Activity.
    @ObservationIgnored var onPublish: ((SessionStore) -> Void)?
    /// The session each started one was started from, and when, to list it right after. Kept
    /// while the session lives, so a device that sees it late places it as every other device did.
    @ObservationIgnored var startedFrom: [String: Stamped<String>] = [:]
    /// Called for a session that's new under the name of one that ended, whose marks are gone.
    @ObservationIgnored var onNewUnderOldName: @MainActor (String) -> Void = { _ in }
    /// Called when a session's id changes because it was renamed on the host.
    @ObservationIgnored var onRename: @MainActor (String, String) -> Void = { _, _ in }
    /// Called with each command an agent sends, once.
    @ObservationIgnored var onCommand: @MainActor (HostCommands.Command) -> Void = { _ in }

    init(hosts: HostStore, interval: @escaping @MainActor @Sendable () -> Double) {
        self.hosts = hosts
        self.interval = interval
        let marks = SessionMarks()
        let log = StateLog(hosts: hosts, marks: marks)
        self.marks = marks
        self.log = log
        marks.share = { [weak log] host, line in log?.share(host, line) }
        marks.shareAll = { [weak log] line in log?.shareAll(line) }
        marks.layoutHost = { [weak log] in log?.resolvedLayoutHost }
        log.arrange = { [weak self] in self?.arrange() }
        loadCache()
        refreshSidebar()
    }

    // MARK: - Hosts

    /// One monitor per host, so a slow or unreachable machine delays only its own rows. Each
    /// runs its own scans and command watch; this store only takes in what they find.
    @ObservationIgnored private var monitors: [String: HostMonitor] = [:]
    @ObservationIgnored private var listeners: [String: Task<Void, Never>] = [:]
    /// The newest scan taken in from each host's monitor, by its number.
    @ObservationIgnored private var taken: [String: Int] = [:]
    /// When each host's scans started failing; its rows stay through a brief outage.
    @ObservationIgnored private var failingSince: [String: Date] = [:]
    @ObservationIgnored private var publishing: Task<Void, Never>?
    @ObservationIgnored private var isPolling = false

    /// Keeps every host watched while the app is in front.
    func startPolling() {
        #if DEBUG
        if DemoMode.isOn { return }
        #endif
        guard !isPolling else { return }
        isPolling = true
        syncMonitors()
    }

    /// Stops the scans. The Mac keeps following agents' commands in the background, so a file
    /// an agent opens is there when you come back.
    func stopPolling() {
        isPolling = false
        for monitor in monitors.values {
            control {
                await monitor.stopScanning()
                #if os(iOS)
                await monitor.stopCommands()
                #endif
            }
        }
    }

    @ObservationIgnored private var controlling: Task<Void, Never>?

    /// Runs starts and stops in the order they were asked for: a stop and a quick start again,
    /// as when the app goes away and comes right back, must not land the other way round.
    private func control(_ action: @escaping @Sendable () async -> Void) {
        let previous = controlling
        controlling = Task {
            await previous?.value
            await action()
        }
    }

    /// Makes a monitor for each new host, ends those of removed hosts, and does it again
    /// whenever the hosts change.
    private func syncMonitors() {
        let names = withObservationTracking { Set(hosts.hosts.map(\.name)) } onChange: { [weak self] in
            Task { @MainActor in self?.syncMonitors() }
        }
        for (name, monitor) in monitors where !names.contains(name) {
            control { await monitor.finish() }
            monitors[name] = nil
            listeners[name] = nil
            taken[name] = nil
            failingSince[name] = nil
        }
        dropRemovedHosts()
        guard isPolling else { return }
        for name in names {
            let monitor = monitor(for: name)
            control {
                await monitor.startScanning()
                await monitor.startCommands()
            }
        }
    }

    /// The host's monitor, made and listened to on first use.
    private func monitor(for name: String) -> HostMonitor {
        if let monitor = monitors[name] { return monitor }
        let hosts = hosts
        let monitor = HostMonitor(name: name, resolve: { hosts.host(named: $0) }, interval: interval)
        monitors[name] = monitor
        if hostState[name] == nil { hostState[name] = .scanning }
        listeners[name] = Task { [weak self] in
            for await event in monitor.events { self?.handle(event, from: name) }
        }
        return monitor
    }

    /// Scans every host in parallel and returns once each has answered or failed.
    func refresh() async {
        dropRemovedHosts()
        let all = hosts.hosts.map { ($0.name, monitor(for: $0.name)) }
        await withTaskGroup(of: (String, HostEvent?).self) { group in
            for (name, monitor) in all { group.addTask { (name, await monitor.scan()) } }
            for await (name, event) in group {
                if let event { handle(event, from: name) }
            }
        }
    }

    /// Takes in what a monitor found. A scan arrives twice when `refresh` asked for it, through
    /// the call and the monitor's events, and a slow poll can finish after a newer scan: the
    /// numbers keep only the newest.
    private func handle(_ event: HostEvent, from name: String) {
        switch event {
        case .scanned(let snapshot, let number):
            guard isNewest(number, from: name) else { return }
            apply(snapshot, from: name)
        case .failed(let error, let number):
            guard isNewest(number, from: name) else { return }
            markHostFailed(name, error)
            arrange()
        case .command(let command):
            onCommand(command)
            return
        case .feed(let feed):
            Logger.scan.info("\(name, privacy: .public): \(feed == .streaming ? "streaming" : "polling", privacy: .public)")
            return
        }
        if !hasScanned { hasScanned = true }
        publishSoon()
    }

    private func isNewest(_ number: Int, from name: String) -> Bool {
        guard number > taken[name, default: 0] else { return false }
        taken[name] = number
        return true
    }

    private func apply(_ snapshot: HostScan.Snapshot, from name: String) {
        guard let host = hosts.host(named: name) else { return }
        if let chunk = snapshot.log {
            if let shared = log.absorb(chunk, host: name) { log.merge(shared, host: name, live: Set(sessions.map(\.id))) }
            // A session an agent just started goes under the agent's session.
            // Whether the start is this one, not an earlier session's of the same name, is told by
            // its creation time in `arrange`: telling by how recent it is placed it under its
            // origin only on a device that looked within minutes, and on top on the others.
            for (id, anchor) in chunk.from { startedFrom[id] = anchor }
        }
        let found = snapshot.sessions
        let previous = sessions.filter { $0.host == name }
        let renames = Self.detectedRenames(from: previous, to: found)
        for (old, new) in renames { marks.migrate(old, to: new, host: name) }
        provisioner.prepare(host, kitMissing: snapshot.kitMissing)
        let lost = restore.note(host: name, boot: snapshot.boot,
                                sessions: SessionRestore.saved(found, order: marks.order, placed: marks.placed) { marks[$0] })
        if let boot = snapshot.boot, !lost.isEmpty { startAgain(lost, on: host, boot: boot) }
        for id in marks.noteScan(found, host: name) { onNewUnderOldName(id) }
        putBack(restore.arrived(found))
        failingSince[name] = nil
        if hostState[name] != .ok(found.count) { hostState[name] = .ok(found.count) }
        // Arrange before writing `sessions` so multi-host scans write `sessions` and `index()` once.
        let merged = sessions.filter { $0.host != name } + found
        arrange(merged)
        for (old, new) in renames { onRename(old, new) }
    }

    /// Starts a restarted machine's sessions again, then scans it, so they show up at once.
    private func startAgain(_ sessions: [SessionRestore.Saved], on host: Host, boot: String) {
        Logger.scan.info("\(host.name, privacy: .public) restarted: starting \(sessions.count) sessions again")
        Task {
            guard let started = try? await pool.run(SessionRestore.command(sessions, host: host.name, boot: boot), on: host),
                  !started.isEmpty else { return }
            restore.started(sessions.filter { started.contains($0.id(host: host.name)) }, host: host.name)
            await refresh()
        }
    }

    /// Gives sessions started again their group, tag, icon and place in the list back. Dated now,
    /// these win over the clears every device makes for a session new under an old name.
    private func putBack(_ back: [(id: String, saved: SessionRestore.Saved)]) {
        guard !back.isEmpty else { return }
        var order = marks.order
        for (id, s) in back {
            if let group = s.group { marks.setGroup(group, for: id) }
            if let tag = s.tag { marks.setTag(tag, for: id) }
            if let icon = s.icon { marks.setIcon(icon, for: id) }
            if s.hidden { marks.setHidden(true, for: id) }
            if s.placed { marks.placed.insert(id) }
            order = SessionRestore.order(order, putting: id, after: s.after)
        }
        marks.order = order
        marks.shareOrder()
    }

    /// Pairs sessions that disappeared from a host with ones that appeared on the same host and
    /// tmux server with the same creation time, when the match is unambiguous: those were renamed.
    static func detectedRenames(from previous: [TmuxSession], to found: [TmuxSession]) -> [(old: String, new: String)] {
        let previousIDs = Set(previous.map(\.id))
        let foundIDs = Set(found.map(\.id))
        let gone = previous.filter { !foundIDs.contains($0.id) }
        let added = found.filter { !previousIDs.contains($0.id) }
        guard !gone.isEmpty, !added.isEmpty else { return [] }
        var pairs: [(old: String, new: String)] = []
        for old in gone {
            let matches = added.filter {
                $0.host == old.host && $0.socket == old.socket && $0.created == old.created
            }
            guard matches.count == 1, let match = matches.first else { continue }
            let reverse = gone.filter {
                $0.host == match.host && $0.socket == match.socket && $0.created == match.created
            }
            if reverse.count == 1 { pairs.append((old.id, match.id)) }
        }
        return pairs
    }

    /// Keeps a failing host's rows, dimmed, until it has failed for `staleHostRemoval`.
    private func markHostFailed(_ name: String, _ error: SwarmError) {
        Logger.scan.error("\(name, privacy: .public): \(String(describing: error), privacy: .public)")
        if hostState[name] != .failed(error.shortLabel) { hostState[name] = .failed(error.shortLabel) }
        let since = failingSince[name] ?? .now
        failingSince[name] = since
        if Date.now.timeIntervalSince(since) > Timing.staleHostRemoval { sessions.removeAll { $0.host == name } }
    }

    private func dropRemovedHosts() {
        let names = Set(hosts.hosts.map(\.name))
        if sessions.contains(where: { !names.contains($0.host) }) { sessions.removeAll { !names.contains($0.host) } }
        hostState = hostState.filter { names.contains($0.key) }
    }


    /// Saves the cache and calls `onPublish` once a burst of host answers settles.
    private func publishSoon() {
        publishing?.cancel()
        publishing = Task { [weak self] in
            try? await Task.sleep(for: Timing.publishDelay)
            guard let self, !Task.isCancelled else { return }
            saveCache()
            onPublish?(self)
        }
    }

    /// Puts sessions in the saved order (see `SessionOrdering`) and forgets the read marks of
    /// sessions gone from hosts that answered. Writes back only what changed: each write notifies
    /// every view that reads it, and saves the marks.
    private func arrange(_ input: [TmuxSession]? = nil) {
        let current = input ?? sessions
        let answered = Set(hostState.compactMap { if case .ok = $1 { $0 } else { nil } })
        let result = SessionOrdering.arrange(current, order: marks.order, dragged: marks.placed, groups: marks.groups,
                                             startedFrom: SessionOrdering.origins(startedFrom, of: current), answered: answered)
        let live = Set(result.sessions.map(\.id))
        startedFrom = startedFrom.filter { live.contains($0.key) || Date.now.timeIntervalSince1970 - $0.value.at < 600 }
        for (id, group) in result.joinGroup { marks.setGroup(group, for: id) }
        if result.sessions != sessions { sessions = result.sessions }
        if result.order != marks.order { marks.order = result.order }
        marks.forgetReads(keeping: live, answered: answered)
    }

    // MARK: - Per session

    var hidden: Set<String> { marks.hidden }
    var tags: [String: SessionTag] { marks.tags }
    func isUnread(_ s: TmuxSession) -> Bool { marks.isUnread(s) }
    func lastActive(_ s: TmuxSession) -> Date { marks.lastActive(s) }
    func setHidden(_ isHidden: Bool, for id: String) {
        marks.setHidden(isHidden, for: id)
        refreshSidebar()
    }
    func setTag(_ tag: SessionTag?, for id: String) {
        marks.setTag(tag, for: id)
        refreshSidebar()
    }
    var icons: [String: String] { marks.icons }
    func setIcon(_ icon: String?, for id: String) {
        marks.setIcon(icon, for: id)
        refreshSidebar()
    }

    // MARK: - Groups

    var groups: [String: String] { marks.groups }
    func setGroup(_ group: String?, for id: String) {
        marks.setGroup(group, for: id)
        refreshSidebar()
    }

    /// The groups in use, in list order.
    var groupNames: [String] { sidebar.groupNames }

    /// Groups folded shut in the sidebar, on this device.
    var collapsedGroups: Set<String> = Set(UserDefaults.standard.stringArray(forKey: DefaultsKey.sessionsCollapsedGroups) ?? []) {
        didSet {
            UserDefaults.standard.set(Array(collapsedGroups), forKey: DefaultsKey.sessionsCollapsedGroups)
            refreshSidebar()
        }
    }

    func toggleGroup(_ group: String) {
        if collapsedGroups.remove(group) == nil { collapsedGroups.insert(group) }
    }

    func renameGroup(_ old: String, to new: String) {
        let name = StateLog.clean(new)
        guard !name.isEmpty, name != old else { return }
        for (id, g) in marks.groups where g == old { marks.setGroup(name, for: id) }
        if collapsedGroups.remove(old) != nil { collapsedGroups.insert(name) }
        refreshSidebar()
    }

    /// Takes every session out of the group; the sessions stay where they are.
    func ungroup(_ group: String) {
        for (id, g) in marks.groups where g == group { marks.setGroup(nil, for: id) }
        collapsedGroups.remove(group)
        refreshSidebar()
    }

    /// Marks the session unread from a message on, so it shows unread until it's opened again,
    /// with the unread line at that message. A second's grace less, the line's own.
    func markUnread(_ id: String, from date: Date) {
        marks.setUnread(date.timeIntervalSince1970 - 1.001, for: id)
    }

    /// `opening`: the session just came into view, so what's unread now gets the unread line.
    func markSeen(_ id: String, opening: Bool = false) {
        guard let s = byID[id] else { return }
        marks.markSeen(s, opening: opening)
    }

    // MARK: - Machines

    let provisioner = HostProvisioner()
    /// What kind of machine each host is, detected once and remembered.
    var machines: [String: Machine] { provisioner.machines }

    /// Flushes pending state log lines immediately, before the app suspends.
    func flushStateLog() { log.flushNow() }

    /// Moves `id` just before `target`, or to the end without one, in a list that may skip rows.
    func move(_ id: String, before target: String?, share: Bool = true) {
        guard id != target, let from = sessions.firstIndex(where: { $0.id == id }) else { return }
        marks.placed.insert(id)
        var list = sessions
        let item = list.remove(at: from)
        let to = target.flatMap { t in list.firstIndex { $0.id == t } } ?? list.count
        list.insert(item, at: to)
        sessions = list
        let shown = list.map(\.id)
        marks.order = shown + marks.order.filter { !shown.contains($0) }
        if share { marks.shareOrder() }
        refreshSidebar()
    }

    // MARK: - Actions

    /// A session as Reopen Closed Session starts it again: its folder, its agent's conversation,
    /// and its group, tag, icon and place in the list.
    func saved(_ s: TmuxSession) -> SessionRestore.Saved? {
        SessionRestore.saved([s], order: marks.order, placed: marks.placed) { marks[$0] }.first
    }

    /// Starts a closed session again as the restore after a reboot does, then scans its machine,
    /// so it shows up with its marks back. Returns its id, or nil when nothing was started, such as
    /// when a session by that name runs again already.
    func reopen(_ saved: SessionRestore.Saved, on host: Host) async -> String? {
        guard let started = try? await pool.run(SessionRestore.command([saved], host: host.name, boot: nil), on: host),
              let id = started.first else { return nil }
        restore.started([saved], host: host.name)
        await refresh()
        return id
    }

    func kill(_ s: TmuxSession) async throws {
        guard let host = hosts.host(named: s.host) else { return }
        sessions.removeAll { $0.id == s.id }
        try await pool.run(TmuxCommand(s).kill, on: host)
        await refresh()
    }

    @discardableResult
    func rename(_ s: TmuxSession, to newName: String) async throws -> String? {
        guard let host = hosts.host(named: s.host) else { return nil }
        let clean = Self.sanitize(newName)
        guard !clean.isEmpty, clean != s.name else { return nil }
        try await pool.run(TmuxCommand(s).rename(to: clean), on: host)
        let newID = TmuxSession.id(host: s.host, socket: s.socket, name: clean)
        if let i = sessions.firstIndex(where: { $0.id == s.id }) {
            marks.migrate(s.id, to: newID, host: s.host)
            var renamed = sessions[i]
            renamed.name = clean
            sessions[i] = renamed
            arrange()
            refreshSidebar()
            publishSoon()
        }
        let hostName = s.host
        Task {
            if let event = await monitor(for: hostName).scan() { handle(event, from: hostName) }
        }
        return newID
    }

    /// Swaps `:`, `.` and spaces for dashes, since tmux reads `:` and `.` as target separators.
    static func sanitize(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"[:. ]"#, with: "-", options: .regularExpression)
    }

    // MARK: - Cache

    private func loadCache() {
        guard let saved = cache.load() else { return }
        sessions = saved
        arrange()
    }

    private func saveCache() { cache.save(sessions) }
}

#if DEBUG
extension SessionStore {
    /// Shows made-up sessions as one finished scan, for demo mode.
    func showDemo(_ demo: [TmuxSession]) {
        sessions = demo.map { s in
            var s = s
            s.screenDigest = HostScan.screenHash(s)
            return s
        }
        for host in Set(demo.map(\.host)) {
            hostState[host] = .ok(demo.filter { $0.host == host }.count)
            provisioner.machines[host] = host == "mini" ? .macMini : .macbook
        }
        hasScanned = true
    }
}
#endif
