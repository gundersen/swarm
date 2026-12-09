import SwiftUI
import os

/// An agent's session as a conversation: messages, replies, the steps between, and a reply field.
/// Holds only what its parts share; each part reads just its own slice of `scroll` and `find`,
/// so scrolling, pulling or typing in the find bar never redraws the messages.
struct ConversationView: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    let conversation: Conversation
    /// Where the composer goes on a folded Duo, so it never sits on the crease.
    @State private var area = CreaseFit.Area()
    @State private var scroll = ThreadScroll()
    @State private var find = ThreadFind()
    /// This view, to the conversation it follows.
    @State private var watcher = UUID()
    @State private var media: ThreadMediaSource
    @State private var composer: ComposerModel

    init(conversation: Conversation) {
        self.conversation = conversation
        _composer = State(initialValue: ComposerModel(conversation: conversation))
        _media = State(initialValue: ThreadMediaSource {
            ThreadMedia.items(in: conversation.blocks, sent: ThreadList.sentImagePaths(in: conversation))
        })
    }

    /// How a message or card comes in: a fade where it lands. The thread is pinned to its end, so
    /// what's above moves up at once; a row that also slid up moved a second way, and read as a jump.
    static let arrival: AnyTransition = .opacity

    #if os(iOS)
    private var crease: CreaseFit { CreaseFit(area) }
    /// The keyboard's safe area is well above the home indicator's.
    private var keyboardUp: Bool { area.safeBottom > ConversationComposerBar.windowHomeIndicator + Space.l }
    #else
    private var crease: CreaseFit { CreaseFit() }
    private var keyboardUp: Bool { false }
    #endif

    var body: some View {
        ThreadList(conversation: conversation, scroll: scroll, find: find, media: media)
            .overlay { ThreadLoading(conversation: conversation) }
            .overlay { ThreadEmptyState(conversation: conversation) }
            .overlay(alignment: .bottom) { ScrollToBottomButton(conversation: conversation, scroll: scroll) }
            .composerBar {
                ConversationComposerBar(conversation: conversation, composer: composer, crease: crease, keyboardUp: keyboardUp)
            }
            #if os(macOS)
            .modifier(ConversationImageDrop(model: composer))
            #endif
            .sensoryFeedback(.impact(weight: .light), trigger: conversation.prompt != nil)
            #if os(iOS)
            .onGeometryChange(for: CreaseFit.Area.self) { CreaseFit.area($0) } action: { new in withAnimation(Motion.gentle) { area = new } }
            #endif
            .onAppear {
                Logger.conversation.notice("view shown for \(conversation.session.id, privacy: .public), \(conversation.items.count) items")
                conversation.start(for: watcher)
                if !conversation.items.isEmpty { scroll.animateArrivalsSoon() }
            }
            .onDisappear { conversation.stop(for: watcher) }
            .overlay(alignment: .top) { UnreadJumpOverlay(conversation: conversation, scroll: scroll, find: find) }
            .overlay(alignment: .top) { ThreadFindOverlay(find: find, conversation: conversation, scroll: scroll) }
            #if os(iOS)
            .sheet(item: Bindable(conversation).sheet) { sheet in
                Group {
                    switch sheet {
                    case .settings: AgentSettingsSheet(conversation: conversation)
                    case .background: BackgroundTasksSheet(conversation: conversation)
                    }
                }
                .leadingSheet()
            }
            #endif
            .onChange(of: window.findInConversation) { withAnimation(Motion.quick) { find.shown = true } }
            // Paths in messages open in the session's file panel after the click, since resizing the window
            // mid-click loops AppKit layout and aborts; on Mac the link resigns focus first for the same reason.
            .environment(\.openURL, OpenURLAction { url in
                guard let path = FileLinks.path(of: url) else { return url.isSafeToOpenExternally ? .systemAction : .discarded }
                #if os(macOS)
                // A file:// link to something the file panel can't show, such as a movie or a Word
                // file, opens in its own app when the session runs on this Mac.
                if url.isFileURL, FileKind(name: path) == .binary, conversation.host.isThisMac {
                    NSWorkspace.shared.open(URL(fileURLWithPath: path))
                    return .handled
                }
                #endif
                let folders = [conversation.agentFolder, conversation.session.path].compactMap { $0 }
                Task { @MainActor in
                    #if os(macOS)
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    #endif
                    await model.files.openLink(path, from: folders, for: conversation.session, host: conversation.host)
                }
                return .handled
            })
    }
}
