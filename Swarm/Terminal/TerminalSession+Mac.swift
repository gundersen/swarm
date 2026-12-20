import AppKit
import SwiftTerm

/// The Mac side of `TerminalSession`: SwiftTerm's AppKit view. A Mac has a hardware
/// keyboard and a pointer, so there's no key bar and no tap-to-type.
extension TerminalSession {
    func configureView() {
        view.onAppearanceChange = { [weak self] in
            MainActor.assumeIsolated { self?.applyColors() }
        }
    }

    var isDark: Bool {
        switch appearanceOverride {
        case .dark: true
        case .light: false
        case .matchApp: view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
    }

    func prepareForColors(_ p: Theme.TerminalPalette) {
        view.wantsLayer = true
        view.layer?.isOpaque = false
        view.layer?.backgroundColor = p.background.cgColor
    }

    /// The monospaced font; SwiftTerm derives bold and italic from the family.
    func setFontSize(_ size: CGFloat) {
        view.font = Theme.monoUI(size)
    }

    /// Does nothing: the key bar exists only on iOS.
    func setKeyBarVisible(_ visible: Bool) {}

    func relayoutContainer() {
        view.superview?.needsLayout = true
    }
}
