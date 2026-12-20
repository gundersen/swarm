import Foundation

/// How many channels one connection keeps open at a time. sshd allows 10 sessions per
/// connection by default (`MaxSessions`) and refuses the rest, so split panes, terminals, SFTP,
/// the commands stream and a burst of conversation reads could fail when they came together.
/// Short commands wait here for a slot instead. Long-lived channels (terminals, SFTP, followed
/// output, forwarded ports) never wait, since one that queued would hang, but each takes a slot
/// from the commands, down to a few that always remain.
final class ChannelBudget: @unchecked Sendable {
    static let sessions = 10
    static let mostCommands = 8
    static let fewestCommands = 1

    private let lock = NSLock()
    private var running = 0
    private var held = 0
    private var waiting: [(id: Int, continuation: CheckedContinuation<Void, Error>)] = []
    private var nextID = 0

    private var limit: Int { min(Self.mostCommands, max(Self.fewestCommands, Self.sessions - held)) }

    /// Takes a command slot if one is free right away.
    func tryAcquire() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard waiting.isEmpty, running < limit else { return false }
        running += 1
        return true
    }

    /// Waits for a command slot, first come first served. Throws if the task is cancelled while it waits.
    func acquire() async throws {
        let id: Int = {
            lock.lock(); defer { lock.unlock() }
            nextID += 1
            return nextID
        }()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                } else if waiting.isEmpty, running < limit {
                    running += 1
                    lock.unlock()
                    continuation.resume()
                } else {
                    waiting.append((id, continuation))
                    lock.unlock()
                }
            }
        } onCancel: {
            lock.lock()
            let waiter = waiting.firstIndex { $0.id == id }.map { waiting.remove(at: $0) }
            lock.unlock()
            waiter?.continuation.resume(throwing: CancellationError())
        }
    }

    func release() {
        lock.lock()
        running -= 1
        let ready = admit()
        lock.unlock()
        ready.forEach { $0.resume() }
    }

    fileprivate func hold() {
        lock.lock(); defer { lock.unlock() }
        held += 1
    }

    fileprivate func unhold() {
        lock.lock()
        held -= 1
        let ready = admit()
        lock.unlock()
        ready.forEach { $0.resume() }
    }

    /// Hands free slots to the longest waiting. Call with the lock held.
    private func admit() -> [CheckedContinuation<Void, Error>] {
        var ready: [CheckedContinuation<Void, Error>] = []
        while running < limit, !waiting.isEmpty {
            running += 1
            ready.append(waiting.removeFirst().continuation)
        }
        return ready
    }
}

/// A long-lived channel's place in its connection's budget, given back once, on `release()`
/// or when the hold goes away.
final class ChannelHold: @unchecked Sendable {
    private let budget: ChannelBudget
    private let lock = NSLock()
    private var released = false

    init(_ budget: ChannelBudget) {
        self.budget = budget
        budget.hold()
    }

    func release() {
        lock.lock()
        let first = !released
        released = true
        lock.unlock()
        if first { budget.unhold() }
    }

    deinit { release() }
}
