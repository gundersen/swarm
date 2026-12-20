import Foundation
import Testing
@testable import Swarm

/// Claude's spinner line: the status Swarm shows, and whether Claude is working.
struct ClaudeSpinnerTests {
    @Test func thinkingLineLosesItsParentheses() {
        let spinner = ClaudeScreen.spinner(in: ["✶ Flummoxing… (2s · thinking with high effort)"])
        #expect(spinner?.status == "Flummoxing… 2s · thinking with high effort")
        #expect(spinner?.counting == true)
    }

    @Test func olderInterruptHintIsDropped() {
        let spinner = ClaudeScreen.spinner(in: ["✻ Hatching… (1m 3s · esc to interrupt)"])
        #expect(spinner?.status == "Hatching… 1m 3s")
        #expect(spinner?.counting == true)
    }

    @Test func finishedTurnIsNotCounting() {
        let spinner = ClaudeScreen.spinner(in: ["✻ Worked for 3m 2s"])
        #expect(spinner?.status == "Worked for 3m 2s")
        #expect(spinner?.counting == false)
    }

    @Test func numberInParenthesesIsNotATime() {
        #expect(ClaudeScreen.spinner(in: ["* Reading… (3 files)"])?.counting == false)
    }

    /// With background tasks the mode line shows their count where "esc to interrupt" was.
    @Test func workingWhileBackgroundCountHidesTheInterruptHint() {
        let screen = ClaudePlugin().read(screen: [
            "⏺ Looking at the kernels.",
            "",
            "✶ Flummoxing… (12s · ↓ 1.2k tokens · thinking with high effort)",
            "",
            "────────────────────────────────",
            "❯ ",
            "────────────────────────────────",
            "  ⏵⏵ auto mode on · 3 background tasks · ↓ to manage",
        ])
        #expect(screen.working)
        #expect(screen.status == "Flummoxing… 12s · ↓ 1.2k tokens · thinking with high effort")
    }

    @Test func idleAfterTheTurn() {
        let screen = ClaudePlugin().read(screen: [
            "⏺ Done.",
            "",
            "✻ Worked for 3m 2s",
            "",
            "────────────────────────────────",
            "❯ ",
            "────────────────────────────────",
            "  ⏵⏵ auto mode on · 3 background tasks · ↓ to manage",
        ])
        #expect(!screen.working)
    }
}
