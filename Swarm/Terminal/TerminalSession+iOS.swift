import UIKit
import SwiftTerm

/// The iOS side of `TerminalSession`: SwiftTerm's UIKit view, the software keyboard, its key bar and touch.
extension TerminalSession {
    func configureView() {
        installKeyboardTap()
        view.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (_: TerminalView, _: UITraitCollection) in
            MainActor.assumeIsolated { self?.applyColors() }
        }
    }

    var isDark: Bool {
        switch appearanceOverride {
        case .dark: true
        case .light: false
        case .matchApp: view.traitCollection.userInterfaceStyle == .dark
        }
    }

    /// Makes the view non-opaque, since SwiftTerm clears default-background cells to transparent and they'd paint black otherwise.
    func prepareForColors(_ p: Theme.TerminalPalette) {
        view.isOpaque = false
        view.layer.isOpaque = false
        view.backgroundColor = p.background
    }

    func setFontSize(_ size: CGFloat) {
        view.setFonts(normal: Theme.monoUI(size),
                      bold: Theme.monoUI(size, bold: true),
                      italic: Theme.monoUI(size, italic: true),
                      boldItalic: Theme.monoUI(size, bold: true, italic: true))
    }

    /// Shows or hides SwiftTerm's key bar, keeping it so it can come back.
    func setKeyBarVisible(_ visible: Bool) {
        if keyBar == nil { keyBar = view.inputAccessoryView }
        view.inputAccessoryView = visible ? keyBar : nil
        view.reloadInputViews()
    }

    func relayoutContainer() {
        view.superview?.setNeedsLayout()
    }
}

extension TerminalSession: UIGestureRecognizerDelegate {
    /// Adds a tap alongside SwiftTerm's own: a tap near the cursor's rows only shows the keyboard,
    /// a tap anywhere else toggles it, and the tap waits for double taps so selecting a word doesn't toggle.
    func installKeyboardTap() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(keyboardTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        for case let other as UITapGestureRecognizer in view.gestureRecognizers ?? [] where other.numberOfTapsRequired == 2 {
            tap.require(toFail: other)
        }
        view.addGestureRecognizer(tap)
    }

    @objc func keyboardTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        let point = gesture.location(in: view)
        let caret = view.caretFrame
        let row = max(caret.height, 10)
        let inputBox = CGRect(x: view.bounds.minX, y: caret.minY - 2 * row,
                              width: view.bounds.width, height: 4 * row)
        if inputBox.contains(point) {
            if !keyboardWasUp { _ = view.becomeFirstResponder() }
        } else if keyboardWasUp {
            _ = view.resignFirstResponder()
        } else {
            _ = view.becomeFirstResponder()
        }
    }

    /// Notes whether the keyboard was up at touch-down, since SwiftTerm's tap may raise it before the toggle runs.
    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        MainActor.assumeIsolated { keyboardWasUp = view.isFirstResponder }
        return true
    }

    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                       shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

