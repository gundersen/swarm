import os
import Foundation
import Observation
import Citadel
import NIOCore
import NIOSSH

/// Citadel predates Sendable checking, but a client is shared across actors by design: the
/// pool hands it to scans, terminals and file reads at once. Its work goes through its NIO
/// channel, which is thread-safe. Its own mutable state is set before it's shared or is a
/// single flag: `session` changes only on Citadel's reconnect, which Swarm never turns on
/// (`HostConnection` reconnects with a new client instead), and `onDisconnect` is set once, in
/// `HostConnection.adopt`.
extension SSHClient: @retroactive @unchecked Sendable {}

/// A chunk of a command's output: its only payload is a `ByteBuffer`, which is Sendable, so
/// the streams of these that `ConnectionPool.follow` returns can cross actors.
extension ExecCommandOutput: @retroactive @unchecked Sendable {}

/// A terminal's output and input. The output wraps a stream of `ExecCommandOutput`, and the
/// writer holds only its NIO `Channel`, which is Sendable.
extension TTYOutput: @retroactive @unchecked Sendable {}
extension TTYStdinWriter: @retroactive @unchecked Sendable {}

/// One host's SSH connection: the client, its SFTP channel, the backoff between failed
/// connects, and one status for the UI. Citadel keeps a single disconnect handler per client,
/// and this is the only place that sets it.
actor HostConnection {
    enum Status: Sendable, Equatable {
        /// Not connected yet, or closed on purpose.
        case idle
        case connecting
        case live
        /// Lost, or the last connect failed.
        case dead
    }

    let name: String
    private(set) var status: Status = .idle
    private var client: SSHClient?
    private var pending: Task<SSHClient, Error>?
    /// Command slots and long-lived channels on this host, across reconnects.
    nonisolated let budget = ChannelBudget()
    /// The SFTP channel, with the connection it runs on. It holds a slot while open.
    private var sftpChannel: (client: ObjectIdentifier, sftp: SFTPClient)? {
        didSet { sftpHold = sftpChannel == nil ? nil : (sftpHold ?? ChannelHold(budget)) }
    }
    private var sftpHold: ChannelHold?
    private var sftpPending: Task<SFTPClient, Error>?
    /// Failed connects in a row, and the last one's error and time, for the backoff.
    private var failures = 0
    private var lastFailure: (at: ContinuousClock.Instant, error: Error)?
    private var statusVersion = 0
    private var keepalive: Task<Void, Never>?
    private var checking: Task<Bool, Never>?
    /// Counts drops and closes, so a connect that finishes after one doesn't come back to life.
    private var epoch = 0

    init(name: String) { self.name = name }

    /// How long after a failed connect the next one waits, by failures in a row. The first retry
    /// goes at once, since `run` retries once on a fresh connection.
    private static let backoff: [Double] = [0, 0, 1, 3, 10]

    /// The live client, connecting if needed. The handshake gets its own timeout since TCP's
    /// doesn't cover it. During the backoff after failed connects this throws the last error at
    /// once, so a host that's down isn't dialed by every scan and file request.
    func client(for host: Host, credential: (@Sendable () async -> KeyStore.Credential?)?) async throws -> SSHClient {
        if let c = client, c.isConnected { return c }
        if client != nil { lost() }
        if let task = pending { return try await task.value }
        if let last = lastFailure,
           ContinuousClock.now - last.at < .seconds(Self.backoff[min(failures, Self.backoff.count - 1)]) {
            throw last.error
        }

        let validator = TrustOnFirstUse(hostName: host.name)
        let task = Task<SSHClient, Error> {
            var keys: [NIOSSHPrivateKey] = []
            do { keys.append(try DeviceKey.privateKey()) } catch {
                Logger.ssh.error("device key: \(String(describing: error), privacy: .public)")
            }
            if let old = await credential?(), let key = try? old.privateKey() { keys.append(key) }
            let offers = KeyOffers(user: host.user, keys: keys)
            var settings = SSHClientSettings(
                host: host.address,
                port: host.port,
                authenticationMethod: { .custom(offers) },
                hostKeyValidator: .custom(validator)
            )
            settings.connectTimeout = .seconds(6)
            return try await withTimeout(ConnectionPool.Timeouts.connect, late: { client in Task { try? await client.close() } }) { [settings] in
                try await SSHClient.connect(to: settings)
            }
        }
        pending = task
        setStatus(.connecting)
        let started = epoch
        defer { if pending == task { pending = nil } }
        do {
            let client = try await task.value
            guard epoch == started else {
                Task { try? await client.close() }
                throw CancellationError()
            }
            adopt(client)
            return client
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let mapped = SwarmError.from(error, host: host)
            failures += 1
            lastFailure = (.now, mapped)
            setStatus(.dead)
            throw mapped
        }
    }

    /// The disconnect handler holds only the client's identity, since Citadel keeps that closure
    /// on the client and would otherwise never free it.
    private func adopt(_ client: SSHClient) {
        self.client = client
        failures = 0
        lastFailure = nil
        let id = ObjectIdentifier(client)
        client.onDisconnect { [weak self] in
            Task { await self?.disconnected(id) }
        }
        setStatus(.live)
        startKeepalive(client)
    }

    private func disconnected(_ id: ObjectIdentifier) { lost(id) }

    /// Forgets a connection that died on its own and closes what's left of it.
    private func lost() {
        guard let c = client else { return }
        Logger.ssh.notice("\(self.name, privacy: .public): connection lost")
        forget()
        setStatus(.dead)
        Task { try? await c.close() }
    }

    private func forget() {
        client = nil
        sftpChannel = nil
        keepalive?.cancel()
        keepalive = nil
    }

    /// Lets the next connect go at once, such as when the app comes back to the foreground
    /// and the network may have changed.
    func resetBackoff() {
        failures = 0
        lastFailure = nil
    }

    /// Moves to a new connection when the host refuses channels on `id`, unless that's done
    /// already. sshd counts a channel the app closed until the command on it ends, so commands
    /// that hang on the host fill its sessions on this connection for good, while it still
    /// answers pings; a new connection starts with none.
    func replace(_ id: ObjectIdentifier) {
        guard let c = client, ObjectIdentifier(c) == id else { return }
        Logger.ssh.notice("\(self.name, privacy: .public): host refuses channels, connecting again")
        forget()
        setStatus(.idle)
        Task { try? await c.close() }
    }

    /// Closes the connection without waiting for it.
    func drop() {
        let c = client
        forget()
        setStatus(.idle)
        if let c { Task { try? await c.close() } }
    }

    /// Closes the SFTP channel and then the connection, and returns once both are closed, so the
    /// host gets a close for each instead of a connection that just goes quiet.
    func close() async {
        let c = client, sftp = sftpChannel?.sftp
        abandonConnect()
        forget()
        setStatus(.idle)
        // The SFTP close waits for the host's reply, which a dead connection never sends.
        if let sftp { _ = try? await withTimeout(1) { try await sftp.close() } }
        if let c { try? await c.close() }
    }

    /// Gives up on a connect in flight, so a close before suspension leaves nothing open.
    private func abandonConnect() {
        epoch += 1
        pending?.cancel()
        pending = nil
    }

    // MARK: - Keepalive

    /// The connection must answer every 20 seconds, within 8, and two misses in a row drop it.
    /// A socket that died while the Mac slept, the app was suspended or the network changed
    /// otherwise looks open until the next command times out.
    enum Keepalive {
        static let interval: Double = 20
        static let timeout: Double = 8
        static let misses = 2
        /// A check on demand, such as after a timeout, gets one try.
        static let checkTimeout: Double = 5
    }

    private func startKeepalive(_ client: SSHClient) {
        keepalive?.cancel()
        let id = ObjectIdentifier(client)
        keepalive = Task { [weak self] in
            var missed = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Keepalive.interval))
                guard !Task.isCancelled else { return }
                let alive = await Self.answers(client, within: Keepalive.timeout)
                guard !Task.isCancelled else { return }
                missed = alive ? 0 : missed + 1
                if missed >= Keepalive.misses || !client.isConnected {
                    await self?.lost(id)
                    return
                }
            }
        }
    }

    /// Checks the connection now and drops it if it doesn't answer, such as after a command
    /// timed out or the app came back. Checks that overlap share one.
    func verify() async {
        guard let c = client else { return }
        if let checking {
            _ = await checking.value
            return
        }
        let id = ObjectIdentifier(c)
        let task = Task { await Self.answers(c, within: Keepalive.checkTimeout) }
        checking = task
        let alive = await task.value
        checking = nil
        if !alive { lost(id) }
    }

    private func lost(_ id: ObjectIdentifier) {
        guard let c = client, ObjectIdentifier(c) == id else { return }
        lost()
    }

    private static func answers(_ client: SSHClient, within seconds: Double) async -> Bool {
        guard client.isConnected else { return false }
        do {
            try await withTimeout(seconds) { try await client.ping() }
            return true
        } catch {
            return false
        }
    }

    // MARK: - SFTP

    /// The SFTP channel, opened once per connection and shared by every file request.
    /// A channel per request left some open on the host when many opened at once, such as a
    /// README's images, until the host refused more channels and the rest failed.
    func sftp(on client: SSHClient) async throws -> SFTPClient {
        let id = ObjectIdentifier(client)
        if let open = sftpChannel, open.client == id, open.sftp.isActive { return open.sftp }
        if let task = sftpPending { return try await task.value }
        let task = Task { try await withTimeout(ConnectionPool.Timeouts.connect, late: { sftp in Task { try? await sftp.close() } }) { try await client.openSFTP() } }
        sftpPending = task
        defer { sftpPending = nil }
        let sftp = try await task.value
        if let old = sftpChannel?.sftp { Task { try? await old.close() } }
        sftpChannel = (id, sftp)
        return sftp
    }

    /// Closes the SFTP channel after it failed, so the next request opens a new one.
    func resetSFTP() {
        if let open = sftpChannel {
            sftpChannel = nil
            Task { try? await open.sftp.close() }
        }
    }

    // MARK: - Status

    private func setStatus(_ new: Status) {
        guard new != status else { return }
        status = new
        statusVersion += 1
        let name = name, version = statusVersion
        Task { @MainActor in ConnectionStatus.shared.update(name, to: new, version: version) }
    }
}

/// Each host's connection status, on the main actor for views. Nothing shows it yet.
@MainActor @Observable
final class ConnectionStatus {
    static let shared = ConnectionStatus()

    private(set) var hosts: [String: HostConnection.Status] = [:]
    /// Updates hop here in tasks, which can arrive out of order; the version keeps the newest.
    @ObservationIgnored private var versions: [String: Int] = [:]

    func status(of host: String) -> HostConnection.Status { hosts[host] ?? .idle }

    fileprivate func update(_ host: String, to status: HostConnection.Status, version: Int) {
        guard version > versions[host, default: 0] else { return }
        versions[host] = version
        hosts[host] = status
    }
}
