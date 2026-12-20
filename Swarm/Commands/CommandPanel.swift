import SwiftUI

/// Command-K: every action and session behind one field; type to narrow, arrows to move, Return to run.
/// A card floating over the window on the Mac, which opens and runs at once; a sheet on iPhone and iPad.
/// The list is made once as it opens: rebuilt on every session update, it slowed typing, and rows
/// moved under the arrow keys as sessions' activity changed.
struct CommandPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #else
    @Environment(\.isRegularWidth) private var isRegularWidth
    #endif
    @AppStorage(Appearance.key) private var appearance: Appearance = .system
    @State private var query = ""
    @State private var highlighted = 0
    @State private var all: [Command] = []
    @State private var recent: [Command] = []
    @FocusState private var focused: Bool

    struct Command: Identifiable {
        let id: String
        let title: String
        var subtitle: String? = nil
        let symbol: String
        /// A session's tag color, for its icon; with `dot`, drawn as the tag's dot in place of the icon.
        var tint: Color? = nil
        var dot = false
        var shortcut: String? = nil
        var destructive = false
        /// Opens a sheet or a cover on iPhone and iPad, so it waits for the panel's sheet to go.
        var presents = false
        let run: () -> Void
    }

    var body: some View {
        let matches = matches
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search sessions and actions", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit { if matches.indices.contains(highlighted) { run(matches[highlighted]) } }
            }
            .padding(Space.l)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: Space.xxs) {
                        ForEach(Array(matches.enumerated()), id: \.element.id) { i, command in
                            Button { run(command) } label: { row(command, on: i == highlighted) }
                                .buttonStyle(.plain)
                                .id(command.id)
                        }
                    }
                    .padding(Space.s)
                }
                .scrollIndicators(.hidden)
                .onChange(of: highlighted) { _, i in
                    if matches.indices.contains(i) { proxy.scrollTo(matches[i].id) }
                }
            }
            .overlay {
                if matches.isEmpty, !all.isEmpty { Text("Nothing matches").foregroundStyle(.secondary) }
            }
        }
        #if os(macOS)
        .frame(width: 560, height: 420)
        #else
        .background(Theme.canvas)
        #endif
        .onAppear {
            all = commands
            recent = recentSessions.map(goTo)
            focused = true
        }
        .onChange(of: query) { _, _ in highlighted = 0 }
        .onKeyPress(.downArrow) { move(1, in: matches.count); return .handled }
        .onKeyPress(.upArrow) { move(-1, in: matches.count); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
    }

    private func row(_ c: Command, on: Bool) -> some View {
        HStack(spacing: Space.m) {
            Group {
                if c.dot, let tint = c.tint {
                    NameDot(color: tint)
                } else {
                    Image(systemName: c.symbol)
                        .foregroundStyle(c.destructive ? AnyShapeStyle(.red) : c.tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
                }
            }
            .frame(width: Size.rowIcon)
            VStack(alignment: .leading, spacing: 1) {
                Text(c.title).foregroundStyle(c.destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                if let s = c.subtitle { Text(s).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: Space.m)
            if let k = c.shortcut { Text(k).font(.callout).foregroundStyle(.tertiary) }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background(on ? Theme.fill : .clear, in: .rounded(Radius.s))
        .contentShape(Rectangle())
    }

    /// Titles that start with what's typed, then any title or subtitle that contains it. With nothing
    /// typed, the three sessions active most recently come first, then everything else as listed.
    private var matches: [Command] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else {
            let ids = Set(recent.map(\.id))
            return recent + all.filter { !ids.contains($0.id) }
        }
        let starts = all.filter { $0.title.lowercased().hasPrefix(q) }
        let rest = all.filter { c in
            !c.title.lowercased().hasPrefix(q)
                && (c.title.lowercased().contains(q) || (c.subtitle?.lowercased().contains(q) ?? false))
        }
        return starts + rest
    }

    /// The sessions other than this one with the latest activity, newest first.
    private var recentSessions: [TmuxSession] {
        Array(model.visibleSessions.filter { $0.id != window.selectedID }.sorted { $0.activity > $1.activity }.prefix(3))
    }

    /// Opens a session, shown with its tag as in the sidebar: its icon in the tag's color, or the tag's dot.
    private func goTo(_ s: TmuxSession) -> Command {
        let tag = model.sessions.tags[s.id], icon = model.sessions.icons[s.id]
        return Command(id: "go-\(s.id)", title: s.name, subtitle: [s.hostLabel, s.agent?.command].compactMap { $0 }.joined(separator: " · "),
                       symbol: icon ?? "rectangle.stack", tint: tag?.color, dot: icon == nil && tag != nil) { window.selectedID = s.id }
    }

    private var commands: [Command] {
        var list: [Command] = []
        if let id = window.selectedID, let session = model.session(id: id) {
            if session.hasConversation {
                let chat = model.mode(for: id) == .conversation
                list.append(Command(id: "mode", title: chat ? "Show Terminal" : "Show Chat", symbol: chat ? "apple.terminal" : "bubble.left",
                                    shortcut: "⌘T") { model.toggleMode(for: id) })
            }
            list.append(Command(id: "files", title: "Files", symbol: "folder", shortcut: "⌘O", presents: true) {
                model.files.browseFiles(for: id, from: session.path)
            })
            if let host = model.hosts.host(named: session.host) {
                list.append(Command(id: "screen", title: "Screen", subtitle: host.name, symbol: "display", shortcut: "⇧⌘S", presents: true) {
                    showScreen(host, for: id)
                })
            }
        }
        list.append(Command(id: "new", title: "New Session", symbol: "plus", shortcut: "⌘N", presents: true) { window.showNewSession = true })
        list.append(Command(id: "pinned", title: "Pinned", symbol: "pin", shortcut: "⇧⌘P", presents: true) { model.showPinned = true })
        for shell in model.shells where shell.id != window.selectedID {
            list.append(Command(id: "go-\(shell.id)", title: shell.name, subtitle: "\(shell.host) · no tmux",
                                symbol: "apple.terminal") { window.selectedID = shell.id })
        }
        for s in model.visibleSessions where s.id != window.selectedID {
            list.append(goTo(s))
        }
        for option in Appearance.allCases where option != appearance {
            let (title, symbol) = switch option {
            case .dark: ("Dark Mode", "moon")
            case .light: ("Light Mode", "sun.max")
            case .system: ("Match System", "circle.lefthalf.filled")
            }
            list.append(Command(id: "appearance-\(option.rawValue)", title: title, subtitle: "Appearance", symbol: symbol) {
                appearance = option
            })
        }
        if let id = window.selectedID,
           let name = model.session(id: id)?.name ?? model.shell(id: id)?.name {
            let current = model.prefs.terminalAppearanceOverride(for: id)
            for option in TerminalAppearance.allCases where option != current {
                let (title, symbol) = switch option {
                case .dark: ("Dark Terminal", "moon")
                case .light: ("Light Terminal", "sun.max")
                case .matchApp: ("Default Terminal", "circle.lefthalf.filled")
                }
                list.append(Command(id: "terminal-session-appearance-\(option.rawValue)", title: title, subtitle: name, symbol: symbol) {
                    model.prefs.setTerminalAppearance(option, for: id)
                })
            }
        }
        for option in TerminalAppearance.allCases where option != model.prefs.terminalAppearance {
            let (title, symbol) = switch option {
            case .dark: ("Dark Terminals", "moon")
            case .light: ("Light Terminals", "sun.max")
            case .matchApp: ("Match App", "circle.lefthalf.filled")
            }
            list.append(Command(id: "terminal-appearance-\(option.rawValue)", title: title, subtitle: "Terminal Appearance", symbol: symbol) {
                model.prefs.terminalAppearance = option
            })
        }
        list.append(Command(id: "settings", title: "Settings", symbol: "gearshape", shortcut: "⌘,", presents: true) { model.showSettings = true })
        list.append(Command(id: "shortcuts", title: "Keyboard Shortcuts", symbol: "keyboard", shortcut: "⌘/", presents: true) { window.showShortcuts = true })
        if let id = window.selectedID, let shell = model.shell(id: id) {
            list.append(Command(id: "close", title: "Close Shell", subtitle: shell.name, symbol: "xmark", destructive: true) {
                model.closeShell(id)
            })
        }
        if let id = window.selectedID, let session = model.session(id: id) {
            list.append(Command(id: "close", title: "Close", subtitle: session.name, symbol: "rectangle.portrait.and.arrow.right") {
                model.terminals.close(id)
                window.selectedID = nil
            })
            list.append(Command(id: "end", title: "End Session", subtitle: session.name, symbol: "xmark", destructive: true) {
                model.endSession(session)
            })
        }
        return list
    }

    private func showScreen(_ host: Host, for id: String) {
        #if os(macOS)
        openWindow(id: "screen", value: host.name)
        #else
        if isRegularWidth {
            withAnimation(Motion.gentle) { model.screenInPanel[id] = host }
        } else {
            model.screenHost = host
        }
        #endif
    }

    private func move(_ step: Int, in count: Int) {
        guard count > 0 else { return }
        highlighted = (highlighted + step + count) % count
    }

    private func close() { window.showCommands = false }

    /// Closes the panel and runs the command at once. On iPhone and iPad, a command that opens a
    /// sheet waits for the panel's own sheet to go, since only one shows at a time.
    private func run(_ c: Command) {
        close()
        #if os(iOS)
        if c.presents {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                c.run()
            }
            return
        }
        #endif
        c.run()
    }
}
