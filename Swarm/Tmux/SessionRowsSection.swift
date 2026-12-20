import SwiftUI

/// The session rows and group headers, in the user's order, draggable to reorder and regroup,
/// with this app's shells outside tmux placed among them, draggable the same way.
/// Where the app keeps the selection itself, rows can't be selected by the list, since a click
/// would paint the table's highlight behind the card with nothing to clear it.
struct SessionRowsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.defaultMinListRowHeight) private var minRowHeight
    /// The group whose header a dragged session is over.
    @State private var dropTarget: String?
    let sidebar: Sidebar
    let dialogs: SessionListDialogs
    /// Whether the list's own selection opens a session.
    let selects: Bool
    let compact: Bool

    var body: some View {
        Section {
            let items = sidebar.items
            let collapsed = model.sessions.collapsedGroups
            let list = SidebarEntries(items: items, shells: model.shells, collapsed: collapsed)
            ForEach(list.rows) { drawn in
                switch drawn.entry {
                case .shell(let shell):
                    shellRow(shell, card: drawn.card)
                case .item(.session(let s, _)):
                    if let row = sidebar.rows[s.id] {
                        sessionRow(row, card: drawn.card, shortcut: sidebar.shortcuts[s.id])
                    }
                case .item(.group(let name, let members)):
                    SessionGroupRow(name: name, members: members, collapsed: collapsed.contains(name), minHeight: minRowHeight,
                                    dropTarget: $dropTarget)
                        .selectionDisabled()
                        .listRowBackground(GroupHeaderCard(name: name, targeted: dropTarget == name))
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: Space.xs, bottom: 0, trailing: Space.xs))
                        .sidebarContextMenu(model: model, window: window) {
                            Button("Rename Group…", systemImage: "pencil") { dialogs.renameGroup(name) }
                            Button("Ungroup", systemImage: "folder.badge.minus") {
                                withAnimation(Motion.gentle) { model.sessions.ungroup(name) }
                            }
                        } preview: {
                            SessionGroupRow(name: name, members: members, collapsed: collapsed.contains(name),
                                            minHeight: minRowHeight, dropTarget: .constant(nil))
                                .frame(width: 280, alignment: .leading)
                                .background(Theme.sidebarGroup)
                        }
                }
            }
            .onMove { source, destination in
                guard let from = source.first else { return }
                withAnimation(Motion.gentle) { move(from: from, to: destination, in: list, items: items, collapsed: collapsed) }
            }
        }
    }

    /// A shell dropped takes its place under the row above it, in that row's group. A session
    /// or group moves in the store's order; a shell that sat under a moving session stays put,
    /// under the row that was above the session.
    private func move(from: Int, to destination: Int, in list: SidebarEntries, items: [SidebarItem], collapsed: Set<String>) {
        let entries = list.entries
        guard entries.indices.contains(from) else { return }
        let moving = entries[from]
        if case .shell(let shell) = moving {
            let others = entries.enumerated().filter { $0.offset != from }.map(\.element)
            let at = destination > from ? destination - 1 : destination
            let above = at > 0 ? others[at - 1] : nil
            let group: String? = switch above {
            case .item(.group(let name, _))? where !collapsed.contains(name): name
            case .item(.session(_, let g))?: g
            case .shell(let s)?: list.groups[s.id]
            default: nil
            }
            model.updateShell(shell.id) { $0.place = AppShell.Place(after: above?.id, group: group) }
            return
        }
        // Shells the row lands above move under it, or they'd stay above: a shell hangs under
        // the row above it, and one at the very top sits above every session.
        let landsAbove = list.shells(at: destination, movingFrom: from)
        if case .item(.session) = moving {
            let above = from > 0 ? entries[from - 1].id : nil
            for case .shell(let s) in entries where s.place?.after == moving.id {
                model.updateShell(s.id) { $0.place?.after = above }
            }
        }
        // Under a group, a shell goes below its last row, outside the group.
        var anchor = moving.id
        var underGroup = false
        if case .item(.group(let name, let members)) = moving {
            if !collapsed.contains(name), let last = members.last { anchor = last.id }
            underGroup = true
        }
        for s in landsAbove {
            model.updateShell(s.id) { $0.place = AppShell.Place(after: anchor, group: underGroup ? nil : $0.place?.group) }
        }
        let isItem: (SidebarEntry) -> Bool = { if case .item = $0 { true } else { false } }
        let itemFrom = entries[..<from].filter(isItem).count
        let itemTo = entries[..<min(destination, entries.count)].filter(isItem).count
        model.sessions.drop(items, from: itemFrom, to: itemTo)
    }

    private func shellRow(_ shell: AppShell, card: GroupCardSlice.Piece?) -> some View {
        let selected = window.selectedID == shell.id
        return ShellRow(shell: shell, editTag: { dialogs.choosingShellIcon = shell })
            .padding(.bottom, card == .bottom ? Space.xs : 0)
            .fixedInk(colorScheme)
            .sidebarRow(id: shell.id, selects: selects, compact: compact) {
                ZStack {
                    if let card { GroupCardSlice(piece: card) }
                    RowHighlight(selected: selected, flat: card != nil)
                        .padding(.horizontal, card == nil ? 0 : Space.s)
                        .padding(.bottom, card == .bottom ? Space.xs : 0)
                }
            }
            .itemProvider { SessionDrag.provider(shell.id) }
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) { model.closeShell(shell.id) } label: { Label("Close", systemImage: "xmark") }
                    .tint(Theme.destructive)
            }
            .sidebarContextMenu(model: model, window: window) {
                OpenInNewWindowButton(id: shell.id)
                Button("Tag…", systemImage: shell.icon ?? "tag") { dialogs.choosingShellIcon = shell }
                Divider()
                Button("Close Shell", systemImage: "xmark", role: .destructive) { model.closeShell(shell.id) }
                    .tint(Theme.destructive)
            } preview: {
                ShellRow(shell: shell)
                    .fixedInk(colorScheme)
                    .frame(width: 280, alignment: .leading)
                    .background(selected ? Theme.sidebarSelected : Theme.elevated)
            }
    }

    private func sessionRow(_ row: Sidebar.Row, card: GroupCardSlice.Piece?, shortcut: Int?) -> some View {
        let s = row.session
        let selected = window.selectedID == s.id
        return SessionRow(session: s,
                          isUnread: !selected && row.unread, isSelected: selected,
                          tag: row.tag, icon: row.icon, lastActive: row.lastActive, machineSymbol: row.machineSymbol,
                          shortcut: shortcut,
                          editTag: { dialogs.choosingIcon = s })
            .equatable()
            .padding(.bottom, card == .bottom ? Space.xs : 0)
            .fixedInk(colorScheme)
            .opacity(row.hidden ? 0.45 : row.stale ? 0.6 : 1)
            .animation(Motion.gentle, value: row.stale)
            .sidebarRow(id: s.id, selects: selects, compact: compact) {
                ZStack {
                    if let card { GroupCardSlice(piece: card) }
                    RowHighlight(selected: selected, flat: card != nil)
                        .padding(.horizontal, card == nil ? 0 : Space.s)
                        .padding(.bottom, card == .bottom ? Space.xs : 0)
                }
            }
            .itemProvider { SessionDrag.provider(s.id) }
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) { dialogs.end(s, in: model) } label: { Label("End", systemImage: "xmark") }
                    .tint(Theme.destructive)
                Button { dialogs.rename(s) } label: { Label("Rename", systemImage: "pencil") }
                    .tint(Theme.neutral)
            }
            .sidebarContextMenu(model: model, window: window) {
                SessionRowMenu(row: row, groupNames: sidebar.groupNames, dialogs: dialogs)
            } preview: {
                SessionRow(session: s,
                           isUnread: !selected && row.unread, isSelected: selected,
                           tag: row.tag, icon: row.icon, lastActive: row.lastActive, machineSymbol: row.machineSymbol,
                           shortcut: nil)
                    .fixedInk(colorScheme)
                    .frame(width: 280, alignment: .leading)
                    .background(selected ? Theme.sidebarSelected : Theme.elevated)
            }
    }
}

private extension View {
    /// Attaches a sidebar row's context menu, injecting `AppModel` and `WindowState` into both the
    /// menu and the iOS/iPadOS preview hosting controller (which does not always inherit Observable
    /// environment values from a `List` cell).
    @ViewBuilder
    func sidebarContextMenu<MenuContent: View, PreviewContent: View>(
        model: AppModel,
        window: WindowState,
        @ViewBuilder menuItems: () -> MenuContent,
        @ViewBuilder preview: () -> PreviewContent
    ) -> some View {
        #if os(iOS)
        contextMenu {
            menuItems()
                .environment(model)
                .environment(window)
        } preview: {
            preview()
                .environment(model)
                .environment(window)
        }
        #else
        contextMenu {
            menuItems()
                .environment(model)
                .environment(window)
        }
        #endif
    }
}
