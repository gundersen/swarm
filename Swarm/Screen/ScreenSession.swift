import Foundation
import CoreGraphics
import Network
import Observation
import os
import RoyalVNCKit

/// RoyalVNCKit predates Sendable checking. These cross from its connection's thread to the
/// main actor: a state holds only `let`s, an authentication type is a plain enum, and a
/// framebuffer is shared by design, its pixels written by the connection and copied out by
/// the canvas, as RoyalVNCKit's own views do.
extension VNCConnection.ConnectionState: @retroactive @unchecked Sendable {}
extension VNCAuthenticationType: @retroactive @unchecked Sendable {}
extension VNCFramebuffer: @retroactive @unchecked Sendable {}

/// What draws the screen, called on the connection's own thread so pixels bypass SwiftUI.
protocol ScreenSink: AnyObject {
    func screenChanged()
    func cursorChanged(_ cursor: VNCCursor)
}

/// A host's Screen Sharing over a forward to its port 5900 through SSH, so Screen Sharing
/// never has to be open to the network. The password is kept in iCloud Keychain.
@Observable @MainActor
final class ScreenSession {
    enum Phase: Equatable {
        case connecting
        case signIn
        case live
        case ended(String?)
    }

    let host: Host
    private(set) var phase: Phase = .connecting
    private(set) var signInFailed = false
    private(set) var size: CGSize = .zero
    /// Changes whenever the framebuffer is replaced.
    private(set) var generation = 0

    @ObservationIgnored private(set) var connection: VNCConnection?
    @ObservationIgnored private(set) var framebuffer: VNCFramebuffer?
    @ObservationIgnored private var forward: PortForward?
    @ObservationIgnored private var bridge: Bridge?
    @ObservationIgnored private var answer: ((VNCCredential?) -> Void)?
    /// The clipboard, shared both ways while the screen is live.
    @ObservationIgnored private lazy var clipboard = ClipboardSync(host: host)
    /// The pointer in screen pixels.
    @ObservationIgnored var pointer: CGPoint = .zero
    @ObservationIgnored weak var sink: ScreenSink? {
        didSet { bridge?.sink = sink }
    }

    init(host: Host) {
        self.host = host
        _ = Self.networkMonitor
    }

    /// For a view that takes over as the connection's delegate, as the Mac's framebuffer view does.
    var delegate: VNCConnectionDelegate? { bridge }

    /// Takes the connection's events back once that view is gone.
    func reclaimDelegate() { connection?.delegate = bridge }

    var username: String {
        get { UserDefaults.standard.string(forKey: DefaultsKey.screenUser(host: host.name)) ?? host.user }
        set { UserDefaults.standard.set(newValue, forKey: DefaultsKey.screenUser(host: host.name)) }
    }

    /// Closed while the app is in the background, to save battery.
    @ObservationIgnored private var suspended = false

    /// Connection step timings, logged to find what's slow.
    @ObservationIgnored private var began = Date.now
    @ObservationIgnored private var steps: [String] = []
    @ObservationIgnored private var waitedForYou: TimeInterval = 0
    @ObservationIgnored private var askedAt: Date?

    fileprivate func mark(_ step: String) {
        let t = Date.now.timeIntervalSince(began) - waitedForYou
        steps.append("\(step) \(String(format: "%.2f", t))s")
        let line = "\(host.name): " + steps.joined(separator: ", ")
        Logger.screen.info("\(line, privacy: .public)")
    }

    /// Asked to connect at least once; a view connects it only the first time.
    @ObservationIgnored private(set) var started = false

    /// - Parameter quietly: keep showing the last picture until the new one arrives.
    func connect(quietly: Bool = false) {
        started = true
        disconnect()
        if !quietly { phase = .connecting }
        began = .now
        steps = []
        waitedForYou = 0
        let attempt = connectAttempt
        Task {
            do {
                let forward = try await PortForward.open(to: Self.remotePort, on: host)
                guard attempt == connectAttempt else { forward.close(); return }
                self.forward = forward
                mark("tunnel")
                start(port: forward.port)
            } catch {
                guard attempt == connectAttempt else { return }
                phase = .ended(SwarmError.from(error, host: host).errorDescription)
            }
        }
    }

    /// Bumped by every disconnect, so a connect still opening its tunnel knows it's stale.
    @ObservationIgnored private var connectAttempt = 0

    /// Screen Sharing's port, overridable in debug builds for a test server.
    private static var remotePort: Int {
        #if DEBUG
        if let p = DebugFlag.screenPort.value.flatMap(Int.init) { return p }
        #endif
        return 5900
    }

    func disconnect() {
        connectAttempt += 1
        clipboard.stop()
        answer?(nil)
        answer = nil
        connection?.delegate = nil
        connection?.disconnect()
        connection = nil
        framebuffer = nil
        bridge = nil
        forward?.close()
        forward = nil
    }

