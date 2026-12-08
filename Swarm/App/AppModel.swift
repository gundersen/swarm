import SwiftUI
import Observation

@MainActor
@Observable
final class AppModel {
    private enum Timing {
        /// How long launch waits for the first scan before picking a session: 80 checks 250ms apart, 20s.
        static let firstScanChecks = 80
        static let firstScanCheckInterval: Duration = .milliseconds(250)
        /// How long tmux takes to list a new session.
        static let newSessionListDelay: Duration = .milliseconds(700)
    }

    let hosts = HostStore()
    let prefs = Preferences()
    let keys = KeyStore()
    let terminals = TerminalRegistry()
    let sessions: SessionStore
    let pins = PinStore()
    let access: DeviceAccess

    /// Hosts that refused this device's key on their last scan.
    var refusedHosts: [String] {
        hosts.hosts.map(\.name).filter { sessions.hostState[$0] == .failed(SwarmError.authFailed("").shortLabel) }
    }

    // MARK: - Windows

    /// The open windows showing sessions, each with its own selection.
    private(set) var windows: [WindowState] = []
    /// The window in front, which commands, notifications and other devices' opens act on.
    private(set) var keyWindow: WindowState?
    /// Opens a window for a session, or brings forward the window that shows it; set by the first window.
    @ObservationIgnored var openWindowAction: ((String) -> Void)?

    /// A selection made before any window opened, such as at launch, for the first window.
    @ObservationIgnored private var pendingSelection: String?

    func add(_ window: WindowState) {
        window.model = self
        if !windows.contains(where: { $0 === window }) { windows.append(window) }
        if keyWindow == nil { keyWindow = window }
        // A tapped notification beats the session the window had when the app last closed.
        if let pending = pendingSelection, !windows.contains(where: { $0 !== window && $0.selectedID == pending }) {
            pendingSelection = nil
            window.selectedID = pending
        }
    }

    func remove(_ window: WindowState) {
        windows.removeAll { $0 === window }
        if keyWindow === window { keyWindow = windows.last }
    }

    func becameKey(_ window: WindowState) {
        guard keyWindow !== window else { return }
        keyWindow = window
        #if os(iOS)
        reportFocus()
        #endif
    }

    /// A window's session changed: other devices follow it, and the phone pushes for the rest.
    func selectionChanged(in window: WindowState) {
        if let id = window.selectedID { opened(id) }
        #if os(iOS)
        if window === keyWindow { reportFocus() }
        #endif
    }

    /// Shows a session: in the window that already has it, else in the window in front, else in a new one.
    /// Shows the session: in the window that has it, else in the one in front. `message`, a
    /// transcript entry, opens its chat scrolled there, as a tapped notification does.
    func show(_ id: String, at message: String? = nil) {
        if let message, session(id: id)?.hasConversation ?? true {
            jumps[id] = message
            chosenModes[id] = .conversation
        }
        if windows.contains(where: { $0.selectedID == id }) {
            bringForward(id)
        } else if let keyWindow {
            keyWindow.selectedID = id
            keyWindow.isSessionDrawerOpen = false
        } else if let openWindowAction {
            openWindowAction(id)
        } else {
            // Before any window opened, such as a tap that launched the app: the first one takes it.
            pendingSelection = id
        }
    }

    /// The transcript entry each session's chat scrolls to when it next shows, by session.
    var jumps: [String: String] = [:]

    /// Brings forward the window showing `id`.
    func bringForward(_ id: String) {
        openWindowAction?(id)
    }

    /// Opens `id` in a window of its own. The window it showed in lets it go first, so the new
    /// window can take its terminal.
    func openInNewWindow(_ id: String) {
        for window in windows where window.selectedID == id { window.selectedID = nil }
        openWindowAction?(id)
    }

    /// The key window's session; a new session shares it once tmux lists it.
    var selectedID: String? {
        get { keyWindow?.selectedID ?? pendingSelection }
        set {
            if let keyWindow { keyWindow.selectedID = newValue } else { pendingSelection = newValue }
        }
    }

    /// The sessions on screen, in every window.
    var sessionsOnScreen: [String] { windows.compactMap(\.selectedID) }

