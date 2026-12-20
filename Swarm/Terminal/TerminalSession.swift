import Foundation
#if os(iOS)
import UIKit
#endif
import Observation
import SwiftTerm
import Citadel
import NIOCore
import NIOSSH

/// A live terminal attached to one tmux session, or a plain shell outside tmux: the SSH PTY, its pump and redraws.
/// The session owns its view, so switching sessions keeps each terminal as it was without a reconnect.
@MainActor
@Observable
final class TerminalSession: NSObject {
    enum State: Equatable {
        case connecting
        case live
        case ended(String?)
    }

    let id: String
    let host: Host
    /// The tmux attach or new-session command run on the PTY, or the login shell.
    let command: String
    /// Used after the terminal has connected once, so reattaching to a session created with
    /// `newSession` never recreates a session that was renamed or ended.
    let reconnectCommand: String
    let sessionName: String
    /// A shell outside tmux: nothing to reattach to, so a new connection is a new shell,
    /// and nothing repaints the screen after a resize.
    let isShell: Bool
    private(set) var state: State = .connecting
    private(set) var title: String = ""
    /// A selection was just copied, for a brief "Copied" badge.
    private(set) var justCopied = false
    /// Per-session or global terminal light/dark override; `.matchApp` follows the app's appearance.
    @ObservationIgnored var appearanceOverride: TerminalAppearance = .matchApp {
        didSet {
            if appearanceOverride != oldValue { applyColors() }
        }
    }

    @ObservationIgnored let view: SwarmTerminalView
    private(set) var uploadingImage = false
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The current connection's number, so a stopped connection's late cleanup can't end its replacement.
    @ObservationIgnored private var generation = 0
    /// The connection may have died unnoticed in the background; `refreshIfStale` then reattaches.
    @ObservationIgnored var stale = false
    @ObservationIgnored private var outbound: AsyncStream<Outbound>.Continuation?
    @ObservationIgnored private var size: (cols: Int, rows: Int) = (80, 24)
    /// The view has laid out once, so `size` is real. Starting before that runs the shell at
    /// 80 columns, and narrowing rewraps its first output up into the scrollback.
    @ObservationIgnored private var sized = false
    @ObservationIgnored private var waitingForSize: Task<Void, Never>?
    /// Disconnects a tmux terminal that stays off screen, so hidden terminals stop parsing
    /// an agent's redraws (several a second) on the main thread. Cancelled when it's shown again.
    @ObservationIgnored private var suspension: Task<Void, Never>?
    /// Disconnected while off screen; showing it again reattaches.
    @ObservationIgnored private var suspended = false
    /// True once the PTY connected at least once, so later starts attach instead of creating.
    @ObservationIgnored private var hasAttached = false
    /// Long enough that switching away and back stays instant without holding idle PTYs on iOS.
    #if os(iOS)
    private static let offscreenGrace: Duration = .seconds(6)
    #else
    private static let offscreenGrace: Duration = .seconds(20)
    #endif

    private enum Outbound {
        case data([UInt8])
        case resize(Int, Int)
    }

    #if os(iOS)
    @ObservationIgnored var keyBar: UIView?
    @ObservationIgnored var keyboardWasUp = false
    #endif

    /// The creation time of the tmux session this terminal attached to, nil until a scan lists it
    /// for a terminal that started the session: a new session by the same name needs a new one.
    @ObservationIgnored var created: Date?

    /// Whether this terminal is attached to `session`, and not to an earlier session by its name.
    func attaches(to session: TmuxSession) -> Bool {
        guard let created else {
            // Started by New Session before a scan listed it. An attach that ended may have
            // caught the session it replaced on its way out.
            if state == .ended(nil) { return false }
            created = session.created
            return true
        }
        return abs(created.timeIntervalSince(session.created)) < Self.sameSessionTolerance
    }

    /// How far apart two creation times can be and still be the same tmux session.
    static let sameSessionTolerance: TimeInterval = 2