    /// Closes the connection in the background so nothing is decoded; the last picture stays up.
    func suspend() {
        guard phase == .live || phase == .connecting else { return }
        suspended = true
        disconnect()
    }

    /// Reconnects behind the frozen picture.
    func resume() {
        guard suspended else { return }
        suspended = false
        connect(quietly: phase == .live)
    }

    /// Answers the pending sign-in; time spent typing isn't counted as connecting.
    func signIn(user: String, password: String) {
        if let askedAt { waitedForYou += Date.now.timeIntervalSince(askedAt) }
        askedAt = nil
        username = user
        Self.savePassword(password, for: host.name)
        signInFailed = false
        phase = .connecting
        let reply = answer
        answer = nil
        reply?(VNCUsernamePasswordCredential(username: user, password: password))
    }

    /// Zlib first, or ZRLE on metered networks: the only two macOS offers, Zlib being faster
    /// (0.7s vs 1.2s for 1080p) and ZRLE a fifth smaller.
    private static var encodings: [VNCFrameEncodingType] {
        networkMonitor.currentPath.isExpensive ? [.zrle, .zlib] : [.zlib, .zrle]
    }

    private static let networkMonitor: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.start(queue: .global(qos: .utility))
        return monitor
    }()

    /// RoyalVNC's own clipboard sharing is off: macOS Screen Sharing doesn't take part in it,
    /// so `ClipboardSync` shares the clipboard over SSH instead.
    private func start(port: Int) {
        // On the Mac, system shortcuts such as ⌘Space and ⌘Tab go to the remote Mac while its
        // screen has the keyboard. That takes Accessibility permission; without it they stay local.
        #if os(macOS)
        let display = true
        let input = VNCConnection.Settings.InputMode.forwardAllKeyboardShortcutsAndHotKeys
        #else
        let display = false
        let input = VNCConnection.Settings.InputMode.forwardKeyboardShortcutsEvenIfInUseLocally
        #endif
        let settings = VNCConnection.Settings(
            isDebugLoggingEnabled: false,
            hostname: "127.0.0.1",
            port: UInt16(port),
            isShared: true,
            isScalingEnabled: true,
            useDisplayLink: display,
            inputMode: input,
            isClipboardRedirectionEnabled: false,
            colorDepth: .depth24Bit,
            frameEncodings: Self.encodings)
        let connection = VNCConnection(settings: settings)
        let bridge = Bridge(session: self)
        bridge.sink = sink
        self.bridge = bridge
        connection.delegate = bridge
        self.connection = connection
        connection.connect()
    }

    // MARK: - From the connection

    /// A rejected sign-in forgets the saved password and asks again.
    fileprivate func stateChanged(_ state: VNCConnection.ConnectionState, of connection: ObjectIdentifier) {
        guard let current = self.connection, connection == ObjectIdentifier(current) else { return }
        switch state.status {
        case .connecting:
            if phase != .signIn && phase != .live { phase = .connecting }
        case .connected:
            mark("signed in")
            phase = .live
            clipboard.start()
        case .disconnecting:
            break
        case .disconnected:
            clipboard.stop()
            if let error = state.error as? VNCError, error.isAuthenticationError {
                Self.deletePassword(for: host.name)
                signInFailed = true
                connect()
            } else if let error = state.error {
                let shown = (error as? VNCError)?.shouldDisplayToUser ?? true
                phase = .ended(shown ? error.localizedDescription : nil)
            } else {
                phase = .ended(nil)
            }
            forward?.close()
            forward = nil
        @unknown default:
            break
        }
    }

    fileprivate func credential(for type: VNCAuthenticationType, reply: @escaping (VNCCredential?) -> Void) {
        mark("asked for password")
        if !signInFailed, let password = Self.password(for: host.name) {
            if type == .vnc {
                reply(VNCPasswordCredential(password: password))
            } else {
                reply(VNCUsernamePasswordCredential(username: username, password: password))
            }
            return
        }
        answer = reply
        askedAt = .now
        phase = .signIn
    }

    fileprivate func framebufferReplaced(_ framebuffer: VNCFramebuffer) {
        mark("screen \(Int(framebuffer.cgSize.width))x\(Int(framebuffer.cgSize.height))")
        self.framebuffer = framebuffer
        size = framebuffer.cgSize
        if pointer == .zero { pointer = CGPoint(x: size.width / 2, y: size.height / 2) }
        generation += 1
    }

    // MARK: - Input

    func move(to p: CGPoint) {
        pointer = clamp(p)
        let (x, y) = coords(pointer)
        connection?.mouseMove(x: x, y: y)
    }

    func press(_ button: VNCMouseButton, at p: CGPoint) {
        pointer = clamp(p)
        let (x, y) = coords(pointer)
        connection?.mouseButtonDown(button, x: x, y: y)
    }

    func release(_ button: VNCMouseButton, at p: CGPoint) {
        pointer = clamp(p)
        let (x, y) = coords(pointer)
        connection?.mouseButtonUp(button, x: x, y: y)
    }

    func click(_ button: VNCMouseButton = .left, at p: CGPoint, count: Int = 1) {
        move(to: p)
        for _ in 0..<count {
            press(button, at: p)
            release(button, at: p)
        }
    }

    func scroll(_ wheel: VNCMouseWheel, steps: UInt32) {
        let (x, y) = coords(pointer)
        connection?.mouseWheel(wheel, x: x, y: y, steps: steps)
    }

    func keyDown(_ key: VNCKeyCode) { connection?.keyDown(key) }
    func keyUp(_ key: VNCKeyCode) { connection?.keyUp(key) }

    /// Taps one key with modifiers held around it.
    func tap(_ key: VNCKeyCode, holding modifiers: [VNCKeyCode] = []) {
        for m in modifiers { keyDown(m) }
        keyDown(key)
        keyUp(key)
        for m in modifiers.reversed() { keyUp(m) }
    }

    /// Types text as key presses.
    func type(_ text: String, holding modifiers: [VNCKeyCode] = []) {
        for ch in text {
            if ch == "\n" || ch == "\r" {
                tap(.return, holding: modifiers)
                continue
            }
            if ch == "\t" {
                tap(.tab, holding: modifiers)
                continue
            }
            let keys = VNCKeyCode.keyCodesFrom(characters: String(ch))
            for m in modifiers { keyDown(m) }
            for k in keys { keyDown(k) }
            for k in keys.reversed() { keyUp(k) }
            for m in modifiers.reversed() { keyUp(m) }
        }
    }

    /// Types a password from a password manager, for ⌘V on the remote screen. The ⌘ of that ⌘V is
    /// down on the host, which would turn the letters into shortcuts, so it's let go there first.
    func typePassword(_ text: String) {
        for key in [VNCKeyCode.command, .rightCommand, .commandForARD, .rightCommandForARD] { keyUp(key) }
        type(text)
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), max(size.width - 1, 0)),
                y: min(max(p.y, 0), max(size.height - 1, 0)))
    }

    private func coords(_ p: CGPoint) -> (UInt16, UInt16) {
        (UInt16(max(0, min(p.x, 65535))), UInt16(max(0, min(p.y, 65535))))
    }

    // MARK: - Password

    private static let service = AppConfig.appID + ".screen"

    static func password(for host: String) -> String? {
        SyncedKeychain.read(service: service, account: host)
    }

    static func savePassword(_ password: String, for host: String) {
        SyncedKeychain.write(password, service: service, account: host)
    }

    static func deletePassword(for host: String) {
        SyncedKeychain.delete(service: service, account: host)
    }
}