    @ObservationIgnored private var restoredSelection = false

    /// When the app last came to the front, and whether a session opened elsewhere is being shown,
    /// for `followOpenSession`.
    @ObservationIgnored var activeSince = Date.distantPast
    @ObservationIgnored var followingOpen = false

    /// True until launch picks a session, so the detail stays blank instead of flashing "Pick a session".
    var isRestoringSelection = true

    /// Reopens the last session if it still runs, otherwise the most recently active one.
    /// Runs once at launch and never overrides a session already picked.
    func restoreSelection() async {
        guard !restoredSelection else { return }
        restoredSelection = true
        defer { isRestoringSelection = false }
        #if DEBUG
        if DebugFlag.open.isSet || DebugFlag.noRestore.isSet || DebugFlag.screen.isSet || DebugFlag.newSession.isSet { return }
        #endif
        let last = UserDefaults.standard.string(forKey: DefaultsKey.lastSession)
        if selectedID == nil, let last, sessions.sessions.contains(where: { $0.id == last }) {
            selectedID = last
            isSessionDrawerOpen = false
            return
        }
        for _ in 0..<Timing.firstScanChecks where !sessions.hasScanned { try? await Task.sleep(for: Timing.firstScanCheckInterval) }
        guard selectedID == nil, !sessions.sessions.isEmpty else { return }
        if let last, sessions.sessions.contains(where: { $0.id == last }) {
            selectedID = last
        } else {
            selectedID = sessions.sessions.max { $0.activity < $1.activity }?.id
        }
        isSessionDrawerOpen = false
    }
    /// The key window's session list is slid out over the session at phone width.
    var isSessionDrawerOpen: Bool {
        get { keyWindow?.isSessionDrawerOpen ?? false }
        set { keyWindow?.isSessionDrawerOpen = newValue }
    }
    let files = FilePanels()
    /// Agents' conversations, the recent ones kept so switching back is instant.
    private var conversations: [String: Conversation] = [:]
    /// Their ids, the most recently opened last.
    private var conversationOrder: [String] = []
    /// How many conversations stay in memory besides the ones a window shows. All of them were
    /// kept, each with its whole history, and the app slowed the longer it ran.
    private static let keptConversations = 4

    /// Creates a session's terminal and conversation before the view draws them, since
    /// creating observed objects during a SwiftUI update is a mutation mid-update.
    func prepareWorkspace(_ id: String) {
        _ = terminal(for: id)
        if let s = session(id: id), let host = hosts.host(named: s.host) { _ = conversation(for: s, host: host) }
    }

    /// The conversation `prepareWorkspace` made, if it's still the same tmux session and agent.
    func existingConversation(for session: TmuxSession) -> Conversation? {
        existingConversation(id: session.id, identity: SessionStore.Identity(session))
    }

    /// The same, by the session's identity alone, for views that shouldn't redraw on every scan.
    func existingConversation(id: String, identity: SessionStore.Identity?) -> Conversation? {
        guard let identity, let kept = conversations[id], kept.agent.kind == identity.agent,
              abs(kept.session.created.timeIntervalSince(identity.created)) < Self.sameSessionTolerance else { return nil }
        return kept
    }

    /// How far apart two creation times can be and still be the same tmux session.
    private static let sameSessionTolerance: TimeInterval = 2

    /// The session's agent conversation, kept only while it's the same tmux session by creation time.
    func conversation(for session: TmuxSession, host: Host) -> Conversation? {
        conversationOrder.removeAll { $0 == session.id }
        conversationOrder.append(session.id)
        if let kept = conversations[session.id], kept.agent.kind == session.agent?.kind,
           abs(kept.session.created.timeIntervalSince(session.created)) < Self.sameSessionTolerance { return kept }
        conversations[session.id]?.end()
        trimConversations()
        guard let made = Conversation(host: host, session: session) else { return nil }
        #if DEBUG
        if DemoMode.isOn { made.loadDemo(transcript: DemoMode.transcript(for: session), screen: DemoMode.screen(for: session)) }
        #endif
        conversations[session.id] = made
        return made
    }
    /// Lets go of conversations opened longest ago, keeping every one a window shows.
    private func trimConversations() {
        let shown = Set(windows.compactMap(\.selectedID))
        let old = conversationOrder.dropLast(Self.keptConversations).filter { !shown.contains($0) }
        for id in old {
            conversations[id]?.end()
            conversations[id] = nil
        }
        conversationOrder.removeAll { old.contains($0) }
    }

