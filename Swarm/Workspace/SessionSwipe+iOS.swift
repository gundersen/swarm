import SwiftTerm
import SwiftUI
import UIKit

/// A sideways flick to the next or previous session, as a UIKit swipe so it only fires on a clear flick.
/// The swipe is off while typing (drags move the cursor), for pointer/pencil drags, over terminal text
/// selection (and terminals on iPad), near the leading edge (the list's swipe) and over horizontal scrollers.
struct SessionSwipe: UIGestureRecognizerRepresentable {
    /// Left goes to the next session, right to the previous.
    let direction: UISwipeGestureRecognizer.Direction
    var isEnabled: Bool = true
    var action: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UISwipeGestureRecognizer {
        let swipe = UISwipeGestureRecognizer()
        swipe.direction = direction
        swipe.isEnabled = isEnabled
        swipe.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        swipe.delegate = context.coordinator
        return swipe
    }

    func updateUIGestureRecognizer(_ swipe: UISwipeGestureRecognizer, context: Context) {
        swipe.direction = direction
        swipe.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ swipe: UISwipeGestureRecognizer, context: Context) {
        if swipe.state == .ended { action() }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if touch.type != .direct { return false }
            if UIResponder.current is UITextInput { return false }
            if Self.isInside(ComposerUITextView.self, of: touch.view) { return false }
            if let terminal = Self.enclosingTerminal(of: touch.view) {
                // On iPad, drags in the terminal select text (and the sidebar switches sessions);
                // on iPhone, an active selection owns horizontal drags on its handles.
                if terminal.traitCollection.userInterfaceIdiom == .pad { return false }
                if terminal.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil) {
                    return false
                }
            }
            guard let window = g.view?.window else { return true }
            return touch.location(in: window).x > 40
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            if other is UIScreenEdgePanGestureRecognizer || other is UISwipeGestureRecognizer {
                return false
            }
            if let terminal = Self.enclosingTerminal(of: other.view),
               other !== terminal.panGestureRecognizer {
                return false
            }
            if let scroll = other.view as? UIScrollView,
               scroll.contentSize.width > scroll.bounds.width + 1 { return false }
            return true
        }

        private static func isInside<V: UIView>(_ kind: V.Type, of view: UIView?) -> Bool {
            var current = view
            while let v = current {
                if v is V { return true }
                current = v.superview
            }
            return false
        }

        private static func enclosingTerminal(of view: UIView?) -> TerminalView? {
            var current = view
            while let v = current {
                if let terminal = v as? TerminalView { return terminal }
                current = v.superview
            }
            return nil
        }
    }
}
extension UIResponder {
    /// The first responder, found by sending an action to nil that the responder answers.
    static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(reportAsCurrent), to: nil, from: nil, for: nil)
        return found
    }
    private static weak var found: UIResponder?
    @objc private func reportAsCurrent() { UIResponder.found = self }
}
