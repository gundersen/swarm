import os
import Foundation
import Citadel
import NIOCore
import NIOSSH

/// One live SSH connection per host, shared by scans, terminals and file access,
/// so each use costs a channel rather than a handshake. Each host's `HostConnection`
/// owns its connection; this keeps them by host name.
actor ConnectionPool {
    static let shared = ConnectionPool()

    enum Timeouts {
        static let connect: Double = 12
    }

    private var connections: [String: HostConnection] = [:]
    private var credential: (@Sendable () async -> KeyStore.Credential?)?

    func configure(credential: @escaping @Sendable () async -> KeyStore.Credential?) { self.credential = credential }

    /// The host's connection, made on first use and kept for the app's life.
    func connection(for host: Host) -> HostConnection {
        if let c = connections[host.name] { return c }
        let c = HostConnection(name: host.name)
        connections[host.name] = c
        return c
    }

    /// The host's pooled client, connecting if needed.
    func client(for host: Host) async throws -> SSHClient {
        #if DEBUG
        if DemoMode.isOn { throw SwarmError.unreachable(host.name) }
        #endif
        return try await connection(for: host).client(for: host, credential: credential)
    }

    /// The host's connection status. `ConnectionStatus.shared` has the same for views.
    func status(of host: Host) async -> HostConnection.Status {
        guard let c = connections[host.name] else { return .idle }
        return await c.status
    }

    /// Runs a command under its own policy and returns its parsed output. A failure maps to a
    /// `SwarmError`. A timeout closes only the command's own channel: dropping the connection for
    /// one slow command used to end the host's scans, terminals, files and chat with it.
    /// Nonisolated, so the parse runs on neither the pool nor the caller's actor.
    nonisolated func run<Output>(_ command: RemoteCommand<Output>, on host: Host) async throws -> Output {
        let out = try await output(of: command.shellLine, on: host, timeout: command.timeout, retry: command.retry)
        return command.parse(out)
    }

    /// Runs a line, and once more on a fresh connection when the policy allows: always when it
    /// never reached the host, and for a read also when the connection died under it.
    private func output(of line: String, on host: Host, timeout: Double, retry: RemoteRetry) async throws -> String {
        do {
            return try await runOnce(line, on: host, timeout: timeout)
        } catch let error where Self.neverStarted(error) || (retry == .idempotent && error is SSHClient.ChannelClosed) {
            // A host out of sessions refused the channel on a connection that's fine, so the
            // retry waits a moment. Otherwise the connection may be dead: a check drops it only
            // if so, since dropping outright also closed the fresh connection another failed
            // command had just retried on.
            if Self.refused(error) {
                try await Task.sleep(for: .milliseconds(500))
            } else if !(error is NotStarted) {
                await connection(for: host).verify()
            }
            do {
                return try await runOnce(line, on: host, timeout: timeout)
            } catch let again as Refused {
                // Refused twice: the host still counts channels closed here whose commands hang,
                // and only a new connection starts without them.
                await connection(for: host).replace(again.client)
                do {
                    return try await runOnce(line, on: host, timeout: timeout)
                } catch {
                    throw mapped(error, host: host)
                }
            } catch {
                throw mapped(error, host: host)
            }
        } catch {
            throw mapped(error, host: host)
        }
    }

    /// A failure as the app shows it. A timeout means slow or gone: a check tells which, and
    /// drops the connection only if it's gone.
    private func mapped(_ error: Error, host: Host) -> SwarmError {
        switch error {
        case let failed as SSHClient.CommandFailed: return .commandFailed(code: failed.exitCode)
        case is TimeoutError:
            checkSoon(host)
            return .unreachable(host.name)
        default: return SwarmError.from(error, host: host)
        }
    }

    /// Starts a script that keeps printing and returns its output as it comes. Stopping the
    /// read closes the channel. With a `silence`, the stream fails once nothing has come for
    /// that long, after a check that drops the connection if it no longer answers.
    func follow(_ stream: RemoteStream, on host: Host) async throws -> AsyncThrowingStream<ExecCommandOutput, Error> {
        let connection = connection(for: host)
        let client = try await client(for: host)
        let hold = ChannelHold(connection.budget)
        let output: AsyncThrowingStream<ExecCommandOutput, Error>
        do {
            output = try await client.executeFollowingCommand(RemoteBody.script(stream.script).shellLine)
        } catch {
            hold.release()
            // The stream tries again on its own, on a new connection if the host refuses this one.
            if Self.refused(error) { await connection.replace(ObjectIdentifier(client)) }
            throw SwarmError.from(error, host: host)
        }
        let silence = stream.silence
        return AsyncThrowingStream { continuation in
            let heard = LastHeard()
            let relay = Task {
                do {
                    for try await chunk in output {
                        heard.now()
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            let watchdog = silence.map { limit in
                Task {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(min(limit / 5, 15)))
                        guard !Task.isCancelled, heard.seconds > limit else { continue }
                        Logger.ssh.notice("\(host.name, privacy: .public): nothing followed for \(Int(limit))s")
                        await connection.verify()
                        continuation.finish(throwing: SwarmError.unreachable(host.name))
                        return
                    }
                }
            }
            continuation.onTermination = { _ in
                relay.cancel()
                watchdog?.cancel()
                hold.release()
            }
        }
    }

    /// A slot in the host's channel budget for a long-lived channel opened on its client, such as
    /// a terminal or a forwarded port. Release it when the channel closes.
    func holdChannel(on host: Host) -> ChannelHold {
        ChannelHold(connection(for: host).budget)
    }

    /// Waiting for a channel slot counts toward the command's timeout, so a caller waits no
    /// longer than it asked to.
    private func runOnce(_ command: String, on host: Host, timeout: Double) async throws -> String {
        let client: SSHClient
        do {
            client = try await self.client(for: host)
        } catch {
            throw NotStarted(underlying: error)
        }
        let budget = connection(for: host).budget
        let start = ContinuousClock.now
        if !budget.tryAcquire() {
            try await withTimeout(timeout, late: { _ in budget.release() }) { try await budget.acquire() }
        }
        defer { budget.release() }
        let waited = Double((ContinuousClock.now - start).components.seconds)
        let buffer: ByteBuffer
        do {
            buffer = try await withTimeout(max(1, timeout - waited)) { try await client.executeCommand(command) }
        } catch where Self.refused(error) {
            throw Refused(client: ObjectIdentifier(client), underlying: error)
        }
        return Self.droppingExitCodes(String(buffer: buffer))
    }

    /// Drops a trailing line of terminal-reset escape codes that some shells print on exit,
    /// even without a terminal, so it isn't read as output.
    static func droppingExitCodes(_ out: String) -> String {
        let pattern = #"(?:\x1B(?:\[[?<>=]?[0-9;]*[A-Za-z~]|[=>]))+\s*$"#
        guard let range = out.range(of: pattern, options: .regularExpression),
              range.lowerBound == out.startIndex || out[out.index(before: range.lowerBound)] == "\n" else { return out }
        return String(out[..<range.lowerBound])
    }

    /// Failures that mean the command was never sent to the host.
    private static func neverStarted(_ error: Error) -> Bool {
        if error is NotStarted { return true }
        if let e = error as? CitadelError, case .channelCreationFailed = e { return true }
        if let e = error as? SSHClientError, case .channelCreationFailed = e { return true }
        return refused(error)
    }

    private static func refused(_ error: Error) -> Bool {
        error is Refused || (error as? NIOSSHError)?.type == .channelSetupRejected
    }

    /// The host's one SFTP channel, shared by every file request.
    func sftp(for host: Host) async throws -> SFTPClient {
        let client = try await client(for: host)
        do {
            return try await connection(for: host).sftp(on: client)
        } catch is TimeoutError {
            checkSoon(host)
            throw SwarmError.unreachable(host.name)
        }
    }

    /// Checks the host's connection answers and drops it if not. Cheap, and needs no channel.
    func verify(_ host: Host) async {
        await connections[host.name]?.verify()
    }

    /// Checks every connection at once, such as when the app comes back and any of them
    /// may have died while it was away.
    func verifyAll() async {
        await withTaskGroup(of: Void.self) { group in
            for c in connections.values { group.addTask { await c.verify() } }
        }
    }

    private func checkSoon(_ host: Host) {
        guard let c = connections[host.name] else { return }
        Task { await c.verify() }
    }

    /// Closes a host's SFTP channel after it failed, so the next request opens a new one.
    func resetSFTP(_ host: Host) async {
        await connections[host.name]?.resetSFTP()
    }

    func drop(_ host: Host) async {
        await connections[host.name]?.drop()
    }

    func dropAll() async {
        for c in connections.values { await c.drop() }
    }

    /// Closes every connection and returns once they're closed, such as before iOS suspends the app.
    func closeAll() async {
        await withTaskGroup(of: Void.self) { group in
            for c in connections.values { group.addTask { await c.close() } }
        }
    }

    /// Lets every host connect again at once, without waiting out a backoff.
    func resetBackoff() async {
        for c in connections.values { await c.resetBackoff() }
    }
}

enum SwarmError: LocalizedError {
    case unreachable(String)
    case hostKeyChanged(String)
    case authFailed(String)
    case commandFailed(code: Int)
    case other(String)

    var errorDescription: String? {
        switch self {
        case .unreachable(let h): "Can't reach \(h). Is Tailscale on?"
        case .hostKeyChanged(let h): "\(h)'s host key changed since the first connection. Forget it in Settings if that's expected."
        case .authFailed(let h): "\(h) doesn't know this device yet. Allow it from a device that has access."
        case .commandFailed(let code): "The command failed with exit code \(code)."
        case .other(let s): s
        }
    }

    /// A short label for the host header in the session list.
    var shortLabel: String {
        switch self {
        case .unreachable: "offline"
        case .hostKeyChanged: "host key changed"
        case .authFailed: "key refused"
        case .commandFailed: "error"
        case .other: "error"
        }
    }

    /// Maps a connection error to a user-facing one, logging unknown errors before calling them unreachable.
    static func from(_ error: Error, host: Host) -> SwarmError {
        if let e = error as? SwarmError { return e }
        if let e = error as? NotStarted { return from(e.underlying, host: host) }
        if let e = error as? Refused { return from(e.underlying, host: host) }
        if error is TimeoutError || error is SSHClient.ChannelClosed { return .unreachable(host.name) }
        if error is InvalidHostKey || error is HostKeyMismatch { return .hostKeyChanged(host.name) }
        // Citadel fails a command that printed anything on stderr, whatever its exit status.
        if error is TTYSTDError { return .other("The command printed an error.") }
        if isAuthFailure(error) { return .authFailed(host.name) }
        if let e = error as? KeyStore.KeyError { return .other(e.localizedDescription) }
        let text = String(describing: error)
        Logger.ssh.error("\(host.name, privacy: .public): \(text, privacy: .public)")
        return .unreachable(host.name)
    }

    /// Citadel errors that mean the host refused the key.
    private static func isAuthFailure(_ error: Error) -> Bool {
        if error is AuthenticationFailed { return true }
        if let e = error as? SSHClientError {
            switch e {
            case .allAuthenticationOptionsFailed, .unsupportedPasswordAuthentication,
                 .unsupportedPrivateKeyAuthentication, .unsupportedHostBasedAuthentication: return true
            default: return false
            }
        }
        if let e = error as? CitadelError, case .unauthorized = e { return true }
        return false
    }
}

/// When a followed stream last printed.
private final class LastHeard: @unchecked Sendable {
    private let lock = NSLock()
    private var last = ContinuousClock.now

    func now() {
        lock.lock(); defer { lock.unlock() }
        last = .now
    }

    var seconds: Double {
        lock.lock(); defer { lock.unlock() }
        return Double((ContinuousClock.now - last).components.seconds)
    }
}

struct HostKeyMismatch: Error {}
struct TimeoutError: Error {}
/// Wraps a failure from before a command was sent, so `run` knows a retry is safe.
private struct NotStarted: Error { let underlying: Error }
/// The host refused a command's channel on the connection `client`, so the command never ran.
private struct Refused: Error { let client: ObjectIdentifier; let underlying: Error }

/// Runs `operation`, cancelling it and throwing `TimeoutError` after `seconds`. Returns on time
/// even when the operation ignores cancellation. A result that comes after the caller has gone
/// goes to `late`, to close what it opened, such as a connection or a channel.
func withTimeout<T: Sendable>(_ seconds: Double, late: (@Sendable (T) -> Void)? = nil,
                              _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    let race = TimeoutRace<T>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            race.start(continuation,
                       work: Task {
                           // Cancelled before it began: nothing is sent, such as keys to a pane.
                           guard !race.isOver else { return }
                           let result = await outcome(of: operation)
                           if !race.finish(with: result), case .success(let value) = result { late?(value) }
                       },
                       clock: Task {
                           try? await Task.sleep(for: .seconds(seconds))
                           if race.finish(with: .failure(TimeoutError())) {
                               Logger.ssh.notice("timed out after \(seconds)s")
                           }
                       })
        }
    } onCancel: {
        race.finish(with: .failure(CancellationError()))
    }
}

