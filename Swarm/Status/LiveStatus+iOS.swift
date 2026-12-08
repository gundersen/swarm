import ActivityKit
import Foundation
import Observation
import UIKit
import os

/// Runs the Live Activity: started when a session waits for you or has news, updated after
/// each scan, ended when there's nothing new.
@MainActor @Observable
final class LiveStatus {
    static let shared = LiveStatus()
    private var activity: Activity<SwarmActivity>?
    @ObservationIgnored private var last: SwarmActivity.ContentState?
    /// Swiped away by the user; stays away until everything is quiet again, or `show()`.
    private var dismissed = false
    /// Whether the last scan had a session waiting, with unread news, or reporting progress.
    private(set) var hasContent = false
    @ObservationIgnored private var watcher: Task<Void, Never>?
    /// The last update on its way to the activity, which a background wake waits for before iOS suspends the app.
    @ObservationIgnored private var updating: Task<Void, Never>?
    /// The last scan, so `show()` can start the activity without waiting for the next.
    @ObservationIgnored private var lastScan: (sessions: [TmuxSession], hidden: Set<String>, unread: Set<String>)?

    /// Whether the activity shows, so the hosts know to wake the app to update it.
    var isShowing: Bool { activity != nil }

    /// Whether Settings offers to show it: there's something to show, and it isn't showing.
    var canShow: Bool { hasContent && activity == nil && NotifySettings.shared.live != .off }

    /// Brings the activity back after it was swiped away or closed. Needs the app in the
    /// foreground, as Settings is when it asks.
    func show() {
        dismissed = false
        last = nil
        guard let scan = lastScan else { return }
        update(scan.sessions, hidden: scan.hidden, unread: scan.unread)
    }
    /// The activity this build started, kept so a relaunch can adopt it.
    private static let savedKey = DefaultsKey.liveActivity
    /// Bumped when ContentState changes shape, so an older activity is replaced, not read.
    private static let layout = 3
    /// How recent a working session's last message must be to show it.
    private static let newsWindow: TimeInterval = 10 * 60

