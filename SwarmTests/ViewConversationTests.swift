import Foundation
import SwiftUI
import Testing
@testable import Swarm

/// The line under the composer that sums up the background work.
struct ViewConversationTests {
    @Test func countThenFirstLineThatSaysMore() {
        let summary = BackgroundTasksButton.summary(count: 12, footer: ["12 background tasks", "◯ general-purpose   waiting on 9 shells"])
        #expect(summary == "12 in background · general-purpose: waiting on 9 shells")
    }

    @Test func noCountOnlyTheDetail() {
        #expect(BackgroundTasksButton.summary(count: 0, footer: ["● one  two   three"]) == "one: two three")
    }

    @Test func onlyTheCount() {
        #expect(BackgroundTasksButton.summary(count: 1, footer: ["1 background task"]) == "1 in background")
    }

    @Test func nothing() {
        #expect(BackgroundTasksButton.summary(count: 0, footer: []).isEmpty)
    }

    @Test func activityTabsPutPlanFirstAndCombineStatus() {
        #expect(ActivityTab.available(hasPlan: true, hasBackground: true) == [.plan, .status])
        #expect(ActivityTab.available(hasPlan: false, hasBackground: true) == [.status])
        #expect(ActivityTab.available(hasPlan: true, hasBackground: false) == [.plan])
        #expect(ActivityTab.resolved(preferred: nil, hasPlan: true, hasRunning: true, hasDone: true) == .status)
        #expect(ActivityTab.resolved(preferred: .plan, hasPlan: true, hasRunning: true, hasDone: true) == .plan)
        #expect(ActivityTab.resolved(preferred: nil, hasPlan: true, hasRunning: false, hasDone: true) == .plan)
        #expect(ActivityTab.resolved(preferred: nil, hasPlan: false, hasRunning: false, hasDone: true) == .status)
        #expect(ActivityTab.resolved(preferred: nil, hasPlan: false, hasRunning: false, hasDone: false) == nil)
    }

    @Test func finishedTasksClearOnNewBatchAndAfterQuietExpiry() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        // Batch 1: two overlapping tasks finishing at +2m and +4m.
        let b1a = BackgroundTask(id: "b1a", kind: .shell, title: "Build sim", status: .completed,
                                 startedAt: t0, finishedAt: t0.addingTimeInterval(120))
        let b1b = BackgroundTask(id: "b1b", kind: .shell, title: "Run tests", status: .completed,
                                 startedAt: t0.addingTimeInterval(60), finishedAt: t0.addingTimeInterval(240))
        let onlyBatch1 = ["b1a": b1a, "b1b": b1b]

        // Still visible 10 minutes after Batch 1 finished.
        #expect(BackgroundTask.finished(in: onlyBatch1, now: t0.addingTimeInterval(240 + 600)).map(\.id) == ["b1b", "b1a"])
        // Cleared 21 minutes after Batch 1 finished.
        #expect(BackgroundTask.finished(in: onlyBatch1, now: t0.addingTimeInterval(240 + 21 * 60)).isEmpty)

        // Batch 2 starts 16 minutes after Batch 1 ended (exceeding 15m batchGap): Batch 1 drops out.
        let b2a = BackgroundTask(id: "b2a", kind: .shell, title: "Deploy", status: .running,
                                 startedAt: t0.addingTimeInterval(240 + 16 * 60), finishedAt: nil)
        let b2b = BackgroundTask(id: "b2b", kind: .shell, title: "Verify", status: .completed,
                                 startedAt: t0.addingTimeInterval(240 + 16 * 60 + 10), finishedAt: t0.addingTimeInterval(240 + 16 * 60 + 40))
        let withBatch2 = ["b1a": b1a, "b1b": b1b, "b2a": b2a, "b2b": b2b]
        #expect(BackgroundTask.finished(in: withBatch2, now: t0.addingTimeInterval(240 + 17 * 60)).map(\.id) == ["b2b"])
        // While b2a is still running, b2b stays visible even past 20m.
        #expect(BackgroundTask.finished(in: withBatch2, now: t0.addingTimeInterval(240 + 50 * 60)).map(\.id) == ["b2b"])

