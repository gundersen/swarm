import Foundation
import Observation

/// Per-session marks (read, hidden, tag, icon, group), the list order and the session opened
/// last, on this device. One owner for all of it, saved as one value once per batch of changes.
/// Each change other devices should see goes out through `share`, which `StateLog` appends to
/// the session's host.
@MainActor
@Observable
final class SessionMarks {
    @ObservationIgnored var share: @MainActor (_ host: String, _ line: String) -> Void = { _, _ in }
    /// Sends a layout-wide line (such as sidebar order) to every configured host.
    @ObservationIgnored var shareAll: @MainActor (_ line: String) -> Void = { _ in }
    /// The host for single-host layout entries (such as the last open session).
    @ObservationIgnored var layoutHost: @MainActor () -> String? = { StateLog.layoutHost }
    /// Called when another device opened a session after this one did.
    @ObservationIgnored var openedElsewhere: @MainActor () -> Void = {}

    /// Every session's marks by id. Change them through the methods below, which share what syncs.
    private(set) var sessions: [String: Marks] = [:] {
        didSet { saveSoon() }
    }

    subscript(id: String) -> Marks { sessions[id] ?? Marks() }

    /// The list order by session id. New sessions go on top; activity never moves a row,
    /// since tmux counts merely opening a session as activity.
    var order: [String] = [] {
        didSet { saveSoon() }
    }
    /// Sessions placed by dragging; new sessions go below them.
    var placed: Set<String> = [] {
        didSet { saveSoon() }
    }
    /// When the order was last set, on any device.
    private(set) var orderAt: Double = 0 {
        didSet { saveSoon() }
    }
    /// The session opened last on any device, and when.
    private(set) var open = Stamped<String?>(nil) {
        didSet { saveSoon() }
    }
    /// Whether that was on this device.
    var openHere = false {
        didSet { saveSoon() }
    }
    var openSession: String? { open.value }

