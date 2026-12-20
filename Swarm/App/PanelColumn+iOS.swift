import SwiftUI

extension View {
    /// The files or screen panel beside the split view, in place of the inspector: iOS gives the
    /// inspector no width to drag, and in a narrow window turns it into a sheet, which a fold of
    /// the Duo left behind, empty, over the session.
    /// The session takes its new width at once while the panel slides in or out over the edge:
    /// animating the session's width reflowed the whole thread on every frame, and it stuttered.
    /// A session switch shows or hides the panel at once.
    func withPanelColumn<Panel: View>(_ id: String?, selection: String?,
                                      @ViewBuilder panel: @escaping (String) -> Panel) -> some View {
        PanelColumnContainer(id: id, selection: selection, main: self, panel: panel)
    }
}

private struct PanelColumnContainer<Main: View, Panel: View>: View {
    let id: String?
    let selection: String?
    let main: Main
    @ViewBuilder let panel: (String) -> Panel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            main.transaction(value: id != nil) { $0.animation = nil }
            if let id {
                panel(id)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    .zIndex(1)
            }
        }
        .transaction(value: selection) { $0.animation = nil }
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : Motion.gentle, value: id != nil)
    }
}

/// The panel in its column, with a handle on its leading edge to drag its width.
/// While dragging, the panel grows over the session or uncovers it, and the session takes its
/// new width once on release: reflowing the thread with every move stuttered.
struct ResizablePanel<Content: View>: View {
    /// The width the panel opened at, and takes on release.
    @Binding var width: CGFloat
    /// The widest it drags to.
    let limit: CGFloat
    /// The narrowest.
    var minimum: CGFloat = ColumnLayout.panelMinWidth
    /// When folded in book mode, snaps the divider onto the vertical crease without overwriting `width`.
    var fixedWidth: CGFloat? = nil
    /// Double-tapping the divider snaps the panel to an equal 50/50 split.
    var onDoubleTap: (() -> Void)? = nil
    /// Called once a drag ends so the caller can persist the chosen width.
    var onCommit: ((CGFloat) -> Void)? = nil
    @ViewBuilder let content: () -> Content
    /// The panel's width while its edge is dragged; the session keeps its width until release.
    @State private var dragWidth: CGFloat?

    var body: some View {
        let shown = fixedWidth ?? min(width, limit)
        let activeWidth = fixedWidth ?? dragWidth ?? shown
        content()
            .environment(\.panelShowsClose, false)
            .frame(width: activeWidth)
            .background(Theme.canvas)
            .overlay(alignment: .leading) { Theme.hairline.frame(width: 1).ignoresSafeArea() }
            .overlay(alignment: .leading) {
                if fixedWidth == nil {
                    ColumnResizeHandle(edge: .leading, width: dragWidth ?? shown,
                                       dragging: { dragWidth = clamped($0) },
                                       ended: { w in
                                           let next = clamped(w)
                                           width = next
                                           dragWidth = nil
                                           onCommit?(next)
                                       },
                                       cancelled: { dragWidth = nil },
                                       onDoubleTap: onDoubleTap)
                }
            }
            .frame(width: shown, alignment: .trailing)
            .background(Theme.canvas.ignoresSafeArea())
            .onChange(of: fixedWidth) { _, fixed in
                if fixed != nil { dragWidth = nil }
            }
    }

    private func clamped(_ w: CGFloat) -> CGFloat { min(max(w, minimum), limit) }
}
