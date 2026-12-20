import SwiftUI
import os
import PhotosUI

/// A session: the agent's conversation (when its plugin can follow it) or the terminal,
/// with its files beside it where there's room and in a sheet otherwise.
struct WorkspaceView: View {
    typealias Mode = AppModel.WorkspaceMode

    let id: String
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    #if os(iOS)
    /// The toolbar is the Duo's vertical rail, detected as a trailing inset much larger than the leading one.
    @State private var onRail = false
    /// Narrow column beside the sidebar, where Files and Screen fold into the ••• menu.
    @State private var isNarrow = false
    @AppStorage(DefaultsKey.swipeBetweenSessions) private var swipeBetweenSessions = false
    #endif
    @Environment(\.listFillsWindow) private var listFillsWindow
    @Environment(\.isRegularWidth) private var isRegularWidth
    private var chrome: WorkspaceChrome { model.chrome(id) }
    #if os(iOS)
    private var keyboardUp: Bool { chrome.keyboardUp }
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Which session the id is, not what it's doing: reading the session itself would redraw
    /// this on every scan that changes its screen.
    private var identity: SessionStore.Identity? { model.sessions.identity(of: id) }

    /// Too little room for every button (the Duo's rail with the keyboard up, or a narrow
    /// column beside the sidebar), so Files and Screen move into the ••• menu.
    private var isToolbarCrowded: Bool {
        #if os(iOS)
        onRail ? keyboardUp : (!listFillsWindow && isNarrow)
        #else
        false
        #endif
    }
    /// The Duo's rail with the keyboard up: room for one button, so everything goes in the ••• menu.
    private var isToolbarMinimal: Bool {
        #if os(iOS)
        onRail && keyboardUp
        #else
        false
        #endif
    }
    /// Read only; `prepareWorkspace` creates the conversation.
    private var conversation: Conversation? { model.existingConversation(id: id, identity: identity) }
    /// Identifies what the terminal and conversation were made for: the tmux session's
    /// creation time and agent, and whether its terminal is open, so any change rebuilds them.
    private var workspaceKey: String {
        "\(id)|\(identity?.created.timeIntervalSince1970 ?? 0)|\(identity?.agent.map { "\($0)" } ?? "")|\(model.terminals.existing(id) == nil)"
    }
    private var transcriptBlocked: Bool { conversation?.blocked == true }
    private var mode: Mode { model.mode(for: id) }
    private var terminalAppearance: TerminalAppearance { model.prefs.effectiveTerminalAppearance(for: id) }
    private var terminalBackground: Color {
        switch terminalAppearance {
        case .matchApp: Theme.terminal
        case .dark: Color(Theme.terminalDark.background)
        case .light: Color(Theme.terminalLight.background)
        }
    }
    private var background: Color { mode == .terminal ? terminalBackground : Theme.canvas }

    var body: some View {
        Group {
            if let terminal = model.terminals.existing(id) {
                content(terminal)
            } else if identity == nil {
                EmptyState("Session ended", symbol: "rectangle.dashed") {
                    EmptyStateButton(title: "New Session", symbol: "plus") { window.showNewSession = true }
                }
                .floatingChrome()
            } else {
                Color.clear
            }
        }
        .onChange(of: workspaceKey, initial: true) { old, new in
            if old != new { Logger.conversation.notice("workspace \(old, privacy: .public) became \(new, privacy: .public)") }
            model.prepareWorkspace(id)
        }
        .background(background.ignoresSafeArea())
        #if os(iOS)
        .containerBackground(background, for: .navigation)
        #endif
    }

    /// In terminal mode the bar takes the terminal's color, since with nothing scrolling under it the system backs it with white.
    @ViewBuilder private func content(_ terminal: TerminalSession) -> some View {
        Group {
            if mode == .conversation, let conversation {
                ConversationView(conversation: conversation)
                    .id(ObjectIdentifier(conversation))
                    .transition(.opacity)
            } else {
                terminalView(terminal)
                    .id(ObjectIdentifier(terminal))
                    .onAppear { terminal.start() }
                    .onDisappear { terminal.didLeaveScreen() }
            }
        }
        #if os(iOS)
        .gesture(SessionSwipe(direction: .left, isEnabled: swipeBetweenSessions) { step(terminal, 1) })
        .gesture(SessionSwipe(direction: .right, isEnabled: swipeBetweenSessions) { step(terminal, -1) })
        #endif
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
        #if os(iOS)
        // Not on the Duo's rail: styled there, the bar lost the sidebar button in terminal mode.
        .toolbarBackground(terminalBackground, for: .navigationBar)
        .toolbarBackgroundVisibility(mode == .terminal && !onRail ? .visible : .hidden, for: .navigationBar)
        .toolbarColorScheme(mode == .terminal && !onRail ? terminalAppearance.colorScheme : nil, for: .navigationBar)
        #endif
        .toolbar {
            // On the Duo with files or pins open, the panel stands at the rail and carries these.
            if !model.panelHasRail(id, in: window, regular: isRegularWidth) {
                WorkspaceToolbar(id: id, terminal: terminal, isToolbarCrowded: isToolbarCrowded, isMinimal: isToolbarMinimal, transcriptBlocked: transcriptBlocked,
                                 photos: Bindable(chrome).photos, uploading: Bindable(chrome).uploading,
                                 newTerminalName: Bindable(chrome).newTerminalName)
            }
        }
        .newTerminalAlert(name: Bindable(chrome).newTerminalName, id: id, terminal: terminal)
        .background { ScreenShortcut(id: id, host: terminal.host) }
        #if os(iOS)
        .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.trailing - $0.safeAreaInsets.leading > 40 } action: { onRail = $0 }
        .onGeometryChange(for: Bool.self) { $0.size.width < 520 } action: { isNarrow = $0 }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in chrome.keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in chrome.keyboardUp = false }
        #endif
        .onChange(of: model.files.topDocuments[id]?.id) { _, new in
            if new != nil { _ = terminal.view.resignFirstResponder() }
        }
    }

    private func terminalView(_ terminal: TerminalSession) -> some View {
        TerminalHostView(terminal: terminal, appearance: terminalAppearance)
            .scrollEdgeEffectHidden(true, for: .all)
            .ignoresSafeArea(.container, edges: .bottom)
            .overlay { statusOverlay(terminal) }
            .overlay(alignment: .top) {
                if terminal.justCopied {
                    CopiedBadge()
                        .padding(.top, Space.s)
                        .transition(.opacity)
                }
            }
            .animation(Motion.gentle, value: terminal.justCopied)
            .modifier(OptionalColorScheme(scheme: terminalAppearance.colorScheme))
    }

    @ViewBuilder private func statusOverlay(_ terminal: TerminalSession) -> some View {
        Group {
            switch terminal.state {
            case .connecting:
                Loading(size: .small)
                    .transition(.opacity)
            case .live:
                EmptyView()
            case .ended(let error):
                TerminalEndedCard(error: error, isShell: terminal.isShell, reconnect: { terminal.reconnect() })
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(Motion.gentle, value: terminal.state)
    }

    #if os(iOS)
    private func step(_ terminal: TerminalSession, _ offset: Int) {
        _ = terminal.view.resignFirstResponder()
        Haptics.selection()
        model.selectSession(offset: offset)
    }
    #endif
}