    /// Where each unread session was read up to when it was opened, for the unread line in
    /// its conversation, until it's left. Not saved: the line is for this visit.
    var readUpTo: [String: Double] = [:]

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var saving: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = Self.load(from: defaults)
        sessions = saved.sessions
        order = saved.order
        placed = Set(saved.placed)
        orderAt = saved.orderAt
        open = saved.open
        openHere = saved.openHere
    }

    // MARK: - Saving

    /// The saved marks, or the old keys' moved into one value and saved at once, so the move
    /// happens once even if the app quits before the next change.
    private static func load(from defaults: UserDefaults) -> SavedMarks {
        if let data = defaults.data(forKey: DefaultsKey.sessionsMarks),
           let saved = try? JSONDecoder().decode(SavedMarks.self, from: data) { return saved }
        guard let legacy = SavedMarks.legacy(in: defaults) else { return SavedMarks() }
        if let data = try? JSONEncoder().encode(legacy) { defaults.set(data, forKey: DefaultsKey.sessionsMarks) }
        return legacy
    }

    var saved: SavedMarks {
        var s = SavedMarks()
        s.sessions = sessions
        s.order = order
        s.placed = placed.sorted()
        s.orderAt = orderAt
        s.open = open
        s.openHere = openHere
        return s
    }

    /// Coalesces writes so frequent scan screen-hash updates don't encode UserDefaults every second.
    /// The encoding happens off the main actor; `MarksWriter` keeps only the newest write.
    private func saveSoon() {
        guard saving == nil else { return }
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            saving = nil
            flushSave()
        }
    }

    /// Writes saved marks now, for app backgrounding.
    func flushSave() {
        saving?.cancel()
        saving = nil
        saves += 1
        // UserDefaults is thread-safe, as its documentation says, but isn't marked Sendable.
        nonisolated(unsafe) let defaults = defaults
        let snapshot = saved
        let number = saves
        Task { await MarksWriter.shared.write(snapshot, number: number, to: defaults) }
    }

    @ObservationIgnored private var saves = 0

    // MARK: - Per session

    /// Changes one session's marks, dropping the entry once nothing is left in it.
    private func edit(_ id: String, _ change: (inout Marks) -> Void) {
        var m = self[id]
        change(&m)
        guard m != self[id] else { return }
        sessions[id] = m.isEmpty ? nil : m
    }

    func setHidden(_ isHidden: Bool, for id: String, at time: Double? = nil) {
        let now = time ?? Date.now.timeIntervalSince1970
        edit(id) { $0.hidden = Stamped(isHidden, at: now) }
        share(TmuxSession.host(ofID: id), StateLog.hideLine(id, hidden: isHidden, at: now))
    }

    func setTag(_ tag: SessionTag?, for id: String, at time: Double? = nil) {
        let now = time ?? Date.now.timeIntervalSince1970
        edit(id) { $0.tag = Stamped(tag, at: now) }
        share(TmuxSession.host(ofID: id), StateLog.tagLine(id, tag: tag, at: now))
    }

    func setIcon(_ icon: String?, for id: String, at time: Double? = nil) {
        let now = time ?? Date.now.timeIntervalSince1970
        edit(id) { $0.icon = Stamped(icon, at: now) }
        share(TmuxSession.host(ofID: id), StateLog.iconLine(id, icon: icon, at: now))
    }

    /// Marks the session unread from a message on, `readTo` being the time just before it, and shows
    /// the unread line there now; nil once it's opened again.
    func setUnread(_ readTo: Double?, for id: String, at time: Double? = nil) {
        let now = time ?? Date.now.timeIntervalSince1970
        edit(id) { $0.unread = Stamped(readTo, at: now) }
        if let readTo { readUpTo[id] = readTo }
        share(TmuxSession.host(ofID: id), StateLog.unreadLine(id, readTo: readTo, at: now))
    }

    /// Notes where a session started here came from, so other devices list it under the same one.
    func shareStart(of id: String, from origin: String, at t: Double) {
        let host = TmuxSession.host(ofID: id)
        guard host == TmuxSession.host(ofID: origin) else { return }
        share(host, StateLog.fromLine(id, origin: origin, at: t))
    }

    func setGroup(_ group: String?, for id: String, at time: Double? = nil) {
        let name = group.map(StateLog.clean).flatMap { $0.isEmpty ? nil : $0 }
        guard self[id].group.value != name else { return }
        let now = time ?? Date.now.timeIntervalSince1970
        edit(id) { $0.group = Stamped(name, at: now) }
        share(TmuxSession.host(ofID: id), StateLog.groupLine(id, group: name, at: now))
    }

    /// Sessions hidden from the list. They keep running.
    var hidden: Set<String> { Set(sessions.compactMap { $1.hidden.value ? $0 : nil }) }
    var tags: [String: SessionTag] { sessions.compactMapValues(\.tag.value) }
    var icons: [String: String] { sessions.compactMapValues(\.icon.value) }
    var groups: [String: String] { sessions.compactMapValues(\.group.value) }

    // MARK: - Read and unread

    /// Marks a session read and shares the change. Opening it keeps where it was read up to, for
    /// the unread line; messages arriving while it's open are read as they come and get no line.
    func markSeen(_ s: TmuxSession, opening: Bool = false) {
        let id = s.id
        let t = s.activity.timeIntervalSince1970
        let screen = s.screenHash
        let before = self[id]
        // Marked unread: opened again, the line goes where it was marked, and the mark is done.
        // Left or changed while still open, it stays unread.
        if opening, let marked = before.unread.value {
            readUpTo[id] = marked
            setUnread(nil, for: id)
        } else if opening, readUpTo[id] == nil, isUnread(s), let seen = before.seen {
            readUpTo[id] = seen
        }
        guard (before.seen ?? 0) < t || before.seenScreen != screen else { return }
        let seen = max(before.seen ?? 0, t)
        edit(id) {
            $0.seen = seen
            $0.seenScreen = screen
        }
        share(s.host, StateLog.seenLine(id, at: seen, screen: screen))
    }

    /// Whether the session has new activity and a changed screen since it was last open.
    func isUnread(_ s: TmuxSession) -> Bool { self[s.id].isUnread(s) }

    /// The last real activity: the agent's last message, else the last screen change.
    func lastActive(_ s: TmuxSession) -> Date { self[s.id].lastActive(s) }

    // MARK: - Scans

    /// Takes in one host's scan: records when its sessions were created and forgets the marks of
    /// any that is new under an old name, marks sessions seen for the first time as read, and
    /// notes screen changes. One write for all of it. Returns the sessions new under an old
    /// name, for the app to forget what it keeps of them.
    func noteScan(_ found: [TmuxSession], host: String) -> [String] {
        let reborn = found.filter { s in sessions[s.id]?.born.map { $0 != s.created.timeIntervalSince1970 } ?? false }
        for s in reborn { forget(s) }
        var next = sessions
        let live = Set(found.map(\.id))
        let now = Date.now.timeIntervalSince1970
        // An ended session's creation time is kept for a month, long enough to catch its name
        // coming back; its screen mark goes with it.
        let monthAgo = now - 30 * 24 * 3600
        for (id, m) in next where id.hasPrefix(host + "/") && !live.contains(id) {
            var kept = m
            kept.screen = nil
            if let born = kept.born, born <= monthAgo { kept.born = nil }
            next[id] = kept.isEmpty ? nil : kept
        }
        for s in found {
            var m = next[s.id] ?? Marks()
            m.born = s.created.timeIntervalSince1970
            let hash = s.screenHash
            if m.screen?.hash != hash { m.screen = Marks.ScreenChange(hash: hash, at: s.activity.timeIntervalSince1970) }
            if m.seen == nil {
                m.seen = s.activity.timeIntervalSince1970
                m.seenScreen = hash
            }
            next[s.id] = m
        }
        if next != sessions { sessions = next }
        let rebornIDs = Set(reborn.map(\.id))
        for s in found where !rebornIDs.contains(s.id) { dropEarlier(s) }
        return reborn.map(\.id)
    }

    /// Drops the synced marks set before the session was created, which belong to an earlier
    /// session of that name: what a device that never saw the old one end would still have.
    /// A time of 1 or less stands for a mark from before marks had times: its age is unknown, so it stays.
    private func dropEarlier(_ s: TmuxSession) {
        clearMarks(of: s, keepingUntimed: true)
    }

    /// Clears the synced marks set before the session was created. The clears are dated at its
    /// creation, not now: dated now, they beat a mark another device set on the new session,
    /// as a Mac waking from sleep once cleared the tag an iPhone had just given it.
    private func clearMarks(of s: TmuxSession, keepingUntimed: Bool) {
        let id = s.id
        // A few seconds' margin covers the device's and the host's clocks differing.
        let created = s.created.timeIntervalSince1970 - 5
        let m = self[id]
        func earlier<V>(_ mark: Stamped<V>) -> Bool { mark.at < created && (!keepingUntimed || mark.at > 1) }
        if m.group.value != nil, earlier(m.group) { setGroup(nil, for: id, at: created) }
        if m.tag.value != nil, earlier(m.tag) { setTag(nil, for: id, at: created) }
        if m.icon.value != nil, earlier(m.icon) { setIcon(nil, for: id, at: created) }
        if m.hidden.value, earlier(m.hidden) { setHidden(false, for: id, at: created) }
        if m.unread.value != nil, earlier(m.unread) { setUnread(nil, for: id, at: created) }
    }

    /// Drops the marks of the session of this name before, sharing the change so other devices
    /// drop theirs too, and keeps any set on this one since it started.
    private func forget(_ s: TmuxSession) {
        let id = s.id
        // An order set since the session started, here or taken from another device before this
        // scan, already places it; dropping it from that put it on top here and nowhere else.
        if orderAt < s.created.timeIntervalSince1970 - 5 {
            order.removeAll { $0 == id }
            placed.remove(id)
        }
        clearMarks(of: s, keepingUntimed: false)
        edit(id) {
            $0.seen = nil
            $0.seenScreen = nil
            $0.screen = nil
        }
        readUpTo[id] = nil
    }

    /// Forgets the read marks of sessions gone from hosts that answered.
    func forgetReads(keeping live: Set<String>, answered: Set<String>) {
        let gone = sessions.filter { id, m in
            m.seen != nil && !live.contains(id) && answered.contains(TmuxSession.host(ofID: id))
        }
        guard !gone.isEmpty else { return }
        var next = sessions
        for (id, m) in gone {
            var kept = m
            kept.seen = nil
            kept.seenScreen = nil
            next[id] = kept.isEmpty ? nil : kept
        }
        sessions = next
    }

    /// Moves every mark from a renamed session's old id to its new one, and shares them.
    func migrate(_ old: String, to new: String, host: String) {
        order = order.map { $0 == old ? new : $0 }
        if placed.remove(old) != nil { placed.insert(new) }
        guard let moved = sessions[old] else {
            if order.contains(new) { shareOrder() }
            return
        }
        var next = sessions
        next[old] = nil
        if var existing = next[new], existing.born == moved.born {
            existing.adopt(synced: moved, tiesWin: false)
            next[new] = existing
        } else {
            next[new] = moved
        }
        sessions = next

        let now = Date.now.timeIntervalSince1970
        if let t = moved.seen { share(host, StateLog.seenLine(new, at: t, screen: moved.seenScreen ?? "")) }
        if moved.hidden.isSet || moved.hidden.value { setHidden(moved.hidden.value, for: new) }
        if moved.tag.isSet || moved.tag.value != nil { setTag(moved.tag.value, for: new) }
        if moved.icon.isSet || moved.icon.value != nil { setIcon(moved.icon.value, for: new) }
        if let readTo = moved.unread.value { setUnread(readTo, for: new) }
        if moved.group.isSet || moved.group.value != nil {
            // `setGroup` skips a group that's already set; the new id still needs its line.
            edit(new) { $0.group.at = now }
            share(host, StateLog.groupLine(new, group: moved.group.value, at: now))
        }
        if order.contains(new) { shareOrder() }
    }

    // MARK: - From other devices

    /// Takes the synced marks a host's log has that are newer than this device's.
    func adopt(_ remote: [String: Marks]) {
        var next = sessions
        for (id, theirs) in remote {
            var m = next[id] ?? Marks()
            m.adopt(synced: theirs, tiesWin: false)
            next[id] = m.isEmpty ? nil : m
        }
        if next != sessions { sessions = next }
    }

    /// Offers the host the sessions hidden before marks had times, dated 1 so any later change
    /// on any device wins.
    func offerUntimed(on host: String) {
        for (id, m) in sessions where id.hasPrefix(host + "/") && m.hidden.value && !m.hidden.isSet {
            edit(id) { $0.hidden.at = 1 }
            share(host, StateLog.hideLine(id, hidden: true, at: 1))
        }
    }

    // MARK: - Order

    func shareOrder() {
        let now = max(floor(Date.now.timeIntervalSince1970), floor(orderAt) + 1)
        orderAt = now
        shareAll(StateLog.orderLine(order, placed: placed, at: now))
    }

    /// Offers the layout host this device's order from before the order synced, dated 1.
    func offerUntimedOrder() {
        guard orderAt == 0, !order.isEmpty else { return }
        orderAt = 1
        shareAll(StateLog.orderLine(order, placed: placed, at: 1))
    }

    /// Another device's order, when it's newer: its sessions first, then any it didn't know that
    /// aren't running, kept for when their host answers. Running sessions it didn't know are left
    /// out, so the list places them as new, as every device does: put after the rest, they sank
    /// to the bottom here and stayed on top elsewhere. Returns whether it was taken.
    @discardableResult
    func adoptOrder(_ theirs: StateLog.Order, live: Set<String> = []) -> Bool {
        guard theirs.at > orderAt else { return false }
        let known = Set(theirs.ids)
        order = theirs.ids + order.filter { !known.contains($0) && !live.contains($0) }
        placed = Set(theirs.placed)
        orderAt = theirs.at
        return true
    }

    // MARK: - The session open last

    /// A session opened here, shared with the other devices.
    func shareOpen(_ id: String) {
        guard let home = layoutHost(), id != open.value || !openHere else { return }
        let now = Date.now.timeIntervalSince1970
        open = Stamped(id, at: now)
        openHere = true
        share(home, StateLog.openLine(id, at: now))
    }

    /// A session another device opened, when that came after the last one opened here.
    func adoptOpen(_ theirs: Stamped<String>) {
        guard theirs.at > open.at else { return }
        open = Stamped(theirs.value, at: theirs.at)
        openHere = false
        openedElsewhere()
    }

    #if DEBUG
    /// Made-up marks for demo mode, set without sharing.
    func showDemo(order: [String], tags: [String: SessionTag], icons: [String: String], groups: [String: String]) {
        self.order = order
        var next: [String: Marks] = [:]
        for (id, tag) in tags { next[id, default: Marks()].tag = Stamped(tag, at: 1) }
        for (id, icon) in icons { next[id, default: Marks()].icon = Stamped(icon, at: 1) }
        for (id, group) in groups { next[id, default: Marks()].group = Stamped(group, at: 1) }
        sessions = next
    }
    #endif
}

/// Encodes and writes saved marks off the main actor. Writes are numbered, and one that comes
/// after a newer one is dropped, since an actor doesn't promise to run its calls in order.
actor MarksWriter {
    static let shared = MarksWriter()
    private var last: [ObjectIdentifier: Int] = [:]

    func write(_ marks: SavedMarks, number: Int, to defaults: UserDefaults) {
        let key = ObjectIdentifier(defaults)
        guard number > last[key, default: 0] else { return }
        last[key] = number
        guard let data = try? JSONEncoder().encode(marks) else { return }
        defaults.set(data, forKey: DefaultsKey.sessionsMarks)
    }
}
