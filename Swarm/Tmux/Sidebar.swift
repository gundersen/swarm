import Foundation

/// The session list as the sidebar draws it. `SessionStore` works it out again whenever
/// something it shows changes, and stores it only when it differs, so a scan that changes
/// nothing on screen doesn't redraw the list.
struct Sidebar: Equatable {
    /// A session's row and the marks it shows.
    struct Row: Equatable {
        /// The session as `TmuxSession.listed` trims it.
        var session: TmuxSession
        var unread = false
        var stale = false
        var hidden = false
        var tag: SessionTag?
        var icon: String?
        var group: String?
        var lastActive: Date
        var machineSymbol: String
        /// Its slice of its group's card; nil outside a group.
        var card: GroupCardSlice.Piece?
    }

    var items: [SidebarItem] = []
    /// Every listed session's row, members of folded groups included.
    var rows: [String: Row] = [:]
    /// The listed sessions in sidebar order, members of folded groups included, for ⌘1-9 and stepping.
    var order: [String] = []
    /// The ⌘-number of each of the first nine.
    var shortcuts: [String: Int] = [:]
    var hiddenCount = 0
    /// Listed sessions that need you, in list order, for the attention pill.
    var waiting: [String] = []
    /// The groups in use, in list order, hidden sessions' included.
    var groupNames: [String] = []
    /// Changes when the list should animate: rows, state, unread, title.
    var animationKey: [String] = []

    /// Whether any session runs, listed or hidden.
    var hasSessions: Bool { !order.isEmpty || hiddenCount > 0 }
}

extension TmuxSession {
    /// The session without what the list never shows (the screen's lines and hash, tmux's
    /// activity time and the agent's status lines), so a row stays equal while only those change.
    /// The screen keeps what `state` and the headline read; the agent's last reply stays for the row.
    var listed: TmuxSession {
        var s = self
        s.tail = []
        s.screenDigest = nil
        s.activity = created
        s.screen = AgentScreen(working: screen.working, headline: screen.headline, prompt: screen.prompt, signIn: screen.signIn, notice: screen.notice)
        return s
    }
}

extension SessionStore {
    /// The sidebar for the current sessions and marks.
    func makeSidebar() -> Sidebar {
        let machines = machines
        return Sidebar(sessions, marks: marks.sessions, showHidden: showHidden, collapsed: collapsedGroups,
                       stale: isStale, machineSymbol: { machines[$0]?.symbol ?? "macmini" })
    }
}

extension Sidebar {
    /// The list for these sessions, in list order, and their marks. A pure function of what it
    /// is given, so it can be worked out and tested apart from the store.
    init(_ sessions: [TmuxSession], marks all: [String: Marks], showHidden: Bool, collapsed: Set<String>,
         stale isStale: (TmuxSession) -> Bool, machineSymbol: (String) -> String) {
        var out = Sidebar()
        func isHidden(_ id: String) -> Bool { all[id]?.hidden.value ?? false }
        func group(_ id: String) -> String? { all[id]?.group.value }
        out.hiddenCount = sessions.reduce(0) { $0 + (isHidden($1.id) ? 1 : 0) }
        let shown = showHidden || out.hiddenCount == 0 ? sessions : sessions.filter { !isHidden($0.id) }
        for s in sessions {
            if let g = group(s.id), !out.groupNames.contains(g) { out.groupNames.append(g) }
        }

        var members: [String: [TmuxSession]] = [:]
        for s in shown { if let g = group(s.id) { members[g, default: []].append(s) } }
        var placed: Set<String> = []
        for s in shown {
            let m = all[s.id] ?? Marks()
            out.rows[s.id] = Sidebar.Row(
                session: s.listed, unread: m.isUnread(s), stale: isStale(s), hidden: m.hidden.value,
                tag: m.tag.value, icon: m.icon.value, group: m.group.value, lastActive: m.lastActive(s),
                machineSymbol: machineSymbol(s.host))
            out.animationKey.append("\(s.id)|\(s.state.rawValue)|\(out.rows[s.id]?.unread == true)|\(s.screen.notice != nil)|\(s.title ?? "")")
            if s.state == .needsYou && !m.hidden.value { out.waiting.append(s.id) }
            // A group's header goes where its first session is, its sessions gathered under it.
            guard let g = m.group.value else {
                out.items.append(.session(s.listed, group: nil))
                out.order.append(s.id)
                continue
            }
            guard placed.insert(g).inserted else { continue }
            let inGroup = members[g] ?? []
            out.items.append(.group(g, members: inGroup.map(\.listed)))
            out.order += inGroup.map(\.id)
            if !collapsed.contains(g) {
                out.items += inGroup.map { .session($0.listed, group: g) }
            }
        }
        // Each grouped row's slice of the card: the last of its group takes the rounded bottom.
        for (i, item) in out.items.enumerated() {
            guard case .session(let s, let g?) = item else { continue }
            var last = true
            if i + 1 < out.items.count, case .session(_, let next) = out.items[i + 1], next == g { last = false }
            out.rows[s.id]?.card = last ? .bottom : .middle
        }
        out.shortcuts = Dictionary(out.order.prefix(9).enumerated().map { ($1, $0 + 1) }, uniquingKeysWith: { a, _ in a })
        self = out
    }
}
