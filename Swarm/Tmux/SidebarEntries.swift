import Foundation

/// A row of the sidebar as drawn: one of the store's items, or a shell outside tmux.
enum SidebarEntry: Identifiable {
    case item(SidebarItem)
    case shell(AppShell)

    var id: String {
        switch self {
        case .item(let item): item.id
        case .shell(let shell): shell.id
        }
    }
}

/// The store's sidebar with this app's shells placed in it, each under the row it was dropped
/// below, and every grouped row's slice of its group's card. Shells live only in this app, so
/// they're placed here rather than in the order the store shares with other devices. A shell
/// whose row is gone goes to the top; one in a folded group is hidden with the group's sessions.
struct SidebarEntries {
    var entries: [SidebarEntry]
    /// The group of each grouped session and shell, by id.
    var groups: [String: String] = [:]
    var cards: [String: GroupCardSlice.Piece] = [:]

    init(items: [SidebarItem], shells: [AppShell], collapsed: Set<String>) {
        var list = items.map(SidebarEntry.item)
        var groups: [String: String] = [:]
        var headers: Set<String> = []
        for item in items {
            switch item {
            case .session(let s, let g?): groups[s.id] = g
            case .group(let name, _): headers.insert(name)
            default: break
            }
        }
        var unplaced = shells.filter { shell in
            guard let g = shell.place?.group else { return true }
            return !collapsed.contains(g)
        }
        // Placed one by one, so a shell can sit under another shell.
        while let i = unplaced.firstIndex(where: { shell in
            shell.place?.after.map { after in list.contains { $0.id == after } } ?? false
        }) {
            let shell = unplaced.remove(at: i)
            guard let after = shell.place?.after, let at = list.firstIndex(where: { $0.id == after }) else { continue }
            list.insert(.shell(shell), at: at + 1)
            if let g = shell.place?.group, headers.contains(g) { groups[shell.id] = g }
        }
        list.insert(contentsOf: unplaced.map(SidebarEntry.shell), at: 0)
        entries = list
        self.groups = groups
        // The last row of a group takes the card's rounded bottom.
        for (i, entry) in list.enumerated() {
            guard let g = groups[entry.id] else { continue }
            let next = i + 1 < list.count ? groups[list[i + 1].id] : nil
            cards[entry.id] = next == g ? .middle : .bottom
        }
    }
}

extension SidebarEntries {
    /// The shells a row dropped at `destination` lands above: the run of shells that starts
    /// there, the one at the top of the list included. Each hangs under the row above it, so
    /// unless it moves under the dropped row, it would stay above it.
    func shells(at destination: Int, movingFrom from: Int) -> [AppShell] {
        var out: [AppShell] = []
        var i = destination
        while entries.indices.contains(i), i != from, case .shell(let shell) = entries[i] {
            out.append(shell)
            i += 1
        }
        let run = Set(out.map(\.id))
        // A shell under another in the run moves with it.
        return out.filter { shell in !(shell.place?.after.map(run.contains) ?? false) }
    }
}

extension SidebarEntries {
    /// A row as the list draws it, keyed by the row and its slice of a group card.
    struct Drawn: Identifiable {
        let entry: SidebarEntry
        let card: GroupCardSlice.Piece?
        var id: String { "\(entry.id)#\(card.map { "\($0)" } ?? "")" }
    }

    /// The entries keyed by their card slice too, so a row whose slice changes gets a new cell:
    /// the list keeps a moved cell's background, so a row dragged into a group kept the
    /// background it had outside it.
    var rows: [Drawn] { entries.map { Drawn(entry: $0, card: cards[$0.id]) } }
}
