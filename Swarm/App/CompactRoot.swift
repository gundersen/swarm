import SwiftUI

/// The phone-width layout: the session on top of the list, which a button or a leading-edge swipe slides out.
/// The shadow sits on a plain shape behind the session, since shadowing the live view redraws it every frame.
struct CompactRoot<Session: View>: View {
    @ViewBuilder var session: () -> Session
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Live horizontal offset while swiping the open drawer closed; stored as @State (not @GestureState)
    /// so lifting the finger animates smoothly from the dragged offset, paired with `closingDragActive`
    /// so interrupted drags always reset cleanly.
    @State private var drag: CGFloat = 0
    @State private var dragHorizontal: Bool?
    @GestureState private var closingDragActive = false
    /// How far the edge swipe has pulled the session aside.
    @State private var edgeDrag: CGFloat = 0

    private var drawerMotion: Animation {
        reduceMotion ? .easeInOut(duration: 0.18) : Motion.gentle
    }

    var body: some View {
        GeometryReader { geo in
            let full = geo.size.width
            let nothingOpen = window.selectedID == nil
            let width = nothingOpen ? full : min(full - ColumnLayout.drawerSessionPeek, ColumnLayout.drawerMaxWidth)
            let open = window.isSessionDrawerOpen || nothingOpen
            let x = min(max((open ? width : 0) + drag + edgeDrag, 0), width)
            let progress = width > 0 ? x / width : 0

            ZStack(alignment: .topLeading) {
                NavigationStack { SessionListView() }
                    .environment(\.sidebarVisible, open)
                    .frame(width: width)
                    // Snap sidebar width when switching from empty full-screen list to overlay drawer
                    // so rows don't reflow across every frame behind the entering session.
                    .transaction(value: nothingOpen) { $0.animation = nil }
                    .offset(x: reduceMotion ? 0 : (progress - 1) * 40)
                    .opacity(reduceMotion ? progress : 1)
                    .allowsHitTesting(open)
                    .accessibilityHidden(!open)

                if !nothingOpen {
                    let corner = Radius.l * 2 * progress
                    session()
                        .clipShape(.rounded(corner))
                        .background {
                            RoundedRectangle.rounded(corner)
                                .fill(Theme.canvas)
                                .shadow(color: .black.opacity(0.18 * progress), radius: 24, x: -4)
                                .opacity(progress)
                        }
                        .overlay {
                            if open {
                                Color.clear.contentShape(Rectangle())
                                    .onTapGesture { close() }
                                    .gesture(closeDragGesture(width: width))
                                    .accessibilityLabel("Back to Session")
                            }
                        }
                        .offset(x: x)
                        .ignoresSafeArea()
                }
            }
            .background(Theme.sidebar.ignoresSafeArea())
            #if os(iOS)
            .gesture(EdgePan(
                changed: { x in
                    let clamped = max(x, 0)
                    if edgeDrag == 0 && clamped > 0 { Keyboard.dismiss() }
                    edgeDrag = clamped
                },
                ended: { translation, velocity in
                    let shouldOpen = velocity > 300 || (velocity > -100 && translation + velocity * 0.25 > width * 0.35)
                    if shouldOpen { Haptics.tap() }
                    withAnimation(drawerMotion) {
                        window.isSessionDrawerOpen = shouldOpen
                        edgeDrag = 0
                    }
                },
                cancelled: {
                    withAnimation(drawerMotion) { edgeDrag = 0 }
                },
                enabled: !nothingOpen && !open))
            #endif
            .animation(drawerMotion, value: open)
            .onChange(of: closingDragActive) { was, active in
                if was && !active && (drag != 0 || dragHorizontal != nil) {
                    dragHorizontal = nil
                    withAnimation(drawerMotion) { drag = 0 }
                }
            }
            .onChange(of: open) { _, _ in
                dragHorizontal = nil
                if drag != 0 { drag = 0 }
                if edgeDrag != 0 { edgeDrag = 0 }
            }
        }
    }

    private func closeDragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($closingDragActive) { _, state, _ in state = true }
            .onChanged { v in
                if dragHorizontal == nil {
                    dragHorizontal = abs(v.translation.width) > abs(v.translation.height) * 1.4
                }
                guard dragHorizontal == true else { return }
                drag = min(v.translation.width, 0)
            }
            .onEnded { v in
                let wasHorizontal = dragHorizontal == true
                dragHorizontal = nil
                guard wasHorizontal else {
                    if drag != 0 { withAnimation(drawerMotion) { drag = 0 } }
                    return
                }
                let vx = v.velocity.width
                let stayOpen = vx > 300 || (vx > -300 && width + v.predictedEndTranslation.width > width * 0.5)
                withAnimation(drawerMotion) {
                    window.isSessionDrawerOpen = stayOpen
                    drag = 0
                }
            }
    }

    private func close() {
        withAnimation(drawerMotion) { window.isSessionDrawerOpen = false }
    }
}
