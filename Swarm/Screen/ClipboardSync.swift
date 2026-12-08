import Foundation
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Shares the clipboard both ways with a host while its screen is shared: text you copy here goes
/// on the host's clipboard, and text copied on the host comes here. macOS Screen Sharing doesn't
/// pass the clipboard to other VNC clients, so it goes over SSH with `swarm clipboard`.
///
/// Only text copied while the screen is shared crosses: connecting doesn't replace either side's
/// clipboard. Text a password manager marks private never crosses, so it stays out of the host's
/// clipboard and its history: ⌘V on the remote screen types it there instead (`copiedPassword`). Each side marks what it
/// received, and text equal to the last that crossed isn't sent back, so nothing echoes.
///
/// On iPhone and iPad, iOS asks before Swarm reads what another app copied, unless Settings ›
/// Apps › Swarm › Paste from Other Apps says Allow.
@MainActor
final class ClipboardSync {
    private let host: Host
    private let pool = ConnectionPool.shared
    private var watching: Task<Void, Never>?
    private var polling: Task<Void, Never>?
    /// The text that last crossed, either way.
    private var lastText: String?
    /// The local clipboard's change count already looked at.
    private var seen = 0

    init(host: Host) {
        self.host = host
    }

    deinit {
        watching?.cancel()
        polling?.cancel()
    }

    func start() {
        guard watching == nil else { return }
        seen = LocalClipboard.changeCount
        watching = Task { [weak self] in await self?.watch() }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                self?.checkLocal()
            }
        }
    }

    func stop() {
        watching?.cancel()
        polling?.cancel()
        watching = nil
        polling = nil
    }

    /// Reading the change count is cheap and, on iOS, asks nothing.
    private static let pollInterval: Duration = .milliseconds(500)

    // MARK: - From the host

    private static let watchStream = RemoteStream(script: #""$HOME/.cache/swarm/bin/swarm" clipboard watch"#, silence: 45)

    /// Follows the host's clipboard while the screen is shared. A host without `swarm clipboard`
    /// ends the stream at once; it's tried again a minute later rather than every few seconds.
    private func watch() async {
        while !Task.isCancelled {
            let started = ContinuousClock.now
            do {
                var pending: [UInt8] = []
                for try await chunk in try await pool.follow(Self.watchStream, on: host) {
                    guard case .stdout(let buffer) = chunk else { continue }
                    pending.append(contentsOf: buffer.readableBytesView)
                    while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
                        let line = String(decoding: pending[..<end], as: UTF8.self)
                        pending.removeSubrange(...end)
                        if let text = Self.parse(Substring(line)) { received(text) }
                    }
                }
            } catch {}
            let quick = ContinuousClock.now - started < .seconds(10)
            try? await Task.sleep(for: .seconds(quick ? 60 : 3))
        }
    }

    private func received(_ text: String) {
        guard text != lastText else { return }
        lastText = text
        LocalClipboard.set(text)
        seen = LocalClipboard.changeCount
    }

    /// The same lines as `ClipboardFrame` in host/SwarmTools: `T <base64>` carries text.
    nonisolated static func parse(_ line: Substring) -> String? {
        guard line.hasPrefix("T "), let data = Data(base64Encoded: String(line.dropFirst(2))) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - To the host

    private func checkLocal() {
        let count = LocalClipboard.changeCount
        guard count != seen else { return }
        seen = count
        guard let text = LocalClipboard.shareableText(), text != lastText else { return }
        lastText = text
        let command = Self.set(text)
        let host = host
        Task { try? await ConnectionPool.shared.run(command, on: host) }
    }

    /// Puts text on the host's clipboard. Setting it twice does no harm, so it's retried.
    nonisolated static func set(_ text: String) -> RemoteCommand<Void> {
        let b64 = Data(text.utf8).base64EncodedString()
        return RemoteCommand(.line(#"printf %s \#(b64) | base64 -d | "$HOME/.cache/swarm/bin/swarm" clipboard set"#),
                             timeout: RemoteTimeout.short, retry: .idempotent)
    }

    /// Text past this isn't shared: it travels in one command line. Matches `ClipboardFrame.maxBytes`.
    nonisolated static let maxBytes = 200_000

    /// A password a password manager put on this device's clipboard. The shared clipboard never
    /// carries one, so ⌘V on the remote screen types it there instead. Nil for anything else.
    static func copiedPassword() -> String? { LocalClipboard.password() }
}

/// This device's clipboard, as the sync sees it.
@MainActor
private enum LocalClipboard {
    /// Marks text the sync put here, so it isn't sent back. Matches `ClipboardFrame.markerType`.
    static let markerType = "com.desertant.swarm.clipboard"
    /// What password managers mark a secret with (nspasteboard.org).
    static let privateTypes: Set<String> = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]

    static var changeCount: Int {
        #if os(iOS)
        UIPasteboard.general.changeCount
        #else
        NSPasteboard.general.changeCount
        #endif
    }

    /// The text to send, unless the sync put it here, it's private, or too big. The types are
    /// checked first: on iOS they ask nothing, while reading the text may.
    static func shareableText() -> String? {
        #if os(iOS)
        let pasteboard = UIPasteboard.general
        let types = Set(pasteboard.types)
        guard pasteboard.hasStrings else { return nil }
        #else
        let pasteboard = NSPasteboard.general
        let types = Set((pasteboard.types ?? []).map(\.rawValue))
        #endif
        guard !types.contains(markerType), types.isDisjoint(with: privateTypes) else { return nil }
        #if os(iOS)
        let text = pasteboard.string
        #else
        let text = pasteboard.string(forType: .string)
        #endif
        guard let text, !text.isEmpty, text.utf8.count <= ClipboardSync.maxBytes else { return nil }
        return text
    }

    /// Text marked private by a password manager, short enough to type. The types are checked
    /// first: on iOS they ask nothing, while reading the text may.
    static func password() -> String? {
        #if os(iOS)
        let pasteboard = UIPasteboard.general
        guard pasteboard.hasStrings, !Set(pasteboard.types).isDisjoint(with: privateTypes) else { return nil }
        let text = pasteboard.string
        #else
        let pasteboard = NSPasteboard.general
        guard !Set((pasteboard.types ?? []).map(\.rawValue)).isDisjoint(with: privateTypes) else { return nil }
        let text = pasteboard.string(forType: .string)
        #endif
        guard let text, !text.isEmpty, text.count <= 1024 else { return nil }
        return text
    }

    static func set(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text, markerType: Data()]])
        #else
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType(markerType))
        #endif
    }
}
