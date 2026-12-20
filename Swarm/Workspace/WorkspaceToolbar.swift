import SwiftUI
import PhotosUI

/// A session's toolbar: the list toggle, the conversation or terminal switch, Files, Pinned and the ••• menu.
struct WorkspaceToolbar: ToolbarContent {
    typealias Mode = AppModel.WorkspaceMode

    let id: String
    let terminal: TerminalSession
    let isToolbarCrowded: Bool
    /// Only the ••• menu, which then holds the sessions and mode buttons too.
    var isMinimal = false
    /// Set false when the side panel already provides the rail's single `•••` menu.
    var includeMenu = true
    let transcriptBlocked: Bool
    @Binding var photos: [PhotosPickerItem]
    @Binding var uploading: Bool
    @Binding var newTerminalName: String?
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.canOpenMultipleWindows) private var supportsMultipleWindows
    @Environment(\.listFillsWindow) private var listFillsWindow
    @Environment(\.isRegularWidth) private var isRegularWidth
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    /// Stable session identity so the toolbar doesn't redraw on every host scan.
    private var identity: SessionStore.Identity? { model.sessions.identity(of: id) }
    private var hasConversation: Bool { identity?.hasConversation == true }
    private var agent: (any AgentPlugin)? { identity?.agent.flatMap(Agents.plugin) }
    private var mode: Mode { model.mode(for: id) }
    private var panelOpen: Bool {
        model.files.isOpen(id)
    }
    private var pinsOpen: Bool { model.pinsInPanel.contains(id) }
    /// The files show in the panel: open, and not under the pins or the screen.
    private var filesShown: Bool { panelOpen && !pinsOpen && model.screenInPanel[id] == nil }

    var body: some ToolbarContent {
        #if os(iOS)
        // Compact width uses CompactRoot's drawer button; regular width uses NavigationSplitView's
        // native sidebar toggle so UIKit's interactive edge swipe works natively.
        if listFillsWindow, !isMinimal {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    Keyboard.dismiss()
                    Haptics.tap()
                    toggleSessions()
                } label: {
                    Image(systemName: "sidebar.leading")
                }
                .accessibilityLabel(sessionsTitle)
                .keyboardShortcut("l", modifiers: [.command, .shift])
            }
        }
        #endif
        if !isMinimal, hasConversation, let agent {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Keyboard.dismiss()
                    Haptics.soft()
                    model.toggleMode(for: id)
                } label: {
                    Group {
                        if mode == .conversation {
                            Image(systemName: "apple.terminal")
                                .transition(.opacity)
                        } else {
                            agent.mark.image(size: 19)
                                .transition(.opacity)
                        }
                    }
                    .animation(Motion.quick, value: mode)
                    .contentShape(Rectangle())
                        .overlay(alignment: .topTrailing) {
                            if mode == .conversation, transcriptBlocked {
                                Circle().fill(Theme.attention)
                                    .frame(width: 7, height: 7)
                                    .offset(x: 3, y: -2)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                        .animation(Motion.quick, value: transcriptBlocked)
                }
                .accessibilityLabel(mode == .conversation ? "Show Terminal" : "Show Conversation")
            }
            .toolbarPriority(high: true)
        }

        if !isToolbarCrowded || filesShown {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Keyboard.dismiss()
                    Haptics.tap()
                    toggleFiles(terminal)
                } label: {
                    Image(systemName: filesShown ? "folder.fill" : "folder")
                        .contentTransition(.symbolEffect(.replace))
                }
                .keyboardShortcut("o", modifiers: .command)
                .accessibilityLabel(filesTitle)
            }
            .toolbarPriority(high: false)
        }

        if !isToolbarCrowded || pinsOpen {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Keyboard.dismiss()
                    Haptics.tap()
                    togglePins()
                } label: {
                    Image(systemName: pinsOpen ? "pin.fill" : "pin")
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(pinsOpen ? "Close Pinned" : "Pinned")
            }
            .toolbarPriority(high: false)
        }

        if includeMenu, !isMinimal {
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }

        if includeMenu {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    #if os(iOS)
                    if isMinimal {
                        if listFillsWindow {
                            Button(sessionsTitle, systemImage: "sidebar.leading") { Keyboard.dismiss(); toggleSessions() }
                        }
                        if hasConversation {
                            Button(mode == .conversation ? "Show Terminal" : "Show Conversation",
                                   systemImage: mode == .conversation ? "apple.terminal" : "bubble.left") { Keyboard.dismiss(); model.toggleMode(for: id) }
                        }
                        Divider()
                    }
                    #endif
                    if isToolbarCrowded {
                        if !filesShown {
                            Button(filesTitle, systemImage: "folder") { toggleFiles(terminal) }
                        }
                        if !pinsOpen {
                            Button("Pinned", systemImage: "pin") { togglePins() }
                        }
                    }
                    Button("Screen", systemImage: "display") { showScreen(terminal.host) }
                    Divider()
                    if mode == .terminal {
                        PhotosPicker(selection: $photos, maxSelectionCount: 10, selectionBehavior: .ordered, matching: .images) {
                            Label("Attach Images", systemImage: "photo.badge.plus")
                        }
                        Divider()
                    }
                    if hasConversation {
                        Button("Find", systemImage: "magnifyingglass") { window.findInConversation += 1 }
                        Button("Select Messages", systemImage: "checkmark.circle") { window.selectInConversation += 1 }
                    }
                    if identity != nil {
                        Button("Session Info…", systemImage: "info.circle") { window.sessionInfo = id }
                            .keyboardShortcut("i", modifiers: .command)
                    }
                    Button("New Terminal Here", systemImage: "apple.terminal") {
                        newTerminalName = Self.freeName("\(terminal.sessionName)-terminal", on: terminal.host, in: model)
                    }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    if supportsMultipleWindows {
                        Divider()
                        Button("Move to New Window", systemImage: "macwindow.badge.plus") { model.openInNewWindow(id) }
                    }
                    if terminal.isShell {
                        Divider()
                        Button("Close Shell", systemImage: "xmark") { model.closeShell(id) }
                    } else {
                        Button("Reconnect", systemImage: "arrow.clockwise") { terminal.reconnect() }
                        Divider()
                        Button("Close", systemImage: "rectangle.portrait.and.arrow.right") {
                            model.terminals.close(id)
                            window.selectedID = nil
                        }
                    }
                    if identity != nil {
                        Button("End Session", systemImage: "xmark", role: .destructive) {
                            if let session = model.session(id: id) { model.endSession(session) }
                        }
                        .tint(Theme.destructive)
                    }
                    #if os(iOS)
                    Divider()
                    Button("Settings", systemImage: "gearshape") { model.showSettings = true }
                        .keyboardShortcut(",", modifiers: .command)
                    #endif
                } label: {
                    Group {
                        if uploading {
                            Loading(size: .small)
                                .transition(.opacity)
                        } else {
                            Image(systemName: "ellipsis")
                                .transition(.opacity)
                        }
                    }
                    .animation(Motion.quick, value: uploading)
                }
                .accessibilityLabel("Session")
                .menuIndicator(.hidden)
                .simultaneousGesture(TapGesture().onEnded { if !isMinimal { Keyboard.dismiss() } })
                .onChange(of: photos) { _, items in
                    guard !items.isEmpty else { return }
                    photos = []
                    Task { for item in items { await attach(item, to: terminal) } }
                }
            }
            .toolbarPriority(high: true)
        }
    }

    #if os(iOS)
    private var sessionsTitle: String { listFillsWindow ? "Sessions" : "Toggle Sidebar" }

    private func toggleSessions() {
        withAnimation(Motion.gentle) {
            if listFillsWindow {
                window.isSessionDrawerOpen = true
            } else {
                window.columns = window.columns == .detailOnly ? .all : .detailOnly
            }
        }
    }
    #endif

    private var filesTitle: String {
        filesShown ? "Close Files" : "Open Files"
    }

    /// The panel is open but stepped aside for the sidebar: its button brings it back, hiding the sidebar.
    private func bringBackPanel() -> Bool {
        #if os(iOS)
        guard window.panelAside else { return false }
        withAnimation(Motion.gentle) { window.columns = .detailOnly }
        return true
        #else
        return false
        #endif
    }

    private func toggleFiles(_ terminal: TerminalSession) {
        if filesShown, bringBackPanel() { return }
        if model.screenInPanel[id] != nil || pinsOpen {
            withAnimation(Motion.gentle) {
                model.screenInPanel[id] = nil
                model.pinsInPanel.remove(id)
            }
            if !panelOpen { Task { await openFiles(terminal) } }
        } else if panelOpen {
            withAnimation(Motion.gentle) { model.files.closeFilesPanel(for: id) }
        } else {
            Task { await openFiles(terminal) }
        }
    }

    /// The pins beside the session, over its files; on a phone, in a sheet.
    private func togglePins() {
        if pinsOpen, bringBackPanel() { return }
        guard isRegularWidth else {
            model.showPinned = true
            return
        }
        withAnimation(Motion.gentle) {
            if pinsOpen {
                model.pinsInPanel.remove(id)
            } else {
                model.screenInPanel[id] = nil
                model.pinsInPanel.insert(id)
            }
        }
    }

    private func attach(_ item: PhotosPickerItem, to terminal: TerminalSession) async {
        uploading = true
        defer { uploading = false }
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
        if let path = try? await RemoteFiles.upload(data, ext: ext, on: terminal.host) {
            terminal.send(" " + path + " ")
            _ = terminal.view.becomeFirstResponder()
        }
    }

    private func showScreen(_ host: Host) {
        #if os(macOS)
        SessionScreen.show(host, for: id, model: model, regular: isRegularWidth, openWindow: openWindow)
        #else
        SessionScreen.show(host, for: id, model: model, regular: isRegularWidth)
        #endif
    }

    /// `base`, or base-2, base-3 and so on when a session on the host already has it.
    static func freeName(_ base: String, on host: Host, in model: AppModel) -> String {
        let clean = SessionStore.sanitize(base)
        let taken = Set(model.sessions.sessions.filter { $0.host == host.name && $0.socket == nil }.map(\.name))
        var name = clean
        var n = 2
        while taken.contains(name) { name = "\(clean)-\(n)"; n += 1 }
        return name
    }

    private func openFiles(_ terminal: TerminalSession) async {
        var start = "~"
        if let s = model.session(id: id) {
            start = await RemoteFiles.currentDirectory(of: s, on: terminal.host)
        } else if let shell = model.shell(id: id), !shell.folder.isEmpty {
            start = shell.folder
        }
        model.files.browseFiles(for: id, from: start)
    }
}