    init(id: String, host: Host, sessionName: String, command: String, reconnectCommand: String? = nil, isShell: Bool = false, fontSize: CGFloat) {
        self.id = id
        self.host = host
        self.sessionName = sessionName
        self.command = command
        self.reconnectCommand = reconnectCommand ?? command
        self.isShell = isShell
        self.view = SwarmTerminalView(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        super.init()
        configure(fontSize: fontSize)
        view.copyOnSelect = .clipboard
        view.onPasteImage = { [weak self] image in
            guard let self else { return }
            Task { await self.pasteImage(image) }
        }
    }

    // MARK: - Appearance

    private func configure(fontSize: CGFloat) {
        view.terminalDelegate = self
        configureView()
        setFontSize(fontSize)
        applyColors()
        view.setCursorStyle(.blinkBlock)
        view.optionAsMetaKey = true
        view.allowMouseReporting = true
    }

    /// Applies the palette and tells tmux light or dark. Also called once the view is on
    /// screen, since colors set before the renderer exists never reach it.
    func applyColors() {
        let dark = isDark
        let p = Theme.terminalPalette(dark: dark)
        prepareForColors(p)
        view.installColors(p.swiftTermColors)
        view.nativeBackgroundColor = p.background
        view.nativeForegroundColor = p.foreground
        view.caretColor = p.cursor
        view.caretTextColor = p.background
        view.selectedTextBackgroundColor = p.selection
        view.minimumContrastRatio = p.minimumContrast
        view.updateColorScheme(dark ? .dark : .light)
        #if os(iOS)
        let keyboard: UIKeyboardAppearance = dark ? .dark : .light
        if view.keyboardAppearance != keyboard {
            view.keyboardAppearance = keyboard
            if view.isFirstResponder { view.reloadInputViews() }
        }
        #endif
    }

    // MARK: - Resizing

    @ObservationIgnored private var redrawTask: Task<Void, Never>?
    @ObservationIgnored private var claimTask: Task<Void, Never>?

    /// Once a resize settles, clears SwiftTerm's reflowed copy and resizes tmux one row smaller and back
    /// so it repaints fully. Only plain resizes: `refresh-client` can send tmux into a repaint loop that freezes the server.
    private func scheduleRedraw() {
        guard !isShell else { return }
        redrawTask?.cancel()
        redrawTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, !Task.isCancelled, case .live = self.state else { return }
            let (c, r) = self.size
            guard Self.sane(c, r), Self.sane(c, r - 1) else { return }
            self.view.feed(text: "\u{1b}[H\u{1b}[2J\u{1b}[3J")
            self.outbound?.yield(.resize(c, r - 1))
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else {
                self.outbound?.yield(.resize(c, r))
                return
            }
            self.outbound?.yield(.resize(c, r))
            try? await Task.sleep(for: .milliseconds(200))
            self.view.scroll(toPosition: 1)
            self.view.setNeedsDisplay(self.view.bounds)
        }
    }

    /// Makes this device the one tmux sizes the window for. The host sizes a session for the
    /// device that typed or resized last, so another device showing it at its own size left
    /// this one with the window drawn small in a field of dots. A resize one row smaller and
    /// back counts as resizing, and tmux redraws the window at this size.
    func claimSize() {
        guard !isShell, case .live = state, claimTask == nil else { return }
        let (c, r) = size
        guard Self.sane(c, r), Self.sane(c, r - 1) else { return }
        claimTask = Task { [weak self] in
            self?.outbound?.yield(.resize(c, r - 1))
            try? await Task.sleep(for: .milliseconds(150))
            self?.outbound?.yield(.resize(c, r))
            self?.claimTask = nil
        }
    }

    /// Filters out mid-layout sizes, like 0 rows, that tmux must never get.
    nonisolated static func sane(_ cols: Int, _ rows: Int) -> Bool { cols >= 10 && rows >= 4 }

    // MARK: - Connection

