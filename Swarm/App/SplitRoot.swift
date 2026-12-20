import SwiftUI

/// The regular-width layout: sessions and session in a split view, with files or the screen beside
/// them: in the inspector on the Mac, in a column of our own on iPhone and iPad.
/// On the Mac both columns use fixed min and ideal widths, never content sizes, which sent AppKit into a size-constraint loop that crashed the app.
struct SplitRoot<Session: View, Panel: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.isRegularWidth) private var isRegularWidth
    @ViewBuilder var session: () -> Session
    @ViewBuilder var panel: (String) -> Panel

    @State private var windowWidth: CGFloat = 0
    /// The panel just closed, still drawn while its column slides away. Dragged shut, the column
    /// otherwise lost its content mid-collapse and sometimes stopped there as an empty strip.
    /// Let go once the column is gone: a hidden panel kept its toolbar items in the window's toolbar,
    /// such as after switching from a session with files open to one without.
    @State private var closingPanel: String?
    /// The saved panel width, read only on open or session change so the column never chases its own size.
    @State private var panelOpenWidth: CGFloat = PanelWidth.saved(for: nil)
    /// The pins panel's width, its own: narrowing the pins leaves the files as wide as they were.
    @State private var pinsWidth: CGFloat = ColumnLayout.pinsIdealWidth
    /// Closes the panel briefly when switching sessions, since the column only takes its width as it opens.
    @State private var panelReopening = false
    /// The panel hid the sidebar to make room, so closing it brings it back.
    @State private var sidebarTuckedAway = false
    #if os(iOS)
    /// The sidebar's width while its edge is dragged, as dragged: the split view takes it on release.
    @State private var sidebarDragWidth: CGFloat?
    @AppStorage(DefaultsKey.sidebarWidth) private var sidebarWidth = Double(ColumnLayout.sidebarIdealWidth)
    /// Panel width aligned to the vertical crease when folded in book mode on a Duo.
    @State private var bookPanelWidth: CGFloat?
    #endif

    /// The selected session's id when its side panel has something to show.
    private var openFiles: String? { model.sessionWithPanel(window.selectedID) }

    var body: some View {
        @Bindable var window = window
        NavigationSplitView(columnVisibility: $window.columns) {
            sessionList
        } detail: {
            session()
                #if os(macOS)
                .frame(minWidth: ColumnLayout.detailMinWidth, idealWidth: ColumnLayout.detailIdealWidth, maxWidth: .infinity, maxHeight: .infinity)
                #else
                // Configure UISplitViewController from a single probe on the detail column so
                // native interactive leading-edge swipe and overlay behavior work right away.
                .sidebarWidth(min: ColumnLayout.sidebarMinWidth, ideal: CGFloat(sidebarWidth), max: ColumnLayout.sidebarMaxWidth, overlay: sidebarOverlays)
                .background {
                    Button("") {
                        Keyboard.dismiss()
                        withAnimation(Motion.gentle) {
                            window.columns = window.columns == .detailOnly ? .all : .detailOnly
                        }
                    }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                    .opacity(0)
                    .accessibilityHidden(true)
                }
                #endif
        }
        #if os(macOS)
        .navigationSplitViewStyle(.balanced)
        #else
        .navigationSplitViewStyle(.automatic)
        #endif
        #if os(iOS)
        .overlay(alignment: .leading) { SidebarDragGuide(width: sidebarDragWidth) }
        // Keep the panel column outside NavigationSplitView: wrapping detail's NavigationStack in
        // an HStack inside UISplitViewController triggered an infinite layout loop on Duo resize.
        .withPanelColumn(inspectorShown.wrappedValue && !panelStepsAside ? openFiles : nil, selection: window.selectedID) { id in
            if showsPins {
                ResizablePanel(width: $pinsWidth, limit: panelWidthLimit, minimum: ColumnLayout.pinsMinWidth,
                               fixedWidth: bookPanelWidth, onDoubleTap: snapPanelToCenter) { panel(id) }
            } else {
                ResizablePanel(width: $panelOpenWidth, limit: panelWidthLimit,
                               fixedWidth: bookPanelWidth, onDoubleTap: snapPanelToCenter,
                               onCommit: { PanelWidth.note(Int($0.rounded()), for: id) }) { panel(id) }
            }
        }
        #else
        .inspector(isPresented: inspectorShown) {
            if let id = openFiles ?? closingPanel {
                panel(id)
                    .frame(minWidth: panelMinWidth, idealWidth: ColumnLayout.panelIdealWidth, maxWidth: .infinity, maxHeight: .infinity)
                    .inspectorColumnWidth(min: panelMinWidth, ideal: panelOpenWidth, max: ColumnLayout.panelMaxWidth)
                    .environment(\.panelShowsClose, false)
            }
        }
        #endif
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(windowWidth - w) >= 1 { windowWidth = w }
        }
        #if os(iOS)
        .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.trailing - $0.safeAreaInsets.leading > 40 } action: { rail in
            if window.onRail != rail { window.onRail = rail }
        }
        .onGeometryChange(for: CGFloat?.self) { CreaseFit.bookPanelWidth($0) } action: { w in
            if bookPanelWidth != w { bookPanelWidth = w }
        }
        #endif
        // A session switch shows or hides the panel at once: sliding it shut on the way to a session
        // without files made switching feel slow. The panel's own button still slides it.
        .transaction(value: window.selectedID) { $0.animation = nil }
        .onChange(of: openFiles) { old, new in
            // Kept to slide away only when the panel itself closed, not when the session changed.
            closingPanel = new == nil && old == window.selectedID ? old : nil
            if new == nil, let old, closingPanel == old {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(500))
                    if closingPanel == old, openFiles == nil { closingPanel = nil }
                }
            }
            panelOpenWidth = PanelWidth.saved(for: new)
            #if os(macOS)
            guard old != nil, new != nil, old != new else { return }
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { panelReopening = true }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(30))
                withTransaction(quiet) { panelReopening = false }
            }
            #endif
        }
        #if os(iOS)
        .onChange(of: openFiles != nil && panelStepsAside, initial: true) { _, aside in window.panelAside = aside }
        #endif
        .onChange(of: panelContent) { old, new in
            // Pins or the screen opened over files: a tiled sidebar makes room as for a panel opening.
            guard isRegularWidth, old != nil, new != nil, old != new, window.columns != .detailOnly,
                  windowWidth < ColumnLayout.sidebarTuckBreakpoint else { return }
            #if os(iOS)
            if sidebarOverlays {
                withAnimation(Motion.gentle) { window.columns = .detailOnly }
                return
            }
            #endif
            sidebarTuckedAway = true
            withAnimation(Motion.gentle) { window.columns = .detailOnly }
        }
        .onChange(of: openFiles != nil) { _, open in
            guard isRegularWidth else { return }
            if open, window.columns != .detailOnly, windowWidth < ColumnLayout.sidebarTuckBreakpoint {
                #if os(iOS)
                if sidebarOverlays {
                    withAnimation(Motion.gentle) { window.columns = .detailOnly }
                    return
                }
                #endif
                sidebarTuckedAway = true
                withAnimation(Motion.gentle) { window.columns = .detailOnly }
            } else if !open, sidebarTuckedAway {
                sidebarTuckedAway = false
                withAnimation(Motion.gentle) { window.columns = .all }
            }
        }
        .onChange(of: window.columns) { _, columns in
            if columns != .detailOnly {
                sidebarTuckedAway = false
                #if os(iOS)
                Keyboard.dismiss()
                #endif
            }
        }
        .onChange(of: window.selectedID, initial: true) { old, id in
            if id == nil {
                withAnimation(Motion.gentle) { window.columns = .all }
                return
            }
            #if os(iOS)
            if old != id, sidebarOverlays, window.columns != .detailOnly {
                withAnimation(Motion.gentle) { window.columns = .detailOnly }
            }
            #endif
        }
    }

    /// The panel shows the pins, which go narrower than files.
    private var showsPins: Bool {
        (openFiles ?? closingPanel).map { model.pinsInPanel.contains($0) && model.screenInPanel[$0] == nil } ?? false
    }

    private var panelMinWidth: CGFloat { showsPins ? ColumnLayout.pinsMinWidth : ColumnLayout.panelMinWidth }

    /// A window too narrow for the sidebar, the session and the panel at once: while the sidebar
    /// shows, the panel steps aside so the split view owns the full width for the overlay or tile.
    private var panelStepsAside: Bool {
        #if os(iOS)
        window.columns != .detailOnly && windowWidth < ColumnLayout.sidebarTuckBreakpoint
        #else
        false
        #endif
    }

    /// What the open panel shows, so a change from files to pins or the screen can make room too.
    private var panelContent: String? {
        openFiles.map { id in
            model.screenInPanel[id] != nil ? "screen" : model.pinsInPanel.contains(id) ? "pins" : "files"
        }
    }

    /// Width available to the session + trailing panel pair (excluding a tiled sidebar).
    private var availableSplitWidth: CGFloat {
        #if os(iOS)
        let tiled = window.columns != .detailOnly && !sidebarOverlays
        return tiled ? max(windowWidth - CGFloat(sidebarWidth), 0) : windowWidth
        #else
        return windowWidth
        #endif
    }

    /// The widest the panel drags to: the session keeps its least width beside it, while always
    /// allowing an exact 50/50 split when the window fits both halves.
    private var panelWidthLimit: CGFloat {
        let maxForDetail = windowWidth - ColumnLayout.detailMinWidth
        let half = (availableSplitWidth / 2).rounded()
        return Swift.max(Swift.min(ColumnLayout.panelMaxWidth, Swift.max(maxForDetail, half)), ColumnLayout.panelMinWidth)
    }

    /// Half of the session + panel area, clamped to valid panel bounds for a double-tap equal split.
    static func equalSplitWidth(windowWidth: CGFloat, sidebarWidth: CGFloat, sidebarTiled: Bool,
                                minWidth: CGFloat, maxWidth: CGFloat) -> CGFloat {
        let available = sidebarTiled ? max(windowWidth - sidebarWidth, 0) : windowWidth
        let half = (available / 2).rounded()
        return min(max(half, minWidth), max(maxWidth, minWidth))
    }

    private var inspectorShown: Binding<Bool> {
        Binding(
            get: { isRegularWidth && openFiles != nil && !panelReopening },
            set: { if !$0, !panelReopening, RootView.stillRegular(true), let id = window.selectedID { RootView.closePanel(id, in: model) } })
    }

    private var sessionList: some View {
        SessionListView()
            .environment(\.sidebarVisible, window.columns != .detailOnly)
            .navigationSplitViewColumnWidth(min: ColumnLayout.sidebarMinWidth, ideal: ColumnLayout.sidebarIdealWidth, max: ColumnLayout.sidebarMaxWidth)
            #if os(iOS)
            .environment(\.dismissOverlaySidebar, sidebarOverlays ? {
                withAnimation(Motion.gentle) { window.columns = .detailOnly }
            } : nil)
            .overlay(alignment: .trailing) {
                if isRegularWidth && !sidebarOverlays {
                    ColumnResizeHandle(edge: .trailing, width: CGFloat(sidebarWidth),
                                       dragging: { sidebarDragWidth = $0 },
                                       ended: sidebarDragEnded,
                                       cancelled: { sidebarDragWidth = nil })
                }
            }
            #endif
    }

    #if os(iOS)
    /// Duo (any orientation) and narrower iPad windows (portrait, Split View) always float
    /// the sidebar as an overlay; wide iPad landscape uses `.automatic` (tiles on button tap
    /// and floats interactively on edge swipe).
    private var sidebarOverlays: Bool {
        Self.shouldOverlaySidebar(windowWidth: windowWidth, onRail: window.onRail)
    }

    static func shouldOverlaySidebar(windowWidth: CGFloat, onRail: Bool) -> Bool {
        if onRail { return true }
        return windowWidth > 0 && windowWidth < ColumnLayout.sidebarOverlayBreakpoint
    }

    private func sidebarDragEnded(_ w: CGFloat) {
        sidebarDragWidth = nil
        if let landing = SidebarResize.landing(w) {
            sidebarWidth = Double(landing)
        } else {
            withAnimation(Motion.gentle) { window.columns = .detailOnly }
        }
    }

    private func snapPanelToCenter() {
        guard windowWidth > 0 else { return }
        let centered = Self.equalSplitWidth(
            windowWidth: windowWidth,
            sidebarWidth: CGFloat(sidebarWidth),
            sidebarTiled: window.columns != .detailOnly && !sidebarOverlays,
            minWidth: panelMinWidth,
            maxWidth: panelWidthLimit
        )
        // Snap directly without animating layout width so the conversation never reflows every frame.
        if showsPins {
            pinsWidth = centered
        } else {
            panelOpenWidth = centered
            if let id = openFiles { PanelWidth.note(Int(centered.rounded()), for: id) }
        }
        Haptics.selection()
    }
    #endif
}