/// The connection's delegate, called on RoyalVNCKit's queue: state and sign-in hop to the main actor, pixels go straight to the sink.
private final class Bridge: NSObject, VNCConnectionDelegate, @unchecked Sendable {
    weak var session: ScreenSession?
    weak var sink: ScreenSink?
    /// The area updated so far, for timing the first whole screen.
    private var covered = 0.0
    private var area = 0.0
    private var full = false

    init(session: ScreenSession) { self.session = session }

    func connection(_ connection: VNCConnection, stateDidChange connectionState: VNCConnection.ConnectionState) {
        let id = ObjectIdentifier(connection)
        Task { @MainActor [weak session] in session?.stateChanged(connectionState, of: id) }
    }

    func connection(_ connection: VNCConnection, credentialFor authenticationType: VNCAuthenticationType,
                    completion: @escaping (VNCCredential?) -> Void) {
        // RoyalVNCKit's completion resumes a continuation, which is safe from any thread.
        nonisolated(unsafe) let completion = completion
        Task { @MainActor [weak session] in
            guard let session else { completion(nil); return }
            session.credential(for: authenticationType, reply: completion)
        }
    }

    func connection(_ connection: VNCConnection, didCreateFramebuffer framebuffer: VNCFramebuffer) {
        area = Double(framebuffer.cgSize.width * framebuffer.cgSize.height)
        Task { @MainActor [weak session] in session?.framebufferReplaced(framebuffer) }
    }

    func connection(_ connection: VNCConnection, didResizeFramebuffer framebuffer: VNCFramebuffer) {
        Task { @MainActor [weak session] in session?.framebufferReplaced(framebuffer) }
    }

    func connection(_ connection: VNCConnection, didUpdateFramebuffer framebuffer: VNCFramebuffer,
                    x: UInt16, y: UInt16, width: UInt16, height: UInt16) {
        sink?.screenChanged()
        guard !full, area > 0 else { return }
        if covered == 0 { Task { @MainActor [weak session] in session?.mark("first pixels") } }
        covered += Double(width) * Double(height)
        if covered >= area * 0.999 {
            full = true
            Task { @MainActor [weak session] in session?.mark("whole screen") }
        }
    }

    func connection(_ connection: VNCConnection, didUpdateCursor cursor: VNCCursor) {
        sink?.cursorChanged(cursor)
    }
}