    /// Opens the PTY and pumps it; a detach ends it with tmux's exit status, which isn't an error.
    func start() {
        suspension?.cancel()
        suspension = nil
        if suspended {
            suspended = false
            reconnect()
            return
        }
        if stale, task != nil { reconnect(); return }
        guard task == nil else { claimSize(); return }
        if !sized {
            guard waitingForSize == nil else { return }
            waitingForSize = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                self.sized = true
                self.waitingForSize = nil
                self.start()
            }
            return
        }
        stale = false
        generation += 1
        let gen = generation
        state = .connecting
        let (stream, continuation) = AsyncStream<Outbound>.makeStream()
        outbound = continuation
        let (cols, rows) = (max(size.cols, 20), max(size.rows, 5))
        let host = host
        let command = hasAttached ? reconnectCommand : command

        task = Task { [weak self] in
            do {
                let client = try await ConnectionPool.shared.client(for: host)
                let hold = await ConnectionPool.shared.holdChannel(on: host)
                defer { hold.release() }
                let request = SSHChannelRequestEvent.PseudoTerminalRequest(
                    wantReply: true, term: "xterm-256color",
                    terminalCharacterWidth: cols, terminalRowHeight: rows,
                    terminalPixelWidth: 0, terminalPixelHeight: 0,
                    terminalModes: SSHTerminalModes([:]))
                try await client.withPTY(request, command: command) { @Sendable inbound, writer in
                    await MainActor.run {
                        if self?.generation == gen {
                            self?.hasAttached = true
                            self?.state = .live
                        }
                    }
                    let pump = Task {
                        for await item in stream {
                            switch item {
                            case .data(let bytes):
                                try? await writer.write(ByteBuffer(bytes: bytes))
                            case .resize(let c, let r):
                                try? await writer.changeSize(cols: c, rows: r, pixelWidth: 0, pixelHeight: 0)
                            }
                        }
                    }
                    defer { pump.cancel() }
                    await MainActor.run { self?.sendCurrentSize() }
                    for try await chunk in inbound {
                        if Task.isCancelled { break }
                        let buffer: ByteBuffer
                        switch chunk {
                        case .stdout(let b): buffer = b
                        case .stderr(let b): buffer = b
                        }
                        let bytes = Array(buffer.readableBytesView)
                        let out = bytes
                        let active = await MainActor.run { () -> Bool in
                            guard let self, self.generation == gen else { return false }
                            self.view.feed(byteArray: out[...])
                            return true
                        }
                        if !active { break }
                    }
                }
                // A closed connection ends the PTY's output like a detach does, with no exit status.
                // Ending with an error lets the terminal reattach when the app comes back.
                let lost = client.isConnected ? nil : SwarmError.unreachable(host.name).errorDescription
                await MainActor.run { self?.finish(lost, generation: gen) }
            } catch {
                let message = (SwarmError.from(error, host: host)).errorDescription
                let isExit = error is SSHClient.CommandFailed
                if error is CancellationError || Task.isCancelled { return }
                // The connection stays unless it stops answering: other terminals, scans and
                // files share it.
                await MainActor.run { self?.finish(isExit ? nil : message, generation: gen) }
                if !isExit { await ConnectionPool.shared.verify(host) }
            }
        }
    }

    private func finish(_ error: String?, generation gen: Int) {
        guard gen == generation else { return }
        state = .ended(error)
        task = nil
        outbound?.finish()
        outbound = nil
    }

    /// Resets the screen with RIS before reattaching, then reapplies the palette RIS cleared.
    /// A shell keeps its old output above the new shell's prompt instead.
    func reconnect() {
        stop()
        if isShell {
            view.feed(text: "\r\n")
        } else {
            view.feed(text: "\u{1b}c")
            applyColors()
        }
        start()
    }

    /// Called when the terminal leaves the screen. A shell stays connected, since disconnecting ends it.
    func didLeaveScreen() {
        guard !isShell, task != nil else { return }
        suspension?.cancel()
        suspension = Task { [weak self] in
            try? await Task.sleep(for: Self.offscreenGrace)
            guard let self, !Task.isCancelled else { return }
            self.stop()
            self.suspended = true
        }
    }

    /// Marks an off-screen terminal suspended so it only reconnects when brought back on screen.
    func markSuspendedIfOffscreen() {
        guard !isShell else { return }
        stop()
        suspended = true
    }

    func stop() {
        generation += 1
        suspension?.cancel()
        redrawTask?.cancel()
        task?.cancel()
        task = nil
        outbound?.finish()
        outbound = nil
    }

    /// Uploads a pasted image and types its path, padded with spaces.
    func pasteImage(_ image: PastedImage) async {
        uploadingImage = true
        defer { uploadingImage = false }
        if let path = try? await RemoteFiles.upload(image.data, ext: image.ext, on: host) {
            send(" " + path + " ")
        } else {
            Haptics.error()
        }
    }

    func send(_ text: String) {
        outbound?.yield(.data(Array(text.utf8)))
    }

    private func sendCurrentSize() {
        outbound?.yield(.resize(size.cols, size.rows))
    }

    /// Reattaches when the connection ended with an error.
    func resumeIfNeeded() {
        if case .ended(let error) = state, error != nil { reconnect() }
    }

    /// Reattaches if the connection may have died while the app was away. Never for a shell,
    /// since that would replace one that may still be alive with a new one.
    func refreshIfStale() {
        if stale, !isShell { reconnect() }
    }
}