/// A session's host screen: a window of its own on the Mac; beside the session on a wide iPad or
/// iPhone, toggled; full screen on a phone.
@MainActor
enum SessionScreen {
    #if os(macOS)
    static func show(_ host: Host, for id: String, model: AppModel, regular: Bool, openWindow: OpenWindowAction) {
        openWindow(id: "screen", value: host.name)
    }
    #else
    static func show(_ host: Host, for id: String, model: AppModel, regular: Bool) {
        _ = model.terminals.existing(id)?.view.resignFirstResponder()
        if regular {
            withAnimation(Motion.gentle) {
                model.screenInPanel[id] = model.screenInPanel[id] == nil ? host : nil
            }
        } else {
            model.screenHost = host
        }
    }
    #endif
}

/// ⇧⌘S for the host's screen, now that Screen sits in the ••• menu, whose items take no keys
/// until it opens.
struct ScreenShortcut: View {
    let id: String
    let host: Host
    @Environment(AppModel.self) private var model
    @Environment(\.isRegularWidth) private var isRegularWidth
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        Button("Screen") {
            #if os(macOS)
            SessionScreen.show(host, for: id, model: model, regular: isRegularWidth, openWindow: openWindow)
            #else
            Keyboard.dismiss()
            SessionScreen.show(host, for: id, model: model, regular: isRegularWidth)
            #endif
        }
        .keyboardShortcut("s", modifiers: [.command, .shift])
        .opacity(0)
        .accessibilityHidden(true)
    }
}

private extension ToolbarContent {
    /// Which items stay on a short toolbar and which fold into its overflow first (iOS 27 and later).
    @ToolbarContentBuilder
    func toolbarPriority(high: Bool) -> some ToolbarContent {
        if #available(iOS 27, macOS 27, *) {
            visibilityPriority(high ? .high : .low)
        } else {
            self
        }
    }
}
