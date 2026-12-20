import SwiftUI
import UIKit

/// UIKit's leading-edge pan, which tracks from the first point and wins over the content's scrolling.
struct EdgePan: UIGestureRecognizerRepresentable {
    var changed: (CGFloat) -> Void
    var ended: (_ translation: CGFloat, _ velocity: CGFloat) -> Void
    /// Called when the edge pan is cancelled or fails (for example, drawer opened programmatically)
    /// so the caller resets live drag offsets without treating cancellation as a close gesture.
    var cancelled: (() -> Void)? = nil
    var enabled = true

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let pan = UIScreenEdgePanGestureRecognizer()
        pan.edges = .left
        pan.isEnabled = enabled
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIScreenEdgePanGestureRecognizer, context: Context) {
        pan.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ pan: UIScreenEdgePanGestureRecognizer, context: Context) {
        let x = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed: changed(x)
        case .ended: ended(x, pan.velocity(in: pan.view).x)
        case .cancelled, .failed: cancelled?()
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            false
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard other !== g, !(other is UIScreenEdgePanGestureRecognizer) else { return false }
            // Keep scroll views, terminals, and session swipes from stealing a leading-edge drag.
            return other is UIPanGestureRecognizer || other is UISwipeGestureRecognizer
        }
    }
}