        // Once b2a finishes too, Batch 1 still stays hidden and only Batch 2 shows.
        var b2aDone = b2a
        b2aDone.status = .completed
        b2aDone.finishedAt = t0.addingTimeInterval(240 + 17 * 60 + 20)
        let batch2Done = ["b1a": b1a, "b1b": b1b, "b2a": b2aDone, "b2b": b2b]
        #expect(BackgroundTask.finished(in: batch2Done, now: t0.addingTimeInterval(240 + 18 * 60)).map(\.id) == ["b2a", "b2b"])

        // A task starting 5 minutes after Batch 1 (under 15m batchGap) stays in the same batch.
        let sameRun = BackgroundTask(id: "b1c", kind: .shell, title: "Compile", status: .running,
                                     startedAt: t0.addingTimeInterval(240 + 5 * 60), finishedAt: nil)
        #expect(BackgroundTask.finished(in: ["b1a": b1a, "b1b": b1b, "b1c": sameRun],
                                        now: t0.addingTimeInterval(240 + 6 * 60)).map(\.id) == ["b1b", "b1a"])
    }

    @Test func resumedSubagentTransitionsBackToRunningWhileOldHistoryDoesNot() {
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = t1.addingTimeInterval(60)
        let t3 = t1.addingTimeInterval(120)
        let started = BackgroundTask.merging(.init(kind: .agent, title: "Optimizer", status: .running, outputFile: "/tmp/a.jsonl", at: t1),
                                             into: nil, id: "sub-1")
        let done = BackgroundTask.merging(.init(status: .completed, at: t2), into: started, id: "sub-1")
        #expect(!done.isRunning && done.finishedAt == t2)

        // Older history replaying start must not revert done -> running.
        let fromHistory = BackgroundTask.merging(.init(kind: .agent, title: "Optimizer", status: .running, at: t1),
                                                 into: done, id: "sub-1", history: true)
        #expect(!fromHistory.isRunning)

        // Live forward resume (send_message) transitions back to running and clears finishedAt.
        let resumed = BackgroundTask.merging(.init(kind: .agent, status: .running, at: t3),
                                             into: done, id: "sub-1", history: false)
        #expect(resumed.isRunning && resumed.finishedAt == nil && resumed.outputFile == "/tmp/a.jsonl")
    }

    /// Desert Ant leads; the rest follow alphabetically.
    @Test @MainActor func newSessionAgentsAreAlphabetical() {
        let all = NewSessionView.orderedAgents(installed: nil).map(\.name)
        #expect(all.first == "Desert Ant")
        let rest = Array(all.dropFirst())
        #expect(rest == rest.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        let subset = NewSessionView.orderedAgents(installed: ["pi", "claude", "antigravity"]).map(\.name)
        #expect(subset == ["Desert Ant", "Antigravity", "Claude Code", "Pi"])
        let missingAgy = NewSessionView.orderedAgents(installed: ["claude"]).map(\.name)
        #expect(missingAgy == ["Desert Ant", "Antigravity", "Claude Code"])
    }

    @Test func launchCommandInstallsAntigravityWhenMissing() {
        let agy = AntigravityPlugin()
        let installing = agy.launchCommand(named: "work", installIfMissing: true)
        #expect(installing.contains("https://antigravity.google/cli/install.sh"))
        #expect(installing.hasSuffix("&& agy"))
        #expect(agy.launchCommand(named: "work", installIfMissing: false) == "agy")
        #expect(ClaudePlugin().launchCommand(named: "work", installIfMissing: true) == "claude -n 'work'")
    }

    @Test @MainActor func newSessionDefaultNameUsesMachineAndAvoidsRunningNames() {
        #expect(NewSessionView.defaultSessionName(for: "mini", running: []) == "mini")
        #expect(NewSessionView.defaultSessionName(for: "mini", running: ["mini"]) == "mini-2")
        #expect(NewSessionView.defaultSessionName(for: "mini", running: ["mini", "mini-2"]) == "mini-3")
        #expect(NewSessionView.defaultSessionName(for: "", running: []) == "")
    }

    @Test func bookModeFoldCentersTrailingPanelOnVerticalCrease() {
        // Centered vertical fold (book mode): split lands right on fold.midX.
        let vertical = CGRect(x: 374, y: 0, width: 12, height: 820)
        #expect(CreaseFit.bookPanelWidth(windowWidth: 760, verticalFold: vertical) == 380)

        // Asymmetric safe-area offset where fold.midX sits at 380 inside a 700pt container.
        #expect(CreaseFit.bookPanelWidth(windowWidth: 700, verticalFold: CGRect(x: 376, y: 0, width: 8, height: 820)) == 320)

        // Horizontal fold (tabletop mode) or no fold leaves normal resizable width alone.
        let horizontal = CGRect(x: 0, y: 400, width: 760, height: 12)
        #expect(CreaseFit.bookPanelWidth(windowWidth: 760, verticalFold: horizontal) == nil)
        #expect(CreaseFit.bookPanelWidth(windowWidth: 760, verticalFold: nil) == nil)
    }

    @Test @MainActor func equalSplitWidthCentersFilesPanelWithAndWithoutTiledSidebar() {
        // Sidebar hidden: exact half of the window.
        #expect(SplitRoot<EmptyView, EmptyView>.equalSplitWidth(
            windowWidth: 1194, sidebarWidth: 300, sidebarTiled: false, minWidth: 320, maxWidth: 834) == 597)
        // Sidebar tiled on large iPad: exact half of the remaining session + panel space.
        #expect(SplitRoot<EmptyView, EmptyView>.equalSplitWidth(
            windowWidth: 1366, sidebarWidth: 300, sidebarTiled: true, minWidth: 320, maxWidth: 1006) == 533)
        // Narrow regular window: respects minimum panel width.
        #expect(SplitRoot<EmptyView, EmptyView>.equalSplitWidth(
            windowWidth: 600, sidebarWidth: 300, sidebarTiled: false, minWidth: 320, maxWidth: 320) == 320)
    }

    @Test @MainActor func sidebarOverlaysOnDuoAndPortraitWindows() {
        #if os(iOS)
        // Duo always floats as an overlay even in wide landscape (> 760pt).
        #expect(SplitRoot<EmptyView, EmptyView>.shouldOverlaySidebar(windowWidth: 860, onRail: true))
        // iPad Pro 11" and 13" portrait float as overlays.
        #expect(SplitRoot<EmptyView, EmptyView>.shouldOverlaySidebar(windowWidth: 834, onRail: false))
        #expect(SplitRoot<EmptyView, EmptyView>.shouldOverlaySidebar(windowWidth: 1032, onRail: false))
        // Wide iPad Pro landscape uses `.automatic` (tiles on button tap, floats on edge swipe).
        #expect(!SplitRoot<EmptyView, EmptyView>.shouldOverlaySidebar(windowWidth: 1194, onRail: false))
        #endif
    }

    @Test func activityTabStepsWithinAvailableTabs() {
        let both: [ActivityTab] = [.plan, .status]
        #expect(ActivityTab.stepped(from: .plan, in: both, delta: 1) == .status)
        #expect(ActivityTab.stepped(from: .status, in: both, delta: 1) == .status)
        #expect(ActivityTab.stepped(from: .status, in: both, delta: -1) == .plan)
        #expect(ActivityTab.stepped(from: .plan, in: both, delta: -1) == .plan)
        #expect(ActivityTab.stepped(from: .plan, in: [.plan], delta: 1) == .plan)
    }

    @Test func completionHapticFiresOnlyAfterSustainedWorkWithoutInterruptOrPrompt() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var gate = CompletionHaptic()

        // Starting idle never fires.
        let idle = gate.update(working: false, hasPrompt: false, isActive: true, now: t0)
        #expect(!idle)

        // Brief 0.5s scan flicker never fires.
        let flickerStart = gate.update(working: true, hasPrompt: false, isActive: true, now: t0)
        let flickerEnd = gate.update(working: false, hasPrompt: false, isActive: true, now: t0.addingTimeInterval(0.5))
        #expect(!flickerStart && !flickerEnd)

        // Sustained work (>= 1.5s) finishing cleanly while active fires once.
        let workStart = gate.update(working: true, hasPrompt: false, isActive: true, now: t0.addingTimeInterval(1))
        let workDone = gate.update(working: false, hasPrompt: false, isActive: true, now: t0.addingTimeInterval(3))
        let workStillIdle = gate.update(working: false, hasPrompt: false, isActive: true, now: t0.addingTimeInterval(4))
        #expect(!workStart && workDone && !workStillIdle)

        // Stopping to show a prompt does not double-fire completion (attention fires instead).
        let promptStart = gate.update(working: true, hasPrompt: false, isActive: true, now: t0.addingTimeInterval(10))
        let promptEnd = gate.update(working: false, hasPrompt: true, isActive: true, now: t0.addingTimeInterval(15))
        #expect(!promptStart && !promptEnd)

        // Manual stop suppresses the completion haptic.
        let stopStart = gate.update(working: true, hasPrompt: false, isActive: true, now: t0.addingTimeInterval(20))
        gate.suppress(for: 3, now: t0.addingTimeInterval(24))
        let stopEnd = gate.update(working: false, hasPrompt: false, isActive: true, now: t0.addingTimeInterval(25))
        #expect(!stopStart && !stopEnd)

        // Background app never fires.
        let bgStart = gate.update(working: true, hasPrompt: false, isActive: true, now: t0.addingTimeInterval(30))
        let bgEnd = gate.update(working: false, hasPrompt: false, isActive: false, now: t0.addingTimeInterval(35))
        #expect(!bgStart && !bgEnd)
    }

    @Test func activityStripDetailUsesRunningTitleOrCleanedFooter() {
        #expect(ActivityStrip.detailText(footer: ["3 background tasks"], runningTitles: ["Build iOS", "Tests"]) == "Build iOS")
        #expect(ActivityStrip.detailText(footer: ["3 background tasks", "◯ agent  building"], runningTitles: ["  "]) == "agent: building")
        #expect(ActivityStrip.detailText(footer: ["3 background tasks"], runningTitles: []) == nil)
    }

    @Test func activeAgentsDeduplicateAgainstRecordedSubagentTasks() {
        let recorded = [
            BackgroundTask(id: "1", kind: .agent, title: "GPU Kernel Optimizer", status: .running, startedAt: nil, finishedAt: nil),
            BackgroundTask(id: "2", kind: .shell, title: "Build release", status: .running, startedAt: nil, finishedAt: nil),
        ]
        let remaining = Conversation.deduplicatedAgents(
            screen: ["GPU Kernel Optimize…", "New Researcher"],
            recorded: recorded
        )
        #expect(remaining == ["New Researcher"])
    }

    @Test func tasksMissingFromClaudesListHaveEnded() {
        let listedAt = Date(timeIntervalSince1970: 10_000)
        let tasks: [String: Swarm.BackgroundTask] = [
            "listed": BackgroundTask(id: "listed", kind: .agent, title: "Review", status: .running,
                                     startedAt: listedAt.addingTimeInterval(-600)),
            "gone": BackgroundTask(id: "gone", kind: .agent, title: "Research", status: .running,
                                   startedAt: listedAt.addingTimeInterval(-900)),
            "later": BackgroundTask(id: "later", kind: .shell, title: "Build", status: .running,
                                    startedAt: listedAt.addingTimeInterval(60)),
            "done": BackgroundTask(id: "done", kind: .shell, title: "Test", status: .completed,
                                   startedAt: listedAt.addingTimeInterval(-300)),
        ]
        #expect(BackgroundTask.unlisted(in: tasks, listed: ["listed"], at: listedAt) == ["gone"])
        #expect(BackgroundTask.unlisted(in: tasks, listed: [], at: listedAt).isEmpty)
    }

    @Test func aPickedModelShowsUntilTheAgentReportsAnother() {
        let pick: Conversation.Picked? = Conversation.Picked(value: "Sonnet", over: "Opus 5.5")
        #expect(pick.shown(over: "Opus 5.5") == "Sonnet")
        #expect(pick.shown(over: "Sonnet 4.5") == "Sonnet 4.5")
        #expect(Conversation.Picked?.none.shown(over: "Opus 5.5") == "Opus 5.5")
    }
}