/// The first of a command, its clock, or a cancel resumes the caller, at once: a task group
/// waits for every child, so a command that ignores cancellation held its timeout forever.
/// The work still running when the race ends is cancelled and left to finish on its own.
private final class TimeoutRace<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var early: Result<T, Error>?
    private var tasks: [Task<Void, Never>] = []

    func start(_ continuation: CheckedContinuation<T, Error>, work: Task<Void, Never>, clock: Task<Void, Never>) {
        lock.lock()
        if let early {
            lock.unlock()
            work.cancel(); clock.cancel()
            continuation.resume(with: early)
            return
        }
        self.continuation = continuation
        tasks = [work, clock]
        lock.unlock()
    }

    var isOver: Bool {
        lock.lock(); defer { lock.unlock() }
        return early != nil
    }

    /// Resumes the caller with `result` if nothing has yet. True when this call ended the race.
    @discardableResult
    func finish(with result: Result<T, Error>) -> Bool {
        lock.lock()
        guard early == nil else { lock.unlock(); return false }
        early = result
        let continuation = self.continuation, tasks = self.tasks
        self.continuation = nil
        self.tasks = []
        lock.unlock()
        for t in tasks { t.cancel() }
        continuation?.resume(with: result)
        return true
    }
}

private func outcome<T>(of body: () async throws -> T) async -> Result<T, Error> {
    do { return .success(try await body()) } catch { return .failure(error) }
}

