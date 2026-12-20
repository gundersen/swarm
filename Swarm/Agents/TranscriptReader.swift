import Citadel
import Foundation
import os

/// Reads an agent's transcript on its host, off the main actor: finds it, reads its recent end,
/// then follows it and the pane's screen over one stream, polling while the stream is down, and
/// pages back through history on request. Owns the parser and the thread it builds, and sends
/// the conversation copies in order.
actor TranscriptReader {
    private enum Timing {
        static let pollInterval: Duration = .milliseconds(1500)
        /// How long polling stands in after the stream kept failing.
        static let streamRetry: TimeInterval = 60
        /// How often the transcript is found again after a slash command (such as `/clear`).
        static let relocateAfterCommand: TimeInterval = 1.5
        /// Delay before the first locate check right after a conversation-resetting command.
        static let postResetCheckDelay: Duration = .milliseconds(700)
        /// Fallback re-check interval while streaming when no command was sent.
        static let relocateInterval: TimeInterval = 60
        /// How long after a command a newer transcript beside the current one counts as this
        /// session's new conversation.
        static let newConversationWindow: TimeInterval = 30
        /// The least time between two reads started by stale image references.
        static let staleRereadInterval: TimeInterval = 30
    }

    private enum Limits {
        /// Text read when a conversation opens: enough to fill the view, small enough to parse at once.
        static let initialWindowBytes: UInt64 = 256 * 1024
        /// Text read each time earlier messages load.
        static let historyWindowBytes: UInt64 = 768 * 1024
        /// Streams in a row that may fail before polling takes over for a while.
        static let streamAttempts = 3
    }

    private let host: Host
    private let session: TmuxSession
    private let source: any TranscriptSource
    /// The live parser, whose state carries from one read to the next. Earlier history gets a
    /// parser of its own.
    private var parser: any TranscriptParser
    private var thread: TranscriptThread
    /// Where updates go: the latest follower's stream.
    private var output: AsyncStream<TranscriptUpdate>.Continuation?
    private var status = TranscriptStatus()
    private var version = 0

    private var path: String?
    private var conversationID: String?
    private var pane: String?
    private var offset: UInt64 = 0
    /// The file offset where the thread begins; 0 once the whole conversation is in.
    private var historyStart: UInt64 = 0
    private var readingHistory = false
    /// Bumped when the transcript starts over, so history read before it is dropped.
    private var generation = 0
    private var lastLocate = Date.distantPast
    private var commandSentAt: Date?
    /// True after `/clear` or `/new`, so an empty locate result clears the current thread.
    private var expectingNewConversation = false
    /// Active streaming task, cancelled when a command switches or clears the transcript.
    private var activeStreamTask: Task<Void, Never>?
    private var postCommandLocateTask: Task<Void, Never>?
    /// Streams that ended or failed before bringing anything, in a row.
    private var streamFailures = 0
    private var lastStreamFailure = Date.distantPast
    private var lastStaleReread = Date.distantPast

    init(host: Host, session: TmuxSession, source: any TranscriptSource) {
        self.host = host
        self.session = session
        self.source = source
        parser = source.makeParser()
        thread = TranscriptThread(source: source)
    }

    /// Follows the transcript until the caller stops reading. A new call takes over from the
    /// last: SwiftUI can show a new view before the old one goes.
    nonisolated func updates() -> AsyncStream<TranscriptUpdate> {
        AsyncStream { continuation in
            let task = Task { await self.follow(into: continuation) }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// A command was sent: it may start a new transcript (`/clear`, `/new`), so look for one now
    /// and for a short while after.
    func commandSent(_ command: String = "") {
        lastLocate = .distantPast
        commandSentAt = .now
        let resets = source.startsNewConversation(command)
        if resets { expectingNewConversation = true }
        postCommandLocateTask?.cancel()
        if resets {
            postCommandLocateTask = Task { [weak self] in
                try? await Task.sleep(for: Timing.postResetCheckDelay)
                guard !Task.isCancelled else { return }
                try? await self?.locate()
            }
        }
    }

    /// Reads the history just above the thread with its own parser and puts it in front. Returns
    /// the change, nil when nothing came: there's no more, or the file changed meanwhile. Not sent
    /// with the updates, so the caller has it as soon as it's read, whether or not it follows.
    func loadEarlier() async -> TranscriptChange? {
        guard historyStart > 0, !readingHistory, let path else { return nil }
        readingHistory = true
        defer { readingHistory = false }
        let end = historyStart, started = generation
        let read: (start: UInt64, data: Data)?
        do {
            read = try await TranscriptFile.wholeLines(in: path, before: end, window: Limits.historyWindowBytes, on: host)
        } catch {
            Logger.conversation.notice("\(self.session.id, privacy: .public): earlier history failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        guard let (start, data) = read, started == generation, historyStart == end, self.path == path else {
            Logger.conversation.notice("\(self.session.id, privacy: .public): earlier history dropped, read \(read == nil ? "nothing" : "a changed file", privacy: .public)")
            return nil
        }
        Logger.conversation.debug("\(self.session.id, privacy: .public): earlier history \(start)..<\(end), \(data.count) bytes")
        let events = TranscriptRecorder.events(of: data, with: source.makeParser())
        let news = thread.prepend(events, imagesIn: path)
        historyStart = start
        version += 1
        return change(news, as: .history)
    }

    // MARK: - Following

    private func follow(into continuation: AsyncStream<TranscriptUpdate>.Continuation) async {
        // What a follower before this one may have missed as it went.
        output = continuation
        continuation.yield(.status(status))
        if path != nil { continuation.yield(.located(conversationID: conversationID, pane: pane)) }
        if offset > 0 { send(TranscriptNews(), as: .reread) }
        let hostName = host.name
        let watch = Task { [weak self] in
            for await stale in TranscriptImage.staleReferences() where stale.host == hostName {
                await self?.reread(staleImageIn: stale.path)
            }
        }
        defer { watch.cancel() }
        while !Task.isCancelled {
            // Once the transcript is found and read, one stream brings what's new; polling takes
            // over while the stream is down.
            if mayStream, let path, offset > 0 {
                let task = Task { await self.stream(path) }
                activeStreamTask = task
                await task.value
                if activeStreamTask == task { activeStreamTask = nil }
                if Task.isCancelled { return }
            }
            await poll()
            // Start streaming right away after the initial read finds the file instead of sleeping 1.5s.
            if mayStream, path != nil, offset > 0 { continue }
            try? await Task.sleep(for: Timing.pollInterval)
        }
    }

    /// Streams fail in a row while the connection is down, as in the background, so polling
    /// takes over only for a while and the stream is tried again after.
    private var mayStream: Bool {
        streamFailures < Limits.streamAttempts || Date.now.timeIntervalSince(lastStreamFailure) > Timing.streamRetry
    }


    private func poll() async {
        do {
            if path == nil || Date.now.timeIntervalSince(lastLocate) > Timing.relocateInterval { try await locate() }
            // No transcript yet is a new conversation, not a failure.
            if let path { try await readNew(from: path) }
            update { $0.loading = false }
            output?.yield(.polled)
            update { $0.error = nil }
        } catch is CancellationError {
            // The poll was stopped, or the connection went under a command: not a failure to
            // read, so what's shown stays and the next poll tries again.
        } catch {
            update { $0.error = error.localizedDescription }
        }
        update { $0.loading = false }
    }

    /// Follows the transcript and screen over one long-lived command until it ends: the
    /// connection dropped, the file shrank or moved, or the view went.
    private func stream(_ path: String) async {
        var received = false
        let started = generation
        do {
            let command = TranscriptStream.command(following: path, from: offset, screenCommand: ScreenReader.captureCommand(TmuxCommand(session, pane: pane)))
            let chunks = try await ConnectionPool.shared.follow(command, on: host)
            Logger.conversation.notice("\(self.session.id, privacy: .public): streaming from \(self.offset)")
            var frames = TranscriptStream.Frames()
            loop: for try await chunk in chunks {
                guard case .stdout(let bytes) = chunk else { continue }
                frames.append(bytes.readableBytesView)
                // Started over meanwhile, such as for a stale image: the stream follows from
                // where reading stood before, so a poll reads the window again.
                guard generation == started else { break }
                while let frame = frames.next() {
                    received = true
                    streamFailures = 0
                    switch frame {
                    case .transcript(let at, let data):
                        // Lines from where the reading stands, or the stream is behind: start over.
                        guard at == offset, self.path == path else { break loop }
                        offset += UInt64(data.count)
                        read(data, from: path)
                        update { $0.loading = false; $0.error = nil }
                    case .screen(let text):
                        output?.yield(.screen(text))
                    case .shrank:
                        Logger.conversation.notice("\(self.session.id, privacy: .public): transcript shrank while streaming")
                        startOver(newTranscript: false)
                        break loop
                    case .gone:
                        lastLocate = .distantPast
                        break loop
                    case .heartbeat:
                        break
                    }
                }
                // `/clear` starts a new file, which the stream doesn't follow. Re-check quickly
                // right after a command was sent, and only as a slow fallback otherwise.
                let interval = commandSentAt != nil ? Timing.relocateAfterCommand : Timing.relocateInterval
                if Date.now.timeIntervalSince(lastLocate) > interval {
                    try? await locate()
                    guard self.path == path else { break }
                }
                output?.yield(.streamed)
            }
        } catch is CancellationError {
        } catch {
            Logger.conversation.notice("\(self.session.id, privacy: .public): stream ended: \(error.localizedDescription, privacy: .public)")
        }
        if !received {
            streamFailures += 1
            lastStreamFailure = .now
        }
    }

    // MARK: - Locating

    /// Finds the transcript, and a newer one a command just started. The script only reads, so
    /// it may run again.
    private func locate() async throws {
        defer {
            if let sent = commandSentAt, Date.now.timeIntervalSince(sent) > Timing.newConversationWindow {
                commandSentAt = nil
                expectingNewConversation = false
            }
        }
        var script = source.locateScript(session: session)
        if let sent = commandSentAt, let path, let newer = source.newerScript(than: path, since: sent) {
            script += "\n" + newer
        }
        let command = RemoteCommand(.script(script), retry: .idempotent, parse: TranscriptLocation.init(locateOutput:))
        let location = try await ConnectionPool.shared.run(command, on: host)
        lastLocate = .now
        guard let location else {
            if expectingNewConversation, path != nil {
                Logger.conversation.notice("\(self.session.id, privacy: .public): conversation cleared, waiting for new transcript")
                clearTranscript(conversationID: nil, pane: pane)
                expectingNewConversation = false
            }
            return
        }
        guard let found = location.path else {
            // The live agent explicitly reported a fresh/cleared conversation with no file yet.
            if path != nil {
                Logger.conversation.notice("\(self.session.id, privacy: .public): live agent cleared transcript")
                clearTranscript(conversationID: location.conversationID, pane: location.pane ?? pane)
            }
            expectingNewConversation = false
            return
        }
        let isNew = found != path
        if isNew, let path {
            Logger.conversation.notice("\(self.session.id, privacy: .public): transcript \(path, privacy: .public) became \(found, privacy: .public), id \(location.conversationID ?? "", privacy: .public)")
            startOver(newTranscript: true)
            activeStreamTask?.cancel()
            expectingNewConversation = false
        }
        if isNew || location.conversationID != conversationID || location.pane != pane {
            conversationID = location.conversationID
            pane = location.pane
            output?.yield(.located(conversationID: location.conversationID, pane: location.pane))
        }
        guard isNew else { return }
        path = found
        Task { await readAllTasks(in: found) }
    }

    /// Empties the current conversation when the live agent resets (such as `/clear` or `/new`)
    /// before a new transcript file exists on disk, stopping any stream on the old file.
    private func clearTranscript(conversationID newID: String?, pane newPane: String?) {
        path = nil
        conversationID = newID
        pane = newPane
        startOver(newTranscript: true)
        activeStreamTask?.cancel()
        output?.yield(.located(conversationID: newID, pane: newPane))
    }

    /// Tasks from the whole transcript, for ones started before the part read.
    private func readAllTasks(in file: String) async {
        let found = await source.backgroundTasks(in: file, on: host)
        guard path == file, !found.isEmpty else { return }
        thread.merge(found)
        send(TranscriptNews(), as: .reread)
    }

    /// An image's reference no longer matched the file: it was rewritten in place without
    /// shrinking below what was read, so nothing else noticed. Reads the window again for fresh
    /// references. At most once a while, so a reference that can never match can't loop.
    private func reread(staleImageIn file: String) {
        guard file == path, Date.now.timeIntervalSince(lastStaleReread) > Timing.staleRereadInterval else { return }
        lastStaleReread = .now
        Logger.conversation.notice("\(self.session.id, privacy: .public): an image reference went stale, reading again")
        startOver(newTranscript: false)
    }

    /// Drops what was read: the file shrank (rewritten or compacted), or a new one took its place.
    private func startOver(newTranscript: Bool) {
        offset = 0
        historyStart = 0
        generation += 1
        parser = source.makeParser()
        thread.reset(keepingDetails: !newTranscript)
        send(TranscriptNews(), as: newTranscript ? .newTranscript : .reread)
    }

    // MARK: - Reading

    /// Reads the whole lines the transcript gained since last time, or its recent end on the
    /// first read. Starts over when the file shrank.
    private func readNew(from path: String) async throws {
        guard offset > 0 else { return try await readFirst(from: path) }
        let start = offset
        guard let (size, count, lines) = try await TranscriptFile.wholeLines(in: path, from: start, on: host),
              offset == start, self.path == path else { return }
        if size < start {
            Logger.conversation.notice("\(self.session.id, privacy: .public): transcript shrank to \(size) from \(start)")
            startOver(newTranscript: false)
            return
        }
        offset += count
        read(lines, from: path)
    }

    /// The first read: the transcript's recent end in one round trip.
    private func readFirst(from path: String) async throws {
        guard let (start, count, data) = try await TranscriptFile.recentEnd(of: path, window: Limits.initialWindowBytes, on: host),
              offset == 0, self.path == path else { return }
        historyStart = start
        offset = start + count
        let news = thread.append(TranscriptRecorder.events(of: data, with: parser), imagesIn: path)
        send(news, as: .reread)
    }

    /// New lines at the end, parsed with the live parser. Skips emitting when nothing visible changed.
    private func read(_ data: Data, from path: String) {
        let beforeBlocks = thread.blocks.version
        let beforeTitle = thread.title
        let beforeTodos = thread.todos
        let beforeRunning = thread.runningTasks
        let beforeFinished = thread.finishedTasks
        let beforeFolder = thread.agentFolder
        let news = thread.append(TranscriptRecorder.events(of: data, with: parser), imagesIn: path)
        let settingsChanged = news.settings.model != nil || news.settings.effort != nil || news.settings.permissions != nil
        guard thread.blocks.version != beforeBlocks || !news.arrivals.isEmpty || settingsChanged
                || thread.title != beforeTitle || thread.todos != beforeTodos
                || thread.runningTasks != beforeRunning || thread.finishedTasks != beforeFinished
                || thread.agentFolder != beforeFolder else { return }
        send(news, as: .arrival)
    }

    private func send(_ news: TranscriptNews, as kind: TranscriptChange.Kind) {
        version += 1
        output?.yield(.changed(change(news, as: kind)))
    }

    private func change(_ news: TranscriptNews, as kind: TranscriptChange.Kind) -> TranscriptChange {
        TranscriptChange(version: version, kind: kind, thread: thread, news: news, hasEarlier: historyStart > 0)
    }

    /// Sends the status when it changed.
    private func update(_ change: (inout TranscriptStatus) -> Void) {
        var new = status
        change(&new)
        guard new != status else { return }
        status = new
        output?.yield(.status(new))
    }
}

/// Where a source's locate script found the transcript. The script prints the conversation id,
/// the pane, the transcript (or `@empty` when the live agent is on a fresh cleared conversation),
/// and a newer transcript a command just started, if any.
struct TranscriptLocation: Equatable, Sendable {
    static let emptySentinel = "@empty"

    let conversationID: String?
    let pane: String?
    /// The newer transcript when there is one, else the one found, or `nil` for `@empty`.
    let path: String?

    /// Nil when the script found no live transcript info.
    init?(locateOutput out: String) {
        let lines = out.split(separator: "\n", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        if lines.first == Self.emptySentinel {
            conversationID = nil
            pane = nil
            path = nil
            return
        }
        guard lines.count >= 3 else { return nil }
        conversationID = lines[0].isEmpty ? nil : lines[0]
        pane = lines[1].isEmpty ? nil : lines[1]
        if lines.count >= 4, lines[3].hasPrefix("/") {
            path = lines[3]
        } else if lines[2].hasPrefix("/") {
            path = lines[2]
        } else if lines[2] == Self.emptySentinel {
            path = nil
        } else {
            return nil
        }
    }
}

/// What a reader sends the conversation, in the order it happened.
enum TranscriptUpdate: Sendable {
    /// The conversation's id and the agent's pane, found or found again.
    case located(conversationID: String?, pane: String?)
    case changed(TranscriptChange)
    /// The pane's screen, from the stream.
    case screen(String)
    case status(TranscriptStatus)
    /// A poll read the transcript: the screen and the extras want reading too.
    case polled
    /// The stream brought something: the extras may want reading.
    case streamed
}

/// The thread after a change, with what the change brought. Each holds the whole thread, so a
/// later change makes an earlier one's thread stale but never its news.
struct TranscriptChange: Sendable {
    enum Kind: Sendable {
        /// New lines while the conversation shows, which move in.
        case arrival
        /// Earlier history, in front.
        case history
        /// The thread read or emptied again: the first window, a rewritten file, all tasks.
        case reread
        /// Another transcript took this one's place, so the session's details are gone.
        case newTranscript
    }

    let version: Int
    let kind: Kind
    let thread: TranscriptThread
    let news: TranscriptNews
    /// The file holds more before what's read.
    let hasEarlier: Bool
}

/// How reading the transcript goes.
struct TranscriptStatus: Equatable, Sendable {
    var loading = true
    var error: String?
}