    enum WorkspaceMode { case conversation, terminal }
    /// Modes picked by hand; until then agent sessions show the conversation, the rest the terminal.
    var chosenModes: [String: WorkspaceMode] = [:]

    func mode(for id: String) -> WorkspaceMode {
        chosenModes[id] ?? (sessions.identity(of: id)?.hasConversation == true ? .conversation : .terminal)
    }

    /// Switches between the conversation and the terminal.
    func toggleMode(for id: String) {
        guard sessions.identity(of: id)?.hasConversation == true else { return }
        withAnimation(Motion.gentle) { chosenModes[id] = mode(for: id) == .conversation ? .terminal : .conversation }
    }

    // The key window's, for commands and windows of other kinds such as Pinned.
    var showNewSession: Bool {
        get { keyWindow?.showNewSession ?? false }
        set { keyWindow?.showNewSession = newValue }
    }
    var findInConversation: Int {
        get { keyWindow?.findInConversation ?? 0 }
        set { keyWindow?.findInConversation = newValue }
    }
    var newSessionPreset: NewSessionPreset? {
        get { keyWindow?.newSessionPreset }
        set { keyWindow?.newSessionPreset = newValue }
    }
    var showCommands: Bool {
        get { keyWindow?.showCommands ?? false }
        set { keyWindow?.showCommands = newValue }
    }
    var confirmEnd: TmuxSession? {
        get { keyWindow?.confirmEnd }
        set { keyWindow?.confirmEnd = newValue }
    }
    var showSettings = false
    var showPinned = false

    /// Simulator test launches skip the notification prompt, which would keep the app inactive so it never scans.
    init() {
        let prefs = self.prefs
        sessions = SessionStore(hosts: hosts, interval: { prefs.refreshInterval })
        access = DeviceAccess(hosts: hosts, keys: keys)
        let keys = self.keys
        Task { await ConnectionPool.shared.configure { await keys.credential() } }
        terminals.showKeyBar = prefs.showKeyBar
        let hosts = self.hosts
        files.restore { hosts.host(named: $0) }
        #if DEBUG && targetEnvironment(simulator)
        let testLaunch = DebugFlag.anySet
        if testLaunch { Alerts.shared.disabled = true } else { Alerts.shared.start() }
        #else
        Alerts.shared.start()
        #endif
        sessions.marks.openedElsewhere = { [weak self] in self?.followOpenSession() }
        sessions.onCommand = { [weak self] in self?.run($0) }
        sessions.onNewUnderOldName = { [weak self] id in
            self?.discardState(for: id)
            NotifySettings.shared.setRule(nil, for: id)
            UserDefaults.standard.removeObject(forKey: DefaultsKey.draft(sessionID: id))
            UserDefaults.standard.removeObject(forKey: DefaultsKey.sentDraft(sessionID: id))
        }
        #if os(iOS)
        sessions.onPublish = { [weak self] store in
            Alerts.shared.update(store.sessions)
            LiveStatus.shared.update(store.sessions, hidden: store.hidden,
                                     unread: Set(store.sessions.filter { store.isUnread($0) }.map(\.id)))
            // The selected session may come in with a later scan than the selection.
            self?.reportFocus()
        }
        #else
        sessions.onPublish = { store in Alerts.shared.update(store.sessions) }
        #endif
        Alerts.shared.visible = { [weak self] in self?.isActive == true ? Set(self?.sessionsOnScreen ?? []) : [] }
        Alerts.shared.open = { [weak self] id, message in self?.show(id, at: message) }
        CommandKeyHoldMonitor.shared.onChange = { [weak self] held in
            withAnimation(Motion.quick) { self?.commandHeld = held }
        }
        #if DEBUG
        if DemoMode.isOn { DemoMode.apply(to: self) }
        #endif
        #if DEBUG && targetEnvironment(simulator)
        DebugLaunch.apply(to: self)
        #endif
        #if DEBUG && os(macOS)
        DebugLaunch.apply(to: self)
        #endif
    }

