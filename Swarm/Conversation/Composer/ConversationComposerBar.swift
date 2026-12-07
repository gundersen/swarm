import SwiftUI

/// Under the conversation: the agent's open plan, the composer and the usage line,
/// lifted clear of the Duo's crease and the keyboard.
struct ConversationComposerBar: View {
    let conversation: Conversation
    let composer: ComposerModel
    /// Where the composer goes on a folded Duo, so it never sits on the crease.
    let crease: CreaseFit
    /// While it's down, the usage line sits in the home indicator's band.
    var keyboardUp = false
    /// The band above the home indicator, read from the window whenever the bar's width changes
    /// (rotating or unfolding). Never from the bar's own safe area: the padding below moves the bar
    /// into that area, and measuring it there loops layout until the watchdog kills the app.
    @State private var homeIndicator: CGFloat = Self.windowHomeIndicator

    var body: some View {
        VStack(spacing: Space.sm) {
            if !conversation.todos.isEmpty, conversation.todos.contains(where: { $0.status != .completed }), !crease.compact {
                TodoStrip(todos: conversation.todos)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            Composer(model: composer)
                .environment(\.composerSingleRow, crease.compact)
            if !crease.compact, conversation.usage != nil || conversation.hasBackgroundWork || conversation.modelName != nil {
                HStack(alignment: .center, spacing: Space.s) {
                    if conversation.hasBackgroundWork {
                        BackgroundTasksButton(conversation: conversation)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .layoutPriority(1)
                            .transition(.opacity)
                    }
                    if !conversation.hasBackgroundWork { Spacer(minLength: 0) }
                    if conversation.modelName != nil {
                        AgentSettingsButton(conversation: conversation)
                            .fixedSize()
                    }
                    if let usage = conversation.usage {
                        UsageLine(usage: usage, account: conversation.account, apiKeyNote: conversation.apiKeyNote,
                                  onOpen: conversation.refreshUsage)
                            .fixedSize()
                    }
                }
                .padding(.top, -Space.s)
                .transition(.opacity)
            }
        }
        .frame(maxHeight: crease.maxHeight, alignment: .bottom)
        .padding(.bottom, crease.lift)
        .frame(maxWidth: ChatStyle.space(Space.readable) + Space.xl * 2)
        .padding(.horizontal, Space.m)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in
            homeIndicator = Self.windowHomeIndicator
        }
        .padding(.bottom, keyboardUp || conversation.usage == nil ? Space.s : -max(homeIndicator - Space.s, 0))
        .animation(Motion.gentle, value: conversation.prompt)
        #if os(macOS)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            LinearGradient(stops: [.init(color: Theme.canvas.opacity(0), location: 0),
                                   .init(color: Theme.canvas, location: 0.5),
                                   .init(color: Theme.canvas, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .padding(.top, -Space.xl)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
        #endif
    }
}

extension ConversationComposerBar {
    static var windowHomeIndicator: CGFloat {
        #if os(iOS)
        let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
        return windows.first?.safeAreaInsets.bottom ?? 0
        #else
        return 0
        #endif
    }
}

extension View {
    /// The composer's bar: a safe-area bar on iOS so the conversation softens under it,
    /// a plain inset with its own fade on the Mac, whose bar draws a hairline across the window.
    @ViewBuilder func composerBar(@ViewBuilder _ bar: () -> some View) -> some View {
        #if os(macOS)
        safeAreaInset(edge: .bottom, spacing: 0, content: bar)
        #else
        safeAreaBar(edge: .bottom, spacing: 0, content: bar)
        #endif
    }
}
