import SwiftUI
import DesertAntUI

/// Every session on every host, in the user's order, with what each is doing.
/// Focus effects are off because iPadOS with a keyboard paints a ring and white text over the row's card.
struct SessionListView: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.isRegularWidth) private var isRegularWidth
    @Environment(\.listFillsWindow) private var compact
    @Environment(\.sidebarVisible) private var sidebarVisible
    @State private var dialogs = SessionListDialogs()
    @State private var retainingClock = false
    /// Row animations settle after the sidebar slide finishes so opening or closing doesn't
    /// re-evaluate every row mid-animation.
    @State private var animateRows = false

    var body: some View {
        // The store's snapshot, not its sessions: it changes only when a row would look
        // different, while the sessions change on most scans.
        let sidebar = model.sessions.sidebar
        let waiting = sidebar.waiting
        ScrollViewReader { proxy in
            List(selection: listSelection) {
                keyPrompt(sidebar)
                SessionRowsSection(sidebar: sidebar, dialogs: dialogs, selects: listSelects, compact: compact)
                    .environment(\.sidebarVisible, animateRows)
                hiddenToggle(sidebar.hiddenCount)
            }
            .overlay(alignment: .bottom) {
                bottomOverlay(waiting: waiting, showsNewSession: !sidebar.order.isEmpty || !model.shells.isEmpty, proxy: proxy)
            }
            .animation(animateRows ? .smooth(duration: 0.28) : nil, value: sidebar.animationKey)
            .animation(Motion.quick, value: waiting.isEmpty)
        #if DEBUG && targetEnvironment(simulator)
            .task {
                guard let id = DebugFlag.listScroll.value else { return }
                for _ in 0..<40 where model.session(id: id) == nil { try? await Task.sleep(for: .milliseconds(250)) }
                proxy.scrollTo(id, anchor: .center)
            }
        #endif
        }
        .modifier(ListStyleForWidth(compact: compact))
        .contentMargins(.horizontal, 0, for: .scrollContent)
        #if os(iOS)
        .contentMargins(.bottom, 80, for: .scrollContent)
        #endif
        .focusable(false)
        .focusEffectDisabled()
        .scrollContentBackground(.hidden)
        .background(Theme.sidebar.ignoresSafeArea())
            #if os(iOS)
            .containerBackground(Theme.sidebar, for: .navigation)
            #endif
        .task(id: sidebarVisible) {
            if !sidebarVisible, retainingClock {
                retainingClock = false
                SidebarClock.shared.release()
            }
            if animateRows != sidebarVisible {
                try? await Task.sleep(for: .milliseconds(360))
                guard !Task.isCancelled else { return }
                animateRows = sidebarVisible
            }
            if sidebarVisible, !retainingClock {
                retainingClock = true
                SidebarClock.shared.retain()
            }
        }
        .onDisappear {
            animateRows = false
            if retainingClock {
                retainingClock = false
                SidebarClock.shared.release()
            }
        }
        .onChange(of: Set(waiting)) { old, new in
            if !new.subtracting(old).isEmpty && model.isActive {
                Haptics.attention()
            }
        }
        .marksSessionsRead()
        .floatingChrome()
        .overlay {
            if sidebar.order.isEmpty && !model.refusedHosts.isEmpty {
                AccessOnboarding()
            } else if sidebar.order.isEmpty && model.shells.isEmpty {
                if !model.sessions.hasScanned {
                    EmptyState(title: "Looking for sessions", icon: { Loading(size: .large) }, actions: { EmptyView() })
                } else {
                    EmptyState("No sessions", symbol: "terminal") {
                        EmptyStateButton(title: "New Session", symbol: "plus") { window.showNewSession = true }
                            #if os(iOS)
                            .keyboardShortcut("n", modifiers: .command)
                            #endif
                    }
                }
            }
        }
        .refreshable { await model.sessions.refresh() }
        .navigationTitle("Sessions")
        .toolbar(removing: .title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .sessionListDialogs(dialogs)
    }

    // MARK: - Parts

    /// One line while some hosts refuse this device's key; with no sessions at all, the onboarding fills the list instead.
    @ViewBuilder private func keyPrompt(_ sidebar: Sidebar) -> some View {
        let refused = model.refusedHosts
        if !refused.isEmpty, sidebar.hasSessions {
            AccessNotice(hosts: refused)
                .plainListRow()
                .selectionDisabled()
        }
    }

    @ViewBuilder private func bottomOverlay(waiting: [String], showsNewSession: Bool, proxy: ScrollViewProxy) -> some View {
        #if os(iOS)
        HStack(alignment: .center, spacing: Space.m) {
            if let first = waiting.first {
                AttentionPill(count: waiting.count) {
                    Haptics.tap()
                    withAnimation(Motion.gentle) { proxy.scrollTo(first, anchor: .top) }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Spacer(minLength: 0)
            if showsNewSession {
                newSessionButton
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.bottom, Space.l)
        #else
        if let first = waiting.first {
            AttentionPill(count: waiting.count) {
                Haptics.tap()
                withAnimation(Motion.gentle) { proxy.scrollTo(first, anchor: .top) }
            }
            .padding(.bottom, Space.m)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
        #endif
    }

    #if os(iOS)
    @ViewBuilder private var newSessionButton: some View {
        let glass = Glass.clear.tint(Theme.accent.opacity(0.72))
        let button = Button {
            Haptics.tap()
            window.showNewSession = true
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 44, height: 44)
        }
        .buttonBorderShape(.circle)
        .keyboardShortcut("n", modifiers: .command)
        .accessibilityLabel("New Session")

        if #available(iOS 26.1, *) {
            button.buttonStyle(.glass(glass))
        } else {
            button
                .buttonStyle(.plain)
                .glassEffect(glass.interactive(), in: .circle)
        }
    }
    #endif

    @ViewBuilder private func hiddenToggle(_ hiddenCount: Int) -> some View {
        if hiddenCount > 0 {
            Button(model.showHidden ? "Hide Hidden Sessions" : "Show \(hiddenCount) Hidden") {
                Haptics.tap()
                withAnimation(Motion.gentle) { model.showHidden.toggle() }
            }
            .buttonStyle(.plain)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .plainListRow()
            .selectionDisabled()
            .padding(.vertical, Space.s)
        }
    }

    /// The mark and name as a plain label on iOS (on the Mac, the top of the sidebar holds the window controls), then the actions.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .topBarLeading) {
            HStack(spacing: Space.s) {
                DA.Mark(.inverted)
                    .frame(width: 24)
                Text("Swarm")
                    .font(.headline)
                    .fixedSize()
            }
            .foregroundStyle(.primary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Swarm")
        }
        .sharedBackgroundVisibility(.hidden)
        #endif
        SessionActions()
    }
}

/// Plain on a phone-width screen, the sidebar style where the list is a column.
private struct ListStyleForWidth: ViewModifier {
    var compact: Bool
    func body(content: Content) -> some View {
        if compact { content.listStyle(.plain) } else { content.listStyle(.sidebar) }
    }
}

extension SessionListView {
    /// Whether the list's own selection opens a session, as on a stacked iPhone layout.
    var listSelects: Bool {
        #if os(macOS)
        false
        #else
        !isRegularWidth
        #endif
    }

    /// The list's selection, constant nil where the row's card shows it, since the
    /// system's selection would paint white text and a focus ring over the card.
    var listSelection: Binding<String?> {
        #if os(macOS)
        .constant(nil)
        #else
        isRegularWidth ? .constant(nil) : Binding(get: { window.selectedID }, set: { window.selectedID = $0 })
        #endif
    }
}
