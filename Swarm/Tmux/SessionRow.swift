import SwiftUI

/// A session in the list: its name and tag, its state or age, a detail line only when something is new,
/// and its host and command. The age uses the last message or screen change, not tmux's activity.
/// Everything it shows comes in as values, not from the model, so it's Equatable and the list
/// skips the rows that didn't change.
struct SessionRow: View, Equatable {
    let session: TmuxSession
    var isUnread = false
    var isSelected = false
    var tag: SessionTag? = nil
    /// The SF Symbol chosen for the session, before its name.
    var icon: String? = nil
    /// The last message or screen change, for the age.
    var lastActive: Date
    var machineSymbol = "macmini"
    /// The ⌘-number that opens this row, shown over its age while ⌘ is held.
    var shortcut: Int? = nil
    /// Opens the Tag sheet, from the icon or dot.
    var editTag: (() -> Void)? = nil
    var headlineLines = 2

    /// Leaves out `editTag`: a closure can't be compared, and it only ever opens this session's sheet.
    nonisolated static func == (a: SessionRow, b: SessionRow) -> Bool {
        a.session == b.session && a.isUnread == b.isUnread && a.isSelected == b.isSelected
            && a.tag == b.tag && a.icon == b.icon && a.lastActive == b.lastActive && a.machineSymbol == b.machineSymbol
            && a.shortcut == b.shortcut && a.headlineLines == b.headlineLines
    }

    var body: some View {
        let state = session.state
        let fresh = isUnread || state == .needsYou || state == .working
        let detail = detailLine(state: state, fresh: fresh)

        HStack(alignment: .top, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xxs + 1) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    SessionName(session: session, isSelected: isSelected)
                        .layoutPriority(1)
                    if let icon {
                        Image(systemName: icon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(tag.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.secondary))
                            .accessibilityLabel(tag.map { "\($0.label) tag" } ?? "Tag")
                            .padding(Space.xs)
                            .contentShape(Rectangle())
                            .onTapGesture { editTag?() }
                            .padding(-Space.xs)
                            .accessibilityAddTraits(.isButton)
                            .transition(.scale.combined(with: .opacity))
                    } else if let tag {
                        NameDot(color: tag.color)
                            .padding(Space.xs)
                            .contentShape(Rectangle())
                            .onTapGesture { editTag?() }
                            .padding(-Space.xs)
                            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
                            .accessibilityLabel("\(tag.label) tag")
                            .accessibilityAddTraits(.isButton)
                            .transition(.scale.combined(with: .opacity))
                    }

                    Spacer(minLength: Space.s)
                    RowStateOrAge(state: state, lastActive: lastActive, shortcut: shortcut)
                }


                if let detail {
                    SidebarDetailLine(detail: detail, lineLimit: headlineLines)
                        .transition(.opacity)
                }

                HStack(spacing: Space.m) {
                    Label(session.hostLabel, systemImage: machineSymbol)
                    if let agent = session.agent {
                        Label { Text(agent.rowLabel) } icon: { agent.mark.view(size: 11) }
                    } else if !session.command.isEmpty {
                        Label(session.command, systemImage: "terminal")
                    }
                    if session.windows > 1 {
                        Label("\(session.windows)", systemImage: "square.on.square")
                    }
                }
                .metaLine()
            }
        }
        .sidebarRowPadding()
        .accessibilityElement(children: .combine)
    }

    /// What the detail line under a session's name shows.
    enum Detail: Equatable {
        case needsYou(String)
        case notice(String)
        case working(String)
        case unread(String)
    }

    /// The line under the name: the question when it needs you, a terminal warning when blocked,
    /// a terminal job's latest output while it works, or a clean preview when unread. Nil for a working agent.
    func detailLine(state: AgentState, fresh: Bool) -> Detail? {
        switch state {
        case .needsYou:
            return .needsYou(session.screen.prompt?.question ?? session.screen.signIn?.message ?? state.label)
        case .working:
            guard !session.isAgent, let headline = session.informativeHeadline else { return nil }
            return .working(headline)
        case .idle, .none:
            if let notice = session.screen.notice?.trimmingCharacters(in: .whitespacesAndNewlines), !notice.isEmpty {
                return .notice(notice)
            }
            guard isUnread, let news = session.news else { return nil }
            return .unread(news)
        }
    }

    static func age(_ date: Date, now: Date) -> String {
        let d = max(0, Int(now.timeIntervalSince(date)))
        if d < 60 { return "now" }
        if d < 3600 { return "\(d / 60)m" }
        if d < 86400 { return "\(d / 3600)h" }
        return "\(d / 86400)d"
    }
}

/// The row's state or age, with its ⌘-number over it while ⌘ is held. Its own view, so
/// holding ⌘ redraws these and not the list.
private struct RowStateOrAge: View {
    @Environment(AppModel.self) private var model
    @Environment(\.sidebarVisible) private var sidebarVisible
    let state: AgentState
    let lastActive: Date
    let shortcut: Int?

    var body: some View {
        let key = shortcut != nil && model.commandHeld ? shortcut : nil
        Group {
            if state == .working || state == .needsYou {
                StatusIndicator(state: state, running: sidebarVisible)
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
            } else {
                AgeText(date: lastActive)
                    .transition(.opacity)
            }
        }
        .animation(sidebarVisible ? Motion.quick : nil, value: state)
        .opacity(key == nil ? 1 : 0)
        .overlay(alignment: .trailing) {
            if let key {
                KeyHint(text: "⌘\(key)")
                    .transition(.opacity)
            }
        }
    }
}

/// Renders the row's status or preview line with smooth opacity crossfades when the sidebar is settled.
private struct SidebarDetailLine: View {
    @Environment(\.sidebarVisible) private var sidebarVisible
    let detail: SessionRow.Detail
    let lineLimit: Int

    var body: some View {
        Group {
            switch detail {
            case .working(let text):
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .animation(sidebarVisible ? Motion.quick : nil, value: text)
            case .needsYou(let text):
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(Theme.attention)
                    .lineLimit(lineLimit)
                    .contentTransition(.opacity)
                    .animation(sidebarVisible ? Motion.quick : nil, value: text)
            case .notice(let text):
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.attention)
                    Text(text)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(lineLimit)
                        .contentTransition(.opacity)
                }
                .animation(sidebarVisible ? Motion.quick : nil, value: text)
            case .unread(let text):
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(lineLimit)
                    .contentTransition(.opacity)
                    .animation(sidebarVisible ? Motion.quick : nil, value: text)
            }
        }
        .animation(sidebarVisible ? Motion.quick : nil, value: detail)
    }
}