    func session(id: String) -> TmuxSession? { sessions.session(id: id) }

    /// The live terminal for an id, opening one if needed.
    func terminal(for id: String) -> TerminalSession? {
        if let open = terminals.existing(id) { return open }
        guard let tmuxSession = session(id: id), let host = hosts.host(named: tmuxSession.host) else { return nil }
        return terminals.terminal(for: tmuxSession, host: host, fontSize: prefs.fontSize)
    }

    /// Starts or attaches a tmux session, running `agent` in it if given, and making the folder first with `createFolder`.
    /// `origin` is the session it was started from, whose group it joins.
    func startSession(name: String, directory: String?, agent: (any AgentPlugin)? = nil, createFolder: Bool = false,
                      from origin: String? = nil, host: Host) {
        startSession(name: name, directory: directory, run: agent?.command, createFolder: createFolder, from: origin, host: host)
    }

    /// Starts or attaches a tmux session, typing `run` into its shell when it's new.
    /// Without `sanitizing`, the name is used as given: a name tmux already took, such as one with a space.
    func startSession(name: String, directory: String?, run: String?, createFolder: Bool = false,
                      from origin: String? = nil, sanitizing: Bool = true, host: Host) {
        let clean = sanitizing ? SessionStore.sanitize(name) : name
        guard !clean.isEmpty else { return }
        let existing = sessions.sessions.contains { $0.host == host.name && $0.socket == nil && $0.name == clean }
        if !existing { discardState(for: TmuxSession.id(host: host.name, socket: nil, name: clean)) }
        let (_, id) = terminals.newSession(name: clean, directory: directory, run: run,
                                           createFolder: createFolder && !existing,
                                           host: host, fontSize: prefs.fontSize)
        if let origin, origin != id {
            let now = Date.now.timeIntervalSince1970
            sessions.startedFrom[id] = Stamped(origin, at: now)
            sessions.marks.shareStart(of: id, from: origin, at: now)
        }
        selectedID = id
        Task {
            try? await Task.sleep(for: Timing.newSessionListDelay)
            await sessions.refresh()
        }
    }

    /// Starts the session ended last again, in its folder, with its agent on the same conversation.
    func reopenClosedSession() {
        guard let closed = closedSessions.pop(), let host = hosts.host(named: closed.host) else { return }
        startSession(name: closed.name, directory: closed.path, run: closed.run, sanitizing: false, host: host)
    }

    /// Shells outside tmux, oldest first. Not saved: they end with the app.
    private(set) var shells: [AppShell] = []

    func shell(id: String) -> AppShell? { shells.first { $0.id == id } }

    /// Opens a login shell outside tmux and selects it.
    func startShell(name: String, directory: String?, createFolder: Bool = false, host: Host) {
        let folder = directory?.trimmingCharacters(in: .whitespaces) ?? ""
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let shell = AppShell(host: host.name, name: trimmed.isEmpty ? "shell" : trimmed, folder: folder)
        shells.append(shell)
        _ = terminals.newShell(shell, createFolder: createFolder, host: host, fontSize: prefs.fontSize)
        selectedID = shell.id
        isSessionDrawerOpen = false
    }

    /// Ends the shell: its terminal closes, and with it the SSH channel and the shell.
    /// Changes a shell's tag, icon or place.
    func updateShell(_ id: String, _ change: (inout AppShell) -> Void) {
        guard let i = shells.firstIndex(where: { $0.id == id }) else { return }
        change(&shells[i])
    }

    func closeShell(_ id: String) {
        terminals.close(id)
        discardState(for: id)
        shells.removeAll { $0.id == id }
        for window in windows where window.selectedID == id { window.selectedID = nil }
    }

    /// Sessions ended in this run of the app, for Reopen Closed Session.
    private(set) var closedSessions = ClosedSessions()

