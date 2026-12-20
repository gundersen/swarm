import SwiftUI
import os
#if os(macOS)
import AppKit
#endif

/// The conversation's messages, scrolled and paged. It writes the scroll state it measures into
/// `scroll` and reads none of it but what lays the rows out, so scrolling doesn't redraw them.
/// A plain stack, not a lazy one: exact heights keep the view pinned to the end as messages arrive.
/// On Mac a gradient stands in for the scroll edge effect, which doesn't reach a split view's detail column.
struct ThreadList: View {
    @Environment(AppModel.self) private var model
    @AppStorage(DefaultsKey.scrollToLatest) private var scrollToLatest = false
    let conversation: Conversation
    @Bindable var scroll: ThreadScroll
    let find: ThreadFind
    let selection: ThreadSelection
    let media: ThreadMediaSource
    /// The room on each side of the reading column, observed only by wide tables.
    @State private var layout = ThreadLayout()
    /// Vertical bounds of shown rows for drag-to-select (plain reference box so frame writes never redraw).
    @State private var drag = SelectionDragTracker()
    @GestureState private var selectionDragActive = false

    private static let selectionSpace = "threadSelectionSpace"

    var body: some View {
        let blocks = conversation.blocks
        let sent = Self.sentImagePaths(in: conversation)
        let current = find.current
        let found = find.matchSet
        let unreadID = UnreadJumpOverlay.unread(in: conversation, model: model)?.id
        let pinned = model.pins.pinnedMessages
        let liveID = Self.state(of: conversation) == .working ? blocks.last?.id : nil
        ScrollView {
            VStack(alignment: .leading, spacing: ChatStyle.space(Space.xl)) {
                if scroll.hasEarlier(conversation) {
                    EarlierHint(conversation: conversation, scroll: scroll)
                } else if let title = conversation.title {
                    Text(title)
                        .font(ChatStyle.font(.footnote, weight: .medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, ChatStyle.space(Space.s))
                }
                let selecting = selection.isActive
                // A last row of only the running step or newest thought leaves no gap: the row of
                // what the agent does now shows those.
                let shown = Array(scroll.shown(blocks)).filter { block in
                    guard block.id == liveID, case .tools(let calls) = block.content else { return true }
                    return !StepsRow.settled(calls).isEmpty
                }
                VStack(alignment: .leading, spacing: ChatStyle.space(Space.xl)) {
                    ForEach(shown) { block in
                        if block.id == unreadID {
                            UnreadLine()
                                .onScrollVisibilityChange(threshold: 0.5) { visible in
                                    scroll.unreadVisible = visible
                                    if visible { scroll.unreadSeen = true }
                                }
                                .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY < 0 } action: { above in
                                    scroll.unreadAbove = above
                                }
                                .onDisappear { scroll.unreadAbove = true }
                        }
                        let isChosen = selecting && selection.selected.contains(block.id)
                        HStack(alignment: .top, spacing: Space.m) {
                            if selecting {
                                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(isChosen ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                                    .padding(.top, Space.xs)
                                    .transition(.opacity.combined(with: .scale(scale: 0.75)))
                            }
                            ThreadRow(block: block, conversation: conversation, sent: sent,
                                      isPinned: pinned.contains(block.id), isSelecting: selecting,
                                      live: block.id == liveID,
                                      onSelect: {
                                          Keyboard.dismiss()
                                          withAnimation(Motion.quick) { selection.begin(with: block.id) }
                                      },
                                      onSelectText: { text in
                                          #if os(iOS)
                                          Keyboard.dismiss()
                                          selection.textToSelect = SelectableMessageText(text: text)
                                          #endif
                                      })
                                .equatable()
                                .environment(\.threadMedia, media)
                                .environment(\.findWord, current == block.id ? find.word : nil)
                                .allowsHitTesting(!selecting)
                        }
                        .background {
                            if isChosen {
                                RoundedRectangle.rounded(Radius.m)
                                    .fill(Theme.accent.opacity(0.08))
                                    .padding(-Space.s)
                            } else {
                                FindHighlight(found: found.contains(block.id), current: current == block.id)
                            }
                        }
                        #if os(iOS)
                        .overlay {
                            if selecting {
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        withAnimation(Motion.quick) {
                                            selection.toggle(block.id, in: blocks, extendingRange: false)
                                        }
                                    }
                            }
                        }
                        #endif
                        .onGeometryChange(for: ClosedRange<CGFloat>.self) { proxy in
                            let r = proxy.frame(in: .named(Self.selectionSpace))
                            return r.minY...r.maxY
                        } action: { range in
                            drag.frames[block.id] = range
                        }
                        // A sent message arriving replaces its pending copy in the same spot: an
                        // entrance there drew both at once, and the thread jumped a message's height.
                        .transition(conversation.tookPendingPlace.contains(block.id) ? .identity : ConversationView.arrival)
                        .id(block.id)
                    }
                }
                .coordinateSpace(name: Self.selectionSpace)
                .overlay(alignment: .leading) {
                    if selecting {
                        #if os(macOS)
                        Color.clear
                            .padding(.horizontal, -ChatStyle.space(Space.gutter))
                            .contentShape(Rectangle())
                            .gesture(selectionDragGesture(blocks: blocks, shown: shown, minimumDistance: 0))
                        #else
                        // Swiping down the checkmark rail paints a range without blocking vertical scroll.
                        Color.clear
                            .frame(width: 44)
                            .contentShape(Rectangle())
                            .onTapGesture(coordinateSpace: .named(Self.selectionSpace)) { location in
                                guard let hit = drag.blockID(at: location.y, in: shown, clamped: false,
                                                             tolerance: ChatStyle.space(Space.xl) / 2) else { return }
                                withAnimation(Motion.quick) {
                                    selection.toggle(hit, in: blocks, extendingRange: false)
                                }
                            }
                            .gesture(selectionDragGesture(blocks: blocks, shown: shown, minimumDistance: 6))
                        #endif
                    }
                }
                .onChange(of: selecting) { _, active in
                    if !active { drag.reset() }
                }
                .onChange(of: selectionDragActive) { wasActive, active in
                    if wasActive && !active { drag.reset() }
                }
                ThreadFooter(conversation: conversation)
            }
            .frame(maxWidth: ChatStyle.space(Space.readable), alignment: .leading)
            .environment(layout)
            .padding(.horizontal, ChatStyle.space(Space.gutter))
            .padding(.top, ChatStyle.space(Space.l))
            .padding(.bottom, ChatStyle.space(Space.xl))
            .frame(maxWidth: .infinity)
        }
        #if os(macOS)
        // Right-clicking around the messages, above them too while they don't fill the view:
        // the session's own actions. A message's menu wins over it.
        .contentShape(Rectangle())
        .contextMenu { ThreadBackgroundMenu(id: conversation.session.id) }
        #endif
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            let room = max((width - ChatStyle.space(Space.gutter) * 2 - ChatStyle.space(Space.readable)) / 2, 0)
            if abs(room - layout.overhang) >= 1 { layout.overhang = room }
        }
        .scrollPosition($scroll.position)
        .defaultScrollAnchor(.bottom)
        .onScrollPhaseChange { old, phase in
            scroll.isInteracting = phase == .interacting || phase == .tracking
            if phase == .interacting || phase == .tracking || phase == .decelerating { scroll.scrolledByYou = true }
            // Wait until deceleration settles at the bottom before trimming earlier blocks, so
            // scrolling back to the end never hitches mid-gesture.
            if phase == .idle, scroll.atBottom, scroll.shownBlocks > ThreadScroll.blockPage, !scroll.prepending {
                var quiet = Transaction(); quiet.disablesAnimations = true
                withTransaction(quiet) { scroll.shownBlocks = ThreadScroll.blockPage }
            }
            #if os(iOS)
            // Let go past the pull distance: load what's above, as pull to refresh does, with
            // our own loader in place of the system's spinner.
            if old == .interacting, phase != .interacting, scroll.pulled >= ThreadScroll.pullDistance, scroll.hasEarlier(conversation) {
                Task { await scroll.loadEarlier(conversation) }
            }
            #endif
        }
        #if os(iOS)
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            max(-(geo.contentOffset.y + geo.contentInsets.top), 0)
        } action: { _, pull in
            scroll.pulled = pull
        }
        .simultaneousGesture(TapGesture().onEnded { Keyboard.dismissComposer() })
        #endif
        // Following the end only while you're at it: scrolled up, new messages grow the thread
        // below what you're reading instead of pushing it up.
        .defaultScrollAnchor(scroll.atBottom ? .bottom : .top, for: .sizeChanges)
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.visibleRect.maxY >= geo.contentSize.height - 80
        } action: { _, isAtBottom in
            if scroll.atBottom != isAtBottom { scroll.atBottom = isAtBottom }
            scroll.keepTop(isAtBottom ? nil : conversation.blocks)
        }
        .onChange(of: conversation.items.count) { old, _ in
            guard old == 0 else { return }
            scroll.position.scrollTo(edge: .bottom)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                scroll.animateArrivals = true
            }
        }
        .onChange(of: blocks.count) { old, new in
            // Scrolled up, the oldest shown message stays laid out as new ones come, so the
            // messages above you don't shift.
            if !scroll.atBottom, new > old, old > 0 { scroll.shownBlocks += new - old }
        }
        .onChange(of: blocks.last) { old, new in
            guard old != nil, new != nil else { return }
            if ThreadScroll.shouldScrollToLatest(enabled: scrollToLatest, atBottom: scroll.atBottom,
                                                 interacting: scroll.isInteracting,
                                                 loadingEarlier: scroll.loadingMore || scroll.prepending) {
                scroll.keepTop(nil)
                scroll.scrollToBottom()
            }
        }
        .onChange(of: conversation.prompt != nil) { _, hasPrompt in
            guard hasPrompt else { return }
            if ThreadScroll.shouldScrollToLatest(enabled: scrollToLatest, atBottom: scroll.atBottom,
                                                 interacting: scroll.isInteracting,
                                                 loadingEarlier: scroll.loadingMore || scroll.prepending) {
                scroll.keepTop(nil)
                scroll.scrollToBottom()
            }
        }
        .onChange(of: conversation.pending.count) { old, new in
            guard new > old else { return }
            // Again once the composer has shrunk back from the sent draft, which moves the bottom.
            Task { @MainActor in
                scroll.scrollToBottom()
                try? await Task.sleep(for: .milliseconds(350))
                scroll.scrollToBottom()
            }
        }
        .onChange(of: conversation.blocksVersion) { if find.shown { find.refresh(in: conversation.blocks) } }
        .task(id: model.jumps[conversation.session.id]) { await jumpToTapped() }
        #if DEBUG && targetEnvironment(simulator)
        .task { await debugScroll() }
        #endif
        .scrollDismissesKeyboard(.interactively)
        .floatingChrome()
        #if os(macOS)
        .scrollTopFade()
        #endif
        .canvasBackground()
    }

    /// Scrolls to the message a tapped notification is about, once it's read: the push can
    /// come before the transcript reaches the app. After the first load, which scrolls to the end.
    private func jumpToTapped() async {
        let id = conversation.session.id
        guard let entry = model.jumps[id] else { return }
        for _ in 0..<40 {
            if !conversation.items.isEmpty, let block = ChatBlocks.block(showing: entry, items: conversation.items, blocks: conversation.blocks) {
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                scroll.jump(to: block, in: conversation.blocks, anchor: .top)
                break
            }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
        }
        if model.jumps[id] == entry { model.jumps[id] = nil }
    }

    private func selectionDragGesture(blocks: [ChatBlock], shown: [ChatBlock], minimumDistance: CGFloat) -> some Gesture {
        let tolerance = ChatStyle.space(Space.xl) / 2
        return DragGesture(minimumDistance: minimumDistance, coordinateSpace: .named(Self.selectionSpace))
            .updating($selectionDragActive) { _, active, _ in active = true }
            .onChanged { value in
                if drag.startID == nil {
                    guard let hit = drag.blockID(at: value.startLocation.y, in: shown, clamped: false, tolerance: tolerance) else { return }
                    #if os(macOS)
                    let extend = NSEvent.modifierFlags.contains(.shift)
                    #else
                    let extend = false
                    #endif
                    drag.snapshot = selection.selected
                    if extend, let anchor = selection.anchorID {
                        drag.startID = anchor
                        drag.adding = true
                        drag.lastHoverID = hit
                        withAnimation(Motion.quick) {
                            selection.applyDrag(from: anchor, to: hit, in: blocks, base: drag.snapshot, adding: true)
                        }
                    } else {
                        drag.startID = hit
                        drag.adding = !selection.selected.contains(hit)
                        drag.lastHoverID = hit
                        withAnimation(Motion.quick) {
                            selection.applyDrag(from: hit, to: hit, in: blocks, base: drag.snapshot, adding: drag.adding)
                        }
                    }
                    // When dragging already moved past the start row on the first callback (iOS minimumDistance > 0),
                    // sweep straight through to the current location too.
                    if let current = drag.blockID(at: value.location.y, in: shown, clamped: true, tolerance: tolerance),
                       current != drag.lastHoverID, let start = drag.startID {
                        drag.lastHoverID = current
                        withAnimation(Motion.quick) {
                            selection.applyDrag(from: start, to: current, in: blocks, base: drag.snapshot, adding: drag.adding)
                        }
                    }
                    return
                }
                guard let start = drag.startID,
                      let hover = drag.blockID(at: value.location.y, in: shown, clamped: true, tolerance: tolerance),
                      hover != drag.lastHoverID else { return }
                drag.lastHoverID = hover
                withAnimation(Motion.quick) {
                    selection.applyDrag(from: start, to: hover, in: blocks, base: drag.snapshot, adding: drag.adding)
                }
            }
            .onEnded { _ in
                if let end = drag.lastHoverID ?? drag.startID {
                    selection.anchorID = end
                }
                drag.reset()
            }
    }

    #if DEBUG && targetEnvironment(simulator)
    private func debugScroll() async {
        if DebugFlag.scrollTop.isSet {
            try? await Task.sleep(for: .seconds(2))
            scroll.position.scrollTo(point: .zero)
        }
        if DebugFlag.loadEarlier.isSet {
            try? await Task.sleep(for: .seconds(2))
            let before = conversation.blocks.count
            await scroll.loadEarlier(conversation)
            Logger.conversation.notice("debug load earlier: blocks \(before) to \(conversation.blocks.count), shown \(scroll.shownBlocks), more \(conversation.hasEarlier)")
        }
    }
    #endif
}

/// A find match's ground behind its message, stronger on the current one.
private struct FindHighlight: View {
    let found: Bool
    let current: Bool

    var body: some View {
        if found {
            RoundedRectangle.rounded(Radius.s)
                .fill(Theme.attention.opacity(current ? 0.16 : 0.06))
                .padding(-Space.s)
        }
    }
}

extension ThreadList {
    /// The agent's state as the conversation shows it, from what it sees on the agent's screen.
    static func state(of conversation: Conversation) -> AgentState {
        conversation.agent.state(status: nil, screen: AgentScreen(working: conversation.working, prompt: conversation.prompt,
                                                                   waiting: conversation.waiting))
    }

    /// Images you sent, by path: an agent reading one doesn't show it a second time.
    static func sentImagePaths(in conversation: Conversation) -> Set<String> {
        let sent = conversation.sentImagePaths
        guard !conversation.pending.isEmpty else { return sent }
        return sent.union(conversation.pending.flatMap { MediaItem.paths(in: $0.text) })
    }
}
