import SwiftUI

/// A row of the sidebar: a session, or the header of a group with its sessions under it.
enum SidebarItem: Identifiable, Equatable {
    case session(TmuxSession, group: String?)
    case group(String, members: [TmuxSession])

    var id: String {
        switch self {
        case .session(let s, _): s.id
        case .group(let name, _): "group:" + name
        }
    }

    var session: TmuxSession? { if case .session(let s, _) = self { s } else { nil } }
}

extension SessionStore {
    /// Moves a dragged row to `destination` in `items`: before the next session, and into the
    /// group at that position, or out of any group when the position is outside one.
    func drop(_ items: [SidebarItem], from source: Int, to destination: Int) {
        guard items.indices.contains(source) else { return }
        if case .group(let name, let members) = items[source] {
            dropGroup(name, members: members, items, to: destination)
            return
        }
        guard let moving = items[source].session else { return }
        let others = items.enumerated().filter { $0.offset != source }.map(\.element)
        let at = destination > source ? destination - 1 : destination
        let before = at > 0 ? others[at - 1] : nil
        var group: String?
        switch before {
        case .group(let name, _)? where !collapsedGroups.contains(name): group = name
        case .session(_, let g)?: group = g
        default: group = nil
        }
        var target: String?
        for item in others.dropFirst(at) {
            switch item {
            case .session(let s, _): target = s.id
            case .group(_, let members): target = members.first?.id
            }
            if target != nil { break }
        }
        move(moving.id, before: target)
        setGroup(group, for: moving.id)
    }

    /// A session dropped on a group's header: it joins the group as its last session, so the
    /// group stays where it is.
    func addToGroup(_ id: String, group: String) {
        guard sessions.contains(where: { $0.id == id }), groups[id] != group else { return }
        let members = sessions.filter { groups[$0.id] == group && $0.id != id }
        if let last = members.last, let at = sessions.firstIndex(where: { $0.id == last.id }) {
            let after = sessions[(at + 1)...].first { $0.id != id }
            move(id, before: after?.id)
        }
        setGroup(group, for: id)
    }

    /// A group's header dragged to `destination`: its sessions move there together, in their
    /// order, before the next session outside the group.
    private func dropGroup(_ name: String, members: [TmuxSession], _ items: [SidebarItem], to destination: Int) {
        let ids = Set(members.map(\.id))
        var target: String?
        for item in items.dropFirst(destination) {
            switch item {
            case .session(let s, _) where !ids.contains(s.id): target = s.id
            case .group(let other, let m) where other != name: target = m.first?.id
            default: break
            }
            if target != nil { break }
        }
        for m in members { move(m.id, before: target, share: false) }
        if !members.isEmpty { marks.shareOrder() }
    }
}