extension TerminalSession: TerminalViewDelegate {
    /// Ignores repeats of the current size, since redrawing tmux for those makes the terminal flicker.
    nonisolated func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        MainActor.assumeIsolated {
            guard size != (newCols, newRows) else { return }
            size = (newCols, newRows)
            guard Self.sane(newCols, newRows) else { return }
            if !sized, view.window != nil {
                sized = true
                if let waiting = waitingForSize {
                    waiting.cancel()
                    waitingForSize = nil
                    start()
                }
            }
            outbound?.yield(.resize(newCols, newRows))
            scheduleRedraw()
            relayoutContainer()
        }
    }

    nonisolated func setTerminalTitle(source: TerminalView, title: String) {
        MainActor.assumeIsolated { self.title = title }
    }

    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    nonisolated func selectionFinished(source: TerminalView) {
        MainActor.assumeIsolated {
            guard let text = view.getSelection(),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            showCopied()
        }
    }

    /// With tmux's mouse mode on, a drag selects in tmux, which copies with OSC 52 (set-clipboard).
    nonisolated func clipboardCopy(source: TerminalView, content: Data) {
        MainActor.assumeIsolated {
            guard let text = String(data: content, encoding: .utf8),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            Pasteboard.string = text
            showCopied()
        }
    }

    private func showCopied() {
        Haptics.selection()
        justCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            justCopied = false
        }
    }

    nonisolated func send(source: TerminalView, data: ArraySlice<UInt8>) {
        let bytes = Array(data)
        MainActor.assumeIsolated { _ = outbound?.yield(.data(bytes)) }
    }

    nonisolated func scrolled(source: TerminalView, position: Double) {}

    nonisolated func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    nonisolated func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        let link = request.link
        MainActor.assumeIsolated {
            if let url = URL(string: link), let scheme = url.scheme, ["http", "https"].contains(scheme) {
                Platform.open(url)
            }
        }
    }
}