/// Offers this device's key, then the old shared key while one is left, one per attempt.
final class KeyOffers: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let user: String
    private var keys: [NIOSSHPrivateKey]

    init(user: String, keys: [NIOSSHPrivateKey]) {
        self.user = user
        self.keys = keys
    }

    func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods,
                                nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
        guard availableMethods.contains(.publicKey), !keys.isEmpty else {
            nextChallengePromise.fail(SSHClientError.allAuthenticationOptionsFailed)
            return
        }
        let key = keys.removeFirst()
        nextChallengePromise.succeed(NIOSSHUserAuthenticationOffer(username: user, serviceName: "", offer: .privateKey(.init(privateKey: key))))
    }
}

/// Trusts each host's key on first sight and refuses a different one afterward, like known_hosts.
struct TrustOnFirstUse: NIOSSHClientServerAuthenticationDelegate, Sendable {
    let hostName: String

    static func key(for host: String) -> String { DefaultsKey.hostKey(host: host) }

    /// Host keys saved into the build by scripts/keys.sh pin, `name type base64` per line:
    /// a pinned host is only trusted with one of its own keys, from the first connection on.
    static let pinned: [String: Set<String>] = {
        guard let url = Bundle.main.url(forResource: "HostKeys", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var keys: [String: Set<String>] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count >= 3 else { continue }
            keys[String(parts[0]), default: []].insert("\(parts[1]) \(parts[2])")
        }
        return keys
    }()

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let presented = String(openSSHPublicKey: hostKey)
        if let pinned = Self.pinned[hostName] {
            if pinned.contains(presented) { validationCompletePromise.succeed(()) } else { validationCompletePromise.fail(HostKeyMismatch()) }
            return
        }
        let defaults = UserDefaults.standard
        if let known = defaults.string(forKey: Self.key(for: hostName)) {
            if known == presented {
                validationCompletePromise.succeed(())
            } else {
                validationCompletePromise.fail(HostKeyMismatch())
            }
        } else {
            defaults.set(presented, forKey: Self.key(for: hostName))
            validationCompletePromise.succeed(())
        }
    }

    static func forget(_ host: String) {
        UserDefaults.standard.removeObject(forKey: key(for: host))
    }

    /// Moves a host's remembered key to its new name, replacing any key stored there.
    static func move(from old: String, to new: String) {
        let defaults = UserDefaults.standard
        let known = defaults.string(forKey: key(for: old))
        defaults.removeObject(forKey: key(for: old))
        if let known { defaults.set(known, forKey: key(for: new)) } else { defaults.removeObject(forKey: key(for: new)) }
    }
}
