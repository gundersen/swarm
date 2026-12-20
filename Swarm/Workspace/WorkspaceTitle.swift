import SwiftUI
#if os(iOS)
import UIKit
#endif

extension View {
    /// The window's title and subtitle: the focused session's name, its host and branch.
    func workspaceTitle(_ id: String?) -> some View { modifier(WorkspaceTitle(id: id)) }
}

private struct WorkspaceTitle: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    let id: String?

    func body(content: Content) -> some View {
        let identity = id.flatMap { model.sessions.identity(of: $0) }
        let terminal = id.flatMap { model.terminals.existing($0) }
        let title = identity?.name ?? terminal?.sessionName ?? ""
        let hostName = id.map { TmuxSession.host(ofID: $0) } ?? terminal?.host.name
        let subtitle = [hostName, terminal?.isShell == true ? "no tmux" : identity?.branch]
            .compactMap { $0 }.joined(separator: " · ")
        content
            // Always use the native title and subtitle so alignment, typography and truncation
            // match file panes on iPhone, iPad and Duo (ToolbarItem(.title) centers its intrinsic
            // width on iOS 27 even when its contents are leading-aligned).
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            #if os(iOS)
            .background {
                NavigationBarTitleTap(onTap: (identity != nil && id != nil) ? {
                    if let id { window.sessionInfo = id }
                } : nil)
                .frame(width: 0, height: 0)
            }
            #endif
            .sheet(isPresented: Binding(get: { window.sessionInfo != nil }, set: { if !$0 { window.sessionInfo = nil } })) {
                if let shown = window.sessionInfo, let session = model.session(id: shown) {
                    SessionInfoSheet(session: session)
                }
            }
    }
}

#if os(iOS)
/// Recognizes taps on the native navigation bar's title/subtitle labels without replacing
/// `navigationItem.titleView`, keeping native alignment on every form factor.
private struct NavigationBarTitleTap: UIViewControllerRepresentable {
    var onTap: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> Probe {
        let vc = Probe()
        vc.coordinator = context.coordinator
        context.coordinator.onTap = onTap
        return vc
    }

    func updateUIViewController(_ vc: Probe, context: Context) {
        context.coordinator.onTap = onTap
        vc.attach()
    }

    static func dismantleUIViewController(_ vc: Probe, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Probe: UIViewController {
        weak var coordinator: Coordinator?

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent == nil { coordinator?.detach() } else { attach() }
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            attach()
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            coordinator?.detach()
        }

        func attach() {
            coordinator?.attach(to: navigationController?.navigationBar)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTap: (() -> Void)?
        private weak var bar: UINavigationBar?
        private var recognizer: UITapGestureRecognizer?

        func attach(to navigationBar: UINavigationBar?) {
            guard navigationBar !== bar else { return }
            detach()
            guard let navigationBar else { return }
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            navigationBar.addGestureRecognizer(tap)
            bar = navigationBar
            recognizer = tap
        }

        func detach() {
            if let bar, let recognizer {
                bar.removeGestureRecognizer(recognizer)
            }
            bar = nil
            recognizer = nil
        }

        @objc private func handleTap() {
            onTap?()
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard onTap != nil, let bar, let hit = touch.view else { return false }
            var current: UIView? = hit
            while let view = current, view !== bar {
                if Self.isBarControl(view) { return false }
                current = view.superview
            }
            let point = touch.location(in: bar)
            let rect = titleBounds(in: bar)
            return !rect.isNull && rect.insetBy(dx: -6, dy: -4).contains(point)
        }

        private func titleBounds(in bar: UINavigationBar) -> CGRect {
            var union = CGRect.null
            func walk(_ view: UIView) {
                if view.isHidden || view.alpha <= 0.01 { return }
                if Self.isBarControl(view) { return }
                if let label = view as? UILabel, let text = label.text, !text.isEmpty {
                    let frame = label.convert(label.bounds, to: bar)
                    if !frame.isEmpty { union = union.union(frame) }
                    return
                }
                for subview in view.subviews { walk(subview) }
            }
            for subview in bar.subviews { walk(subview) }
            return union
        }

        private static func isBarControl(_ view: UIView) -> Bool {
            if view is UIControl { return true }
            let name = String(describing: type(of: view))
            return name.contains("Button") || name.contains("BarItem")
        }
    }
}
#endif