/// Every open terminal, kept alive so switching sessions is instant.
@MainActor
@Observable
final class TerminalRegistry {
    private(set) var terminals: [String: TerminalSession] = [:]
    @ObservationIgnored private var backgroundedAt: Date?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        #if os(iOS)
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.backgroundedAt = .now }
        })
        #endif
    }
    @ObservationIgnored private var order: [String] = []
    private let maxOpen = 8

    var showKeyBar = false {
        didSet { for t in terminals.values { t.setKeyBarVisible(showKeyBar) } }
    }

    /// The session's terminal, opening a new one when the open one attached to an earlier
    /// session by the same name, which was closed since.
    func terminal(for session: TmuxSession, host: Host, fontSize: CGFloat) -> TerminalSession {
        if let t = terminals[session.id], t.attaches(to: session) {
            touch(session.id)
            return t
        }
        let t = open(id: session.id, host: host, name: session.name, command: TmuxCommand(session).attach, fontSize: fontSize)
        t.created = session.created
        return t
    }

    /// Attaches to the named session, or creates it and types `run` into its shell so the
    /// shell's rc files set the PATH and quitting leaves a prompt.
    func newSession(name: String, directory: String?, run: String? = nil, createFolder: Bool = false,
                    host: Host, fontSize: CGFloat) -> (TerminalSession, String) {
        let id = TmuxSession.id(host: host.name, socket: nil, name: name)
        if let t = terminals[id], t.state != .ended(nil) { return (t, id) }
        terminals.removeValue(forKey: id)?.stop()
        let cmd = TmuxCommand.newSession(name: name, directory: directory, run: run, createFolder: createFolder)
        let attach = TmuxCommand.attach(name: name)
        return (open(id: id, host: host, name: name, command: cmd, reconnectCommand: attach, fontSize: fontSize), id)
    }

    /// Opens a login shell outside tmux in the shell's folder, making it first with `createFolder`
    /// (the New Session sheet says it will), else in the home folder.
    func newShell(_ shell: AppShell, createFolder: Bool = false, host: Host, fontSize: CGFloat) -> TerminalSession {
        if let t = terminals[shell.id] { return t }
        var cd = ""
        if !shell.folder.isEmpty, shell.folder != "~" {
            cd = (createFolder ? "mkdir -p \(shellPath(shell.folder)); " : "") + "cd \(shellPath(shell.folder)) 2>/dev/null; "
        }
        let command = cd + "exec \"${SHELL:-/bin/sh}\" -l"
        return open(id: shell.id, host: host, name: shell.name, command: command, isShell: true, fontSize: fontSize)
    }

    /// Closes the least recently used tmux terminals past `maxOpen`; they reattach when shown again.
    /// Shells stay, since closing one ends it.
    private func open(id: String, host: Host, name: String, command: String, reconnectCommand: String? = nil, isShell: Bool = false, fontSize: CGFloat) -> TerminalSession {
        terminals.removeValue(forKey: id)?.stop()
        let t = TerminalSession(id: id, host: host, sessionName: name, command: command, reconnectCommand: reconnectCommand, isShell: isShell, fontSize: fontSize)
        t.setKeyBarVisible(showKeyBar)
        terminals[id] = t
        touch(id)
        while let oldest = order.first(where: { terminals[$0]?.isShell != true }),
              order.filter({ terminals[$0]?.isShell != true }).count > maxOpen {
            order.removeAll { $0 == oldest }
            terminals.removeValue(forKey: oldest)?.stop()
        }
        return t
    }

    func existing(_ id: String) -> TerminalSession? { terminals[id] }

    func close(_ id: String) {
        terminals.removeValue(forKey: id)?.stop()
        order.removeAll { $0 == id }
    }

    /// Marks visible terminals stale after 20s away, since iOS suspends sockets and a dead
    /// connection looks open until used. Off-screen terminals stay suspended until viewed so
    /// foregrounding never reconnects hidden PTYs or drains sshd's channel budget.
    func resumeAll() {
        let away = backgroundedAt.map { Date.now.timeIntervalSince($0) } ?? 0
        backgroundedAt = nil
        for t in terminals.values {
            if t.view.window != nil {
                DispatchQueue.main.async { t.applyColors() }
                if away > 20, case .live = t.state { t.stale = true }
                t.refreshIfStale()
                t.resumeIfNeeded()
                t.claimSize()
            } else {
                t.markSuspendedIfOffscreen()
            }
        }
    }

    private func touch(_ id: String) {
        order.removeAll { $0 == id }
        order.append(id)
    }
}
