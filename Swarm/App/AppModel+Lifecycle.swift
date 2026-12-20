import SwiftUI

/// Activation and backgrounding: scanning while active, a little background time on iOS,
/// and restoring the layout after the app switcher.
extension AppModel {
    func becameActive() {
        isActive = true
        activeSince = .now
        followOpenSession()
        #if os(iOS)
        endBackgroundTime()
        reportFocus()
        #endif
        // A connection can die while the app is away and still look open: check each now
        // rather than when a command times out, and let hosts that failed connect again at once.
        Task {
            await ConnectionPool.shared.resetBackoff()
            await ConnectionPool.shared.verifyAll()
        }
        Task { await restoreSelection() }
        sessions.startPolling()
        resumeConversations()
        terminals.resumeAll()
    }

    /// Keeps scanning for the background time iOS grants, then leaves it to background refresh.
    func resignedActive() {
        isActive = false
        sessions.flushStateLog()
        sessions.marks.flushSave()
        #if os(iOS)
        reportFocus()
        backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "scan") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTime() }
        }
        if backgroundTime == .invalid {
            sessions.stopPolling()
            pauseConversations()
        }
        BackgroundRefresh.schedule()
        #else
        sessions.stopPolling()
        #endif
    }

    #if os(iOS)
    private func endBackgroundTime() {
        guard backgroundTime != .invalid else { return }
        let task = backgroundTime
        backgroundTime = .invalid
        guard !isActive else {
            UIApplication.shared.endBackgroundTask(task)
            return
        }
        sessions.stopPolling()
        pauseConversations()
        // Closes each connection before iOS suspends the app, so the host ends its channels.
        // One left open just goes quiet, and the host keeps its `tail -F` running.
        Task {
            _ = try? await withTimeout(2) { await ConnectionPool.shared.closeAll() }
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    /// One scan on a background wake so the Live Activity and alerts catch up. Returns once the
    /// activity shows it: iOS suspends the app when this returns.
    func backgroundRefresh() async {
        BackgroundRefresh.schedule()
        await sessions.refresh()
        await LiveStatus.shared.finishUpdates()
    }
    #endif

}