    func endSession(_ s: TmuxSession) {
        let closed = ClosedSession(s)
        terminals.close(s.id)
        discardState(for: s.id)
        for window in windows where window.selectedID == s.id { window.selectedID = nil }
        Task {
            // Reopenable only once the session is gone: before that, reopening attached to the old
            // session, which the kill then ended. After a kill that failed or timed out, only if the
            // refreshed list no longer shows it.
            do { try await sessions.kill(s) } catch { await sessions.refresh() }
            guard let closed, !sessions.sessions.contains(where: { $0.host == s.host && $0.name == s.name })
            else { return }
            closedSessions.push(closed)
        }
    }

    /// Drops everything kept for a session, so a new one by the same name starts clean.
    func discardState(for id: String) {
        conversations[id]?.end()
        conversations[id] = nil
        ComposerAttachmentStore.shared.discard(id)
        files.discardState(for: id)
        chosenModes[id] = nil
        screenInPanel[id] = nil
        pinsInPanel.remove(id)
    }

    func rename(_ s: TmuxSession, to name: String) {
        Task {
            try? await sessions.rename(s, to: name)
            let newID = TmuxSession.id(host: s.host, socket: s.socket, name: SessionStore.sanitize(name))
            let showing = windows.filter { $0.selectedID == s.id }
            if !showing.isEmpty, sessions.sessions.contains(where: { $0.id == newID }) {
                terminals.close(s.id)
                for window in showing { window.selectedID = newID }
            }
        }
    }

    var showHidden: Bool {
        get { sessions.showHidden }
        set { sessions.showHidden = newValue }
    }

    /// The sessions as the sidebar lists them, for shortcuts and swiping between sessions.
    var visibleSessions: [TmuxSession] {
        sessions.sidebar.order.compactMap { sessions.session(id: $0) }
    }

    /// ⌘ is held alone, so the list shows each row's shortcut.
    var commandHeld = false
    var showShortcuts: Bool {
        get { keyWindow?.showShortcuts ?? false }
        set { keyWindow?.showShortcuts = newValue }
    }
    var fullImage: RemoteDocument? {
        get { keyWindow?.fullImage }
        set { keyWindow?.fullImage = newValue }
    }
    /// The host whose screen is open full screen on iOS.
    var screenHost: Host?
    /// Sessions whose side panel shows their host's screen.
    var screenInPanel: [String: Host] = [:]

    /// Each session's toolbar state, by session.
    @ObservationIgnored private var chromes: [String: WorkspaceChrome] = [:]
    func chrome(_ id: String) -> WorkspaceChrome {
        if let c = chromes[id] { return c }
        let c = WorkspaceChrome()
        chromes[id] = c
        return c
    }

    /// Sessions whose side panel shows the pinned messages, over their files.
    var pinsInPanel: Set<String> = []

    /// The session when its side panel shows files, pins or a screen.
    func sessionWithPanel(_ id: String?) -> String? {
        id.flatMap { files.isOpen($0) || screenInPanel[$0] != nil || pinsInPanel.contains($0) ? $0 : nil }
    }

    let screens = ScreenRegistry()

    /// Selects the session `offset` rows away, wrapping around, skipping those other windows show.
    func selectSession(offset: Int) {
        let elsewhere = Set(sessionsOnScreen).subtracting([selectedID].compactMap { $0 })
        let list = visibleSessions.filter { !elsewhere.contains($0.id) }
        guard !list.isEmpty else { return }
        let current = selectedID.flatMap { id in list.firstIndex { $0.id == id } } ?? (offset > 0 ? -1 : 0)
        selectedID = list[(current + offset + list.count) % list.count].id
        isSessionDrawerOpen = false
    }

    func selectSession(at index: Int) {
        let list = visibleSessions
        guard list.indices.contains(index) else { return }
        selectedID = list[index].id
        isSessionDrawerOpen = false
    }

    @ObservationIgnored var isActive = true
    #if os(iOS)
    @ObservationIgnored var backgroundTime: UIBackgroundTaskIdentifier = .invalid
    #endif
}

/// A machine and folder to start a new session in.
struct NewSessionPreset: Equatable {
    let host: String
    let folder: String
}
