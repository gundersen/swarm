import SwiftUI
import SwiftTerm

/// Hosts a session's long-lived TerminalView, moved between containers and never recreated so scrollback survives.
struct TerminalHostView: UIViewRepresentable {
    let terminal: TerminalSession
    var appearance: TerminalAppearance = .matchApp

    func makeUIView(context: Context) -> TerminalContainer {
        let container = TerminalContainer()
        terminal.appearanceOverride = appearance
        container.host(terminal)
        DispatchQueue.main.async {
            terminal.applyColors()
            container.updateBackground()
        }
        return container
    }

    func updateUIView(_ container: TerminalContainer, context: Context) {
        if terminal.appearanceOverride != appearance {
            terminal.appearanceOverride = appearance
        }
        container.host(terminal)
        container.updateBackground()
    }

    static func dismantleUIView(_ container: TerminalContainer, coordinator: ()) {
        container.detachIfHosting()
    }
}

final class TerminalContainer: UIView {
    private weak var session: TerminalSession?
    private weak var hosted: TerminalView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(Theme.terminal)
        clipsToBounds = true
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: TerminalContainer, _: UITraitCollection) in
            self.updateBackground()
        }
        for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification,
                     UIResponder.keyboardDidChangeFrameNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: name, object: nil)
        }
    }

    func updateBackground() {
        if let session {
            backgroundColor = Theme.terminalPalette(dark: session.isDark).background
        } else {
            backgroundColor = UIColor(Theme.terminal)
        }
    }

    /// The keyboard's top edge in this view's coordinates, while the keyboard covers the view.
    private var keyboardTop: CGFloat?

    @objc private func keyboardChanged(_ note: Notification) {
        if let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, window != nil {
            let local = convert(end, from: nil)
            keyboardTop = (note.name == UIResponder.keyboardWillHideNotification || local.minY >= bounds.maxY)
                ? nil : local.minY
        }
        setNeedsLayout()
        layoutIfNeeded()
    }

    /// Sizes the terminal to whole rows pinned to the bottom, so tmux's status line is
    /// just above the edge or the keyboard and any spare fraction ends up at the top.
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let view = hosted else { return }
        var area = bounds.inset(by: UIEdgeInsets(top: 8, left: 10, bottom: 12, right: 10))
        if let top = keyboardTop, top - 6 < area.maxY {
            area.size.height = max(0, top - 6 - area.minY)
        }
        let cell = view.caretFrame.height
        let height = cell > 1 ? floor(area.height / cell) * cell : area.height
        let frame = CGRect(x: area.minX, y: area.maxY - height, width: area.width, height: height)
        if view.frame != frame { view.frame = frame }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Hides the view's scroll edge effects: as a scroll view, the floating toolbar would paint its soft edge over the terminal.
    func host(_ terminal: TerminalSession) {
        session = terminal
        let view = terminal.view
        for sub in subviews where sub !== view {
            sub.removeFromSuperview()
        }
        guard hosted !== view || view.superview !== self else { return }
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = true
        view.topEdgeEffect.isHidden = true
        view.bottomEdgeEffect.isHidden = true
        addSubview(view)
        keyboardLayoutGuide.followsUndockedKeyboard = true
        hosted = view
        setNeedsLayout()
        layoutIfNeeded()
    }

    func detachIfHosting() {
        if let hosted, hosted.superview === self {
            hosted.removeFromSuperview()
        }
        hosted = nil
        session = nil
    }

}
