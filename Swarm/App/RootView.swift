import SwiftUI

/// The whole window on every platform: the session list, the session and its side panel.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    #endif
    @Environment(\.isRegularWidth) private var isRegularWidth

    var body: some View {
        Group {
            if !isRegularWidth {
                CompactRoot { sessionStack }
            } else {
                SplitRoot(session: { sessionStack }, panel: panel)
            }
        }
        .environment(\.listFillsWindow, !isRegularWidth)
        #if DEBUG
        .overlay {
            if DebugFlag.showLoader.isSet {
                Theme.canvas.ignoresSafeArea().overlay { Loading(size: .large) }
            }
        }
        #endif
        #if os(iOS)
        .ignoresSafeArea(.keyboard)
        #endif
        .canvasBackground()
        .sheet(isPresented: Bindable(window).showNewSession) { NewSessionView().leadingSheet() }
        .deviceRequests(model.access)
        .confirmationDialog(window.confirmEnd.map { "End \($0.name)?" } ?? "",
                            isPresented: Binding(presenting: Bindable(window).confirmEnd),
                            titleVisibility: .visible) {
            // Return cancels: with End Session as the default, Command-W then Return ended a session by accident.
            Button("Cancel", role: .cancel) { window.confirmEnd = nil }
                .keyboardShortcut(.defaultAction)
            Button("End Session", role: .destructive) {
                if let s = window.confirmEnd { model.endSession(s) }
                window.confirmEnd = nil
            }
        } message: {
            Text((window.confirmEnd.flatMap(ClosedSessions.running(in:)).map { "\($0) is running in it and stops. " } ?? "")
                 + "Shift-Command-T reopens the session.")
        }
        .sheet(isPresented: Bindable(window).showShortcuts) { ShortcutsView().leadingSheet() }
        #if os(macOS)
        .overlay(alignment: .top) { if window.showCommands { CommandOverlay() } }
        #else
        .sheet(isPresented: Bindable(window).showCommands) { CommandPanel().leadingSheet() }
        #endif
        .overlay {
            if let doc = window.fullImage {
                FullScreenImage(doc: doc) { withAnimation(Motion.gentle) { window.fullImage = nil } }
                    .transition(.opacity)
            }
        }
        #if os(iOS)
        .sheet(isPresented: Bindable(model).showSettings) { SettingsView().leadingSheet() }
        .sheet(isPresented: Bindable(model).showPinned) { PinnedView().leadingSheet() }
        #else
        .onChange(of: model.showSettings) { _, show in
            guard show else { return }
            openSettings()
            model.showSettings = false
        }
        .onChange(of: model.showPinned) { _, show in
            guard show else { return }
            openWindow(id: "pinned")
            model.showPinned = false
        }
        #endif
        #if os(macOS) && DEBUG
        .task {
            if let name = DebugFlag.screen.value {
                openWindow(id: "screen", value: name)
            }
            if DebugFlag.newSession.isSet {
                try? await Task.sleep(for: .seconds(1))
                window.showNewSession = true
            }
        }
        #endif
        #if os(iOS)
        .fullScreenCover(item: Bindable(model).screenHost) { host in
            ScreenView(host: host, presentation: .fullScreen, onClose: { model.screenHost = nil },
                       onResize: isRegularWidth ? { backToPanel(host) } : nil)
        }
        #endif
        .onChange(of: scenePhase, initial: true) { old, phase in
            if old == .active, phase != .active { window.leavingForeground() }
            switch phase {
            case .active:
                window.backInForeground()
                model.becameActive()
            case .background:
                #if os(iOS)
                // Resign composer focus before backgrounding so iPadOS with a hardware keyboard
                // doesn't restore a stale keyboard/shortcut-bar frame on foreground.
                Keyboard.dismissComposer()
                #endif
                model.resignedActive()
            default: break
            }
        }
        #if os(iOS)
        .onChange(of: window.selectedID) { old, new in
            if old != nil, old != new { Keyboard.dismissComposer() }
        }
        #endif
    }

    /// This window's session when its side panel has something to show.
    private var openFiles: String? { model.sessionWithPanel(window.selectedID) }

    @ViewBuilder private func panel(_ id: String) -> some View {
        if let host = model.screenInPanel[id] {
            ScreenView(host: host, presentation: .panel,
                       onClose: { withAnimation(Motion.gentle) { model.screenInPanel[id] = nil } },
                       onResize: {
                           model.screenHost = host
                           model.screenInPanel[id] = nil
                       })
        } else {
            Group {
                if model.pinsInPanel.contains(id) {
                    PinsPanel(id: id)
                } else {
                    FileInspector(id: id)
                }
            }
            .environment(\.railSession, model.panelHasRail(id, in: window, regular: isRegularWidth) ? id : nil)
        }
    }

    /// Moves the full-screen screen back into the selected session's side panel.
    private func backToPanel(_ host: Host) {
        if let id = window.selectedID { model.screenInPanel[id] = host }
        model.screenHost = nil
    }

    /// A fold or a resize swaps the files sheet for the side column (or back) and dismisses the old
    /// one; that dismissal moves the panel, so it only closes it when the width class hasn't changed.
    static func stillRegular(_ regular: Bool) -> Bool {
        #if os(iOS)
        LiveWidth.isRegular == regular
        #else
        true
        #endif
    }

    static func closePanel(_ id: String, in model: AppModel) {
        model.files.closeFilesPanel(for: id)
        model.screenInPanel[id] = nil
        model.pinsInPanel.remove(id)
    }

    private var sessionStack: some View {
        NavigationStack {
            Group {
                if let id = window.selectedID {
                    WorkspaceView(id: id).id(id)
                        .workspaceTitle(id)
                        .transition(.identity)
                } else {
                    Group {
                        if model.isRestoringSelection {
                            Theme.canvas.ignoresSafeArea()
                        } else {
                            emptyDetail
                        }
                    }
                    .transition(.opacity)
                }
            }
            // Fades only to and from no session: between sessions a crossfade drew two whole
            // conversations at once, and switching stuttered.
            .animation(Motion.quick, value: window.selectedID == nil)
        }
        .sheet(isPresented: Binding(
            get: { !isRegularWidth && openFiles != nil },
            set: { if !$0, Self.stillRegular(false), let id = window.selectedID { Self.closePanel(id, in: model) } })) {
            if let id = window.selectedID {
                panel(id)
                    .presentationDetents([.medium, .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    .presentationBackground(Theme.canvas)
            }
        }
    }

    /// Shown with no session picked, on the same canvas as the list beside it.
    private var emptyDetail: some View {
        EmptyState(title: "Pick a session", icon: { MarkTile() }) {
            EmptyStateButton(title: "New Session", symbol: "plus") { window.showNewSession = true }
        }
        .canvasBackground()
        #if os(iOS)
        .containerBackground(Theme.canvas, for: .navigation)
        #endif
        .floatingChrome()
    }
}
