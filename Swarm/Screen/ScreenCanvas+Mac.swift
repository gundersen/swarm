import SwiftUI
import AppKit
import RoyalVNCKit
import ApplicationServices

/// The remote screen on the Mac, using RoyalVNCKit's framebuffer view for drawing and input.
/// The pointer and keyboard arguments only matter on iOS.
struct ScreenCanvas: NSViewRepresentable {
    let session: ScreenSession
    var cursorMode: Bool
    var showsKeyBar: Bool
    var secureKeys: Bool
    @Binding var keyboard: Bool

    func makeNSView(context: Context) -> Holder { Holder() }

    func updateNSView(_ holder: Holder, context: Context) {
        holder.show(session)
    }

    static func dismantleNSView(_ holder: Holder, coordinator: ()) {
        holder.clear()
    }

    /// Holds the framebuffer view, recreated when the remote screen changes size. Keeps its
    /// window in the remote screen's shape, so the screen fills it at any size.
    final class Holder: NSView {
        private var generation = -1
        private var screen: VNCCAFramebufferView?
        private weak var session: ScreenSession?
        /// The remote screen's size in pixels.
        private var remote: CGSize = .zero

        func show(_ session: ScreenSession) {
            self.session = session
            guard session.generation != generation,
                  let framebuffer = session.framebuffer,
                  let connection = session.connection,
                  let delegate = session.delegate else { return }
            generation = session.generation
            screen?.removeFromSuperview()
            let view = VNCCAFramebufferView(frame: bounds, framebuffer: framebuffer,
                                            connection: connection, connectionDelegate: delegate)
            view.autoresizingMask = [.width, .height]
            view.allowsUpscaling = true
            addSubview(view)
            screen = view
            if window?.isKeyWindow == true { window?.makeFirstResponder(view) }
            hug(framebuffer.cgSize)
        }

        /// Sizes the window to the remote screen's shape, as large as fits but never past one pixel
        /// per point, then corrects it once the screen is laid out at its new size.
        private func hug(_ size: CGSize) {
            guard let window, let content = window.contentView, size.width > 0, size.height > 0 else { return }
            remote = size
            let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
            let chrome = window.frame.height - content.bounds.height + max(content.bounds.height - bounds.height, 0)
            let room = CGSize(width: visible.width * 0.92, height: visible.height * 0.92 - chrome)
            let scale = min(room.width / size.width, room.height / size.height, 1)
            window.setContentSize(CGSize(width: (size.width * scale).rounded(),
                                         height: (size.height * scale).rounded() + max(content.bounds.height - bounds.height, 0)))
            window.center()
            Task { @MainActor [weak self] in
                // Twice: SwiftUI lays the toolbar and the screen out over a pass or two.
                for _ in 0..<2 {
                    try? await Task.sleep(for: .milliseconds(150))
                    self?.snap()
                }
            }
        }

        /// Puts the window in the remote screen's shape, so the screen fills it with no bars: from
        /// the size the screen is actually laid out at, after opening and after you resize. Keeps
        /// the width, or narrows it where the height would run off the screen. Not after a zoom,
        /// which fills the screen and must be able to go back: there the screen scales to fit inside.
        @objc private func snap() {
            guard let window, !window.styleMask.contains(.fullScreen), !window.inLiveResize,
                  remote.width > 0, remote.height > 0, bounds.width > 0, bounds.height > 0 else { return }
            let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
            var picture = CGSize(width: bounds.width, height: (bounds.width * remote.height / remote.width).rounded())
            let room = visible.height - (window.frame.height - bounds.height)
            if picture.height > room {
                picture = CGSize(width: (room * remote.width / remote.height).rounded(), height: room)
            }
            let grow = CGSize(width: picture.width - bounds.width, height: picture.height - bounds.height)
            var frame = window.frame
            defer {
                // Close to the shape while you drag, with the toolbar's fixed height; exact once you let go.
                window.contentAspectRatio = window.contentRect(forFrameRect: frame).size
            }
            guard abs(grow.width) > 1 || abs(grow.height) > 1 else { return }
            // Anchored at the top left, as a resize leaves it, and kept on the screen.
            frame.size.width += grow.width
            frame.size.height += grow.height
            frame.origin.y -= grow.height
            frame.origin.y = max(frame.minY, visible.minY)
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            window.setFrame(frame, display: true, animate: false)
        }

        // MARK: - ⌘V with a password

        private var pasteMonitor: Any?

        /// ⌘V while a password manager's password is on the clipboard types it on the remote screen:
        /// the shared clipboard never carries passwords, so ⌘V sent as keys would paste something
        /// else. Caught before RoyalVNCKit sends the keys.
        private func watchPaste() {
            guard pasteMonitor == nil else { return }
            pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                nonisolated(unsafe) let event = event
                // Local monitors run on the main thread.
                let handled = MainActor.assumeIsolated { self?.pastesPassword(event) ?? false }
                return handled ? nil : event
            }
        }

        private func stopWatchingPaste() {
            if let pasteMonitor { NSEvent.removeMonitor(pasteMonitor) }
            pasteMonitor = nil
        }

        private func pastesPassword(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, let screen, window.firstResponder === screen,
                  event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "v",
                  let session, let password = ClipboardSync.copiedPassword() else { return false }
            session.typePassword(password)
            return true
        }

        func clear() {
            stopWatchingPaste()
            screen?.removeFromSuperview()
            screen = nil
            session?.reclaimDelegate()
        }

        /// The remote screen has the keyboard only while its window is key. RoyalVNCKit turns the
        /// Mac's system shortcuts off while its view has the keyboard and back on when it loses
        /// it, but not when the window stops being key, which left ⌘Space off in Swarm's other
        /// windows.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { stopWatchingPaste(); return }
            watchPaste()
            if let screen, window.isKeyWindow { window.makeFirstResponder(screen) }
            NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey),
                                                   name: NSWindow.didBecomeKeyNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey),
                                                   name: NSWindow.didResignKeyNotification, object: window)
            NotificationCenter.default.addObserver(self, selector: #selector(snap),
                                                   name: NSWindow.didEndLiveResizeNotification, object: window)
        }

        @objc private func windowBecameKey() {
            if let screen { window?.makeFirstResponder(screen) }
        }

        @objc private func windowResignedKey() {
            if let screen, window?.firstResponder === screen { window?.makeFirstResponder(nil) }
        }
    }
}

/// Asks for Accessibility, which macOS requires before Swarm may send system shortcuts such as
/// ⌘Space and ⌘Tab to the remote Mac. Shown only until it's allowed.
struct SystemShortcutsButton: View {
    let host: String
    @State private var allowed = AXIsProcessTrusted()

    var body: some View {
        if !allowed {
            Button("Allow System Shortcuts", systemImage: "command") {
                // Shows macOS's own prompt, with a button to the Accessibility list in System Settings.
                // The key is spelled out: the imported constant is a mutable global, which Swift 6 refuses.
                allowed = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            }
            .help("Send ⌘Space, ⌘Tab and other system shortcuts to \(host). macOS asks you to allow Swarm in Accessibility first.")
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                allowed = AXIsProcessTrusted()
            }
        }
    }
}