    /// Updates the activity only when its content changes or every few minutes, and starts a
    /// new one only in the foreground, since iOS refuses to start one in the background.
    func update(_ sessions: [TmuxSession], hidden: Set<String>, unread: Set<String>) {
        let log = Logger.live
        lastScan = (sessions, hidden, unread)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { log.error("live activities off"); return }
        let mode = NotifySettings.shared.live
        guard mode != .off else { dismissed = false; end(); return }
        func clean(_ s: String?) -> String? {
            guard let s else { return nil }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : String(t.prefix(160))
        }
        /// When the session last had news: its last message, or tmux's last output.
        func latest(_ s: TmuxSession) -> Date { s.run?.lastMessage ?? s.activity }
        let shown = sessions.filter { !hidden.contains($0.id) }
        let waiting = shown.filter { $0.state == .needsYou }
        let working = mode == .all ? shown.filter { $0.state == .working } : []
        let fresh = mode == .all
            ? shown.filter { $0.state != .needsYou && $0.state != .working && unread.contains($0.id) }
                .sorted { latest($0) > latest($1) }
            : []
        // A working session earns a row only with something it wrote lately: its thinking line
        // alone told nothing, and a session with no news needn't show.
        let reporting = working
            .filter { s in clean(s.news) != nil
                && s.run?.lastMessage.map { Date.now.timeIntervalSince($0) < Self.newsWindow } ?? true }
            .sorted { latest($0) > latest($1) }
        log.info("scan: \(waiting.count) waiting, \(working.count) working, \(reporting.count) reporting, \(fresh.count) new")
        let anything = !(waiting.isEmpty && reporting.isEmpty && fresh.isEmpty)
        if hasContent != anything { hasContent = anything }
        if !anything {
            dismissed = false
            end()
            return
        }
        guard !dismissed else { return }
        adopt()
        /// The agent's last reply from its transcript, or the latest message on its screen.
        func news(_ s: TmuxSession) -> String? { clean(s.news) }
        // Most pressing first: a question for you, then replies you haven't read, then news from work in progress.
        let pressing: [(row: SwarmActivity.Row, at: Date)] =
            waiting.map { (.init(kind: .waiting, name: $0.name,
                                 detail: clean($0.screen.prompt?.question) ?? news($0) ?? "Waiting for you"), latest($0)) }
            + fresh.map { (.init(kind: .fresh, name: $0.name, detail: news($0) ?? clean($0.title)), latest($0)) }
            + reporting.map { (.init(kind: .working, name: $0.name, detail: news($0)), latest($0)) }
        let rows = Self.newestFirst(pressing)
        var state = SwarmActivity.ContentState(
            waiting: waiting.count, working: working.count, fresh: fresh.count,
            rows: Array(rows.prefix(3)), news: rows.count, updated: last?.updated ?? .now)
        let stale = Date.now.timeIntervalSince(state.updated) > 4 * 60
        guard state != last || stale else { return }
        state.updated = .now
        last = state
        let content = ActivityContent(state: state, staleDate: Date.now.addingTimeInterval(30 * 60))
        if let activity {
            let id = activity.id
            let previous = updating
            updating = Task {
                await previous?.value
                await Self.update(id, to: content)
            }
            return
        }
        guard UIApplication.shared.applicationState != .background else {
            last = nil
            return
        }
        let old = Activity<SwarmActivity>.activities.map(\.id)
        Task { await Self.end(old) }
        do {
            let started = try Activity.request(attributes: SwarmActivity(), content: content)
            activity = started
            UserDefaults.standard.set("\(started.id) \(Self.layout)", forKey: Self.savedKey)
            watch(started)
            log.info("started: \(state.rows.count) rows")
        } catch {
            last = nil
            log.error("request failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// The newest message on top, whatever its kind, then the rest most pressing first: the card
    /// shows two rows, and the newest message was cut off below older ones.
    static func newestFirst(_ rows: [(row: SwarmActivity.Row, at: Date)]) -> [SwarmActivity.Row] {
        guard let newest = rows.indices.max(by: { rows[$0].at < rows[$1].at }) else { return [] }
        var ordered = rows.map(\.row)
        ordered.insert(ordered.remove(at: newest), at: 0)
        return ordered
    }

    /// Returns once the activity shows the last update, for a background wake to wait on before
    /// iOS suspends the app.
    func finishUpdates() async {
        await updating?.value
    }

    /// Adopts the activity still showing after a relaunch, if this build started it.
    private func adopt() {
        guard activity == nil,
              let saved = UserDefaults.standard.string(forKey: Self.savedKey),
              let found = Activity<SwarmActivity>.activities.first(where: {
                  saved == "\($0.id) \(Self.layout)" && Self.showing($0.activityState)
              }) else { return }
        activity = found
        last = found.content.state
        watch(found)
    }

    private static func showing(_ state: ActivityState) -> Bool {
        state == .active || state == .stale
    }

    /// Notices when the activity stops (iOS ends it after eight hours, or the user swipes it away).
    /// Going straight from showing to dismissed means a swipe.
    private func watch(_ activity: Activity<SwarmActivity>) {
        watcher?.cancel()
        watcher = Task { [weak self] in
            var previous = activity.activityState
            for await state in activity.activityStateUpdates {
                guard let self, self.activity?.id == activity.id else { return }
                if !Self.showing(state) {
                    if state == .dismissed && Self.showing(previous) { self.dismissed = true }
                    self.activity = nil
                    self.last = nil
                    return
                }
                previous = state
            }
        }
    }

    private func end() {
        last = nil
        watcher?.cancel()
        watcher = nil
        UserDefaults.standard.removeObject(forKey: Self.savedKey)
        let all = Activity<SwarmActivity>.activities.map(\.id)
        activity = nil
        Task { await Self.end(all) }
    }

    // `Activity` isn't Sendable, so the updates and ends that run off the main actor look up
    // their own instances by id instead of taking the main actor's.

    private nonisolated static func update(_ id: String, to content: ActivityContent<SwarmActivity.ContentState>) async {
        for a in Activity<SwarmActivity>.activities where a.id == id { await a.update(content) }
    }

    private nonisolated static func end(_ ids: [String]) async {
        for a in Activity<SwarmActivity>.activities where ids.contains(a.id) { await a.end(nil, dismissalPolicy: .immediate) }
    }
}
