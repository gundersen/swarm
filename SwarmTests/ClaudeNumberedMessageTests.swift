import Testing
@testable import Swarm

/// A message or reply written as a numbered list isn't a menu while Claude's input box shows.
struct ClaudeNumberedMessageTests {
    /// As the scan reads it: trailing spaces off, the input box's no-break space with them, under
    /// a session named with `claude -n`, whose name sits in the box's top rule.
    private static let screen = [
        "  5090 and asks first. You'll get a contact sheet to review before anything merges.",
        "",
        "❯ 1. Spawn a subagent to make the videos better. They should use longer prompts for the short/fast clips.",
        "  2. They should use a proper template for the parsing in llama, otherwise we make them look ugly.",
        "",
        "✻ Waiting for 2 background agents to finish",
        "──────────────────────────────────────────────────── dal ─",
        "❯",
        "──────────────────────────────────────────────────────────",
        "  ⏵⏵ auto mode on · 42 background tasks · ↓ to manage",
        "  ⏺ main",
        "  ◯ general-purpose  waiting on 4 shells · Picker and Vulkan bench on Windows farm · since Tuesday 6:07 PM",
        "  ◯ fork             waiting on 1 shell · CUDA backoff removal · since Wednesday 8:16 AM",
    ]

    @Test func aNumberedMessageAboveTheBoxIsNoMenu() {
        let agent = ClaudePlugin()
        let screen = agent.read(screen: Self.screen)
        #expect(screen.prompt == nil)
        #expect(agent.state(status: "busy", screen: screen) != .needsYou)
    }

    @Test func aNumberedReplyAboveANamedBoxIsNoMenu() {
        var lines = Self.screen
        lines[2] = "⏺ Should I start an agent to improve the videos?"
        lines.insert("  1. Longer prompts: each clip uses one prompt that produces a long answer.", at: 3)
        lines[4] = "  2. Clean llama.cpp and MLX output: both run with each model's proper chat template."
        #expect(ClaudePlugin().read(screen: lines).prompt == nil)
    }

    @Test func theScanKeepsTheBoxsNoBreakSpace() {
        #expect(!HostScan.script(sockets: []).contains("| sed 's/[[:space:]]*$//'"))
    }
}
