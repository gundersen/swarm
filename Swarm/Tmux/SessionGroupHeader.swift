import SwiftUI

/// A group's header as a row of the list: the top of the group's card, and a target to drop a
/// session on to add it to the group.
struct SessionGroupRow: View {
    @Environment(AppModel.self) private var model
    let name: String
    let members: [TmuxSession]
    let collapsed: Bool
    /// The list's row height, so the card behind the header meets the next row.
    let minHeight: CGFloat
    /// The group whose header a dragged session is over, drawn by its card.
    @Binding var dropTarget: String?

    var body: some View {
        SessionGroupHeader(name: name, members: members, collapsed: collapsed) {
            withAnimation(Motion.gentle) { model.sessions.toggleGroup(name) }
        }
        .padding(.top, Space.xs)
        .padding(.bottom, collapsed ? Space.xs : 0)
        .frame(minHeight: minHeight)
        .onDrop(of: [SessionDrag.type], isTargeted: Binding(
            get: { dropTarget == name },
            set: { over in
                if over { dropTarget = name } else if dropTarget == name { dropTarget = nil }
            })) { providers in
            guard let provider = providers.first else { return false }
            SessionDrag.load(provider) { id in
                withAnimation(Motion.gentle) { model.sessions.addToGroup(id, group: name) }
            }
            return true
        }
    }
}

/// The header's card, as the row's background like its sessions' cards, so the two line up:
/// drawn behind the header's content instead, it sat inside the row's insets and came out
/// narrower than the cards below it on the Mac. It reads the fold itself, so the rounded
/// bottom follows a fold at once rather than when the list redraws its row backgrounds.
struct GroupHeaderCard: View {
    @Environment(AppModel.self) private var model
    let name: String
    let targeted: Bool

    var body: some View {
        GroupCardSlice(piece: model.sessions.collapsedGroups.contains(name) ? .whole : .top, highlighted: targeted)
    }
}

/// A group's header: folds its sessions away and back, with how many there are and,
/// while folded, the most pressing state among them.
struct SessionGroupHeader: View {
    @Environment(\.sidebarVisible) private var sidebarVisible
    let name: String
    let members: [TmuxSession]
    let collapsed: Bool
    var toggle: () -> Void

    var body: some View {
        HStack(spacing: Space.s) {
            Text(name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text("\(members.count)")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer(minLength: Space.s)
            if collapsed, let state = pressing {
                StatusIndicator(state: state, running: sidebarVisible)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(collapsed ? 0 : 90))
        }
        // The same top either way, so folding moves only the card's bottom: a padding that
        // changed at the top too moved the title and the card's top with every fold.
        .padding(.top, Space.m)
        .padding(.bottom, collapsed ? Space.m : Space.s)
        .padding(.horizontal, Space.l)
        .contentShape(Rectangle())
        // A tap, not a button, so the list can still drag the header by its title.
        .onTapGesture(perform: toggle)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: collapsed ? "Open" : "Fold", toggle)
        .accessibilityLabel("\(name), \(members.count) sessions, \(collapsed ? "folded" : "open")")
    }

    private var pressing: AgentState? {
        if members.contains(where: { $0.state == .needsYou }) { return .needsYou }
        if members.contains(where: { $0.state == .working }) { return .working }
        return nil
    }
}

/// A group's card, drawn a slice per row: the header takes the rounded top, its sessions the
/// sides, the last session the rounded bottom; folded, the header is the whole card. Each slice
/// is the full card's outline cut to its row, so the rows join into one card.
struct GroupCardSlice: View {
    enum Piece { case top, middle, bottom, whole }
    let piece: Piece
    /// A session dragged over the group's header: the edge takes the accent.
    var highlighted = false

    var body: some View {
        let r = Radius.m + 2
        let top = piece == .top || piece == .whole ? r : 0
        let bottom = piece == .bottom || piece == .whole ? r : 0
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: top, bottomLeadingRadius: bottom,
            bottomTrailingRadius: bottom, topTrailingRadius: top,
            style: .continuous)
        let bleed: CGFloat = 2
        ZStack {
            shape.fill(Theme.sidebarGroup)
            shape.strokeBorder(highlighted ? Theme.accent : Theme.sidebarGroupEdge, lineWidth: highlighted ? 2 : 0.75)
        }
        // Extend the side edges slightly under adjacent slices so horizontal seams disappear without GeometryReader.
        .padding(.top, piece == .middle || piece == .bottom ? -bleed : 0)
        .padding(.bottom, piece == .top || piece == .middle ? -bleed : 0)
        .clipped()
        .padding(.horizontal, Space.xs)
        .padding(.top, piece == .top || piece == .whole ? Space.xs : 0)
        .padding(.bottom, piece == .bottom || piece == .whole ? Space.xs : 0)
    }
}
