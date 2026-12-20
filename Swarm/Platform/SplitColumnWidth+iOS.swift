import SwiftUI
import UIKit

extension View {
    /// Sets the sidebar's width and split behavior on the split view itself. iOS keeps a SwiftUI
    /// sidebar at least about 320 points wide whatever `navigationSplitViewColumnWidth` asks, and
    /// `.balanced` tiles even on narrow screens; the split view under it takes both directly.
    func sidebarWidth(min: CGFloat, ideal: CGFloat, max: CGFloat, overlay: Bool = false) -> some View {
        background(SplitColumnWidth(min: min, ideal: ideal, max: max, overlay: overlay).frame(width: 0, height: 0))
    }
}

private struct SplitColumnWidth: UIViewControllerRepresentable {
    let min: CGFloat
    let ideal: CGFloat
    let max: CGFloat
    let overlay: Bool

    func makeUIViewController(context: Context) -> Probe { Probe() }

    func updateUIViewController(_ probe: Probe, context: Context) {
        probe.widths = (min, ideal, max)
        probe.overlay = overlay
        probe.scheduleApply()
    }

    /// Placed in the detail column, so its split view controller is the one to configure.
    final class Probe: UIViewController {
        var widths: (min: CGFloat, ideal: CGFloat, max: CGFloat) = (0, 0, 0)
        var overlay = false
        private var scheduled = false

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            scheduleApply()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            scheduleApply()
        }

        /// Coalesces mutations onto the next runloop turn so we never mutate `UISplitViewController`
        /// synchronously inside `viewWillLayoutSubviews` during a window resize transition.
        func scheduleApply() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                self.applyNow()
            }
        }

        func applyNow() {
            guard widths.ideal > 0, let split = splitViewController else { return }
            if split.minimumPrimaryColumnWidth != widths.min { split.minimumPrimaryColumnWidth = widths.min }
            if split.maximumPrimaryColumnWidth != widths.max { split.maximumPrimaryColumnWidth = widths.max }
            if split.preferredPrimaryColumnWidth != widths.ideal { split.preferredPrimaryColumnWidth = widths.ideal }
            // `.automatic` on wide iPad tiles on toolbar tap and floats interactively on edge swipe;
            // `.overlay` on Duo and narrow/portrait windows always floats over the session.
            let behavior: UISplitViewController.SplitBehavior = overlay ? .overlay : .automatic
            if split.preferredSplitBehavior != behavior { split.preferredSplitBehavior = behavior }
            if !split.presentsWithGesture { split.presentsWithGesture = true }
        }
    }
}

/// A strip along a column's edge, with a grabber in its middle, that drags the column's width:
/// `dragging` with each move, `ended` once on release. The widths are as dragged, unclamped,
/// so a caller can read a drag past the narrowest as a wish to hide the column.
struct ColumnResizeHandle: View {
    /// The column's edge the strip sits on: leading for a panel on the right, trailing for the sidebar.
    let edge: HorizontalEdge
    let width: CGFloat
    var dragging: (CGFloat) -> Void
    var ended: (CGFloat) -> Void
    /// Called if the drag is interrupted (rotation, fold, system gesture) so overlays reset cleanly.
    var cancelled: (() -> Void)? = nil
    /// Optional double-tap action (for example, snapping the file panel to an equal 50/50 split).
    var onDoubleTap: (() -> Void)? = nil
    @State private var start: CGFloat?
    @GestureState private var dragActive = false

    var body: some View {
        let sign: CGFloat = edge == .leading ? -1 : 1
        Color.clear
            .frame(width: 24)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            // Only while dragging: at rest the grip sat on the edge for good, and the edge drags without it.
            .overlay(alignment: edge == .leading ? .leading : .trailing) {
                Capsule()
                    .fill(.secondary)
                    .frame(width: 6, height: 48)
                    .offset(x: sign * 3)
                    .opacity(start == nil ? 0 : 1)
                    .animation(Motion.quick, value: start == nil)
            }
            .modifier(OptionalDoubleTap(enabled: onDoubleTap != nil) {
                guard start == nil else { return }
                onDoubleTap?()
            })
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .updating($dragActive) { _, state, _ in state = true }
                .onChanged { value in
                    let from = start ?? width
                    if start == nil { start = from }
                    dragging(from + sign * value.translation.width)
                }
                .onEnded { value in
                    ended((start ?? width) + sign * value.translation.width)
                    start = nil
                })
            .onChange(of: dragActive) { was, active in
                if was && !active && start != nil {
                    start = nil
                    cancelled?()
                }
            }
            .accessibilityHidden(true)
    }
}

private struct OptionalDoubleTap: ViewModifier {
    let enabled: Bool
    let action: () -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content.onTapGesture(count: 2, perform: action)
        } else {
            content
        }
    }
}
