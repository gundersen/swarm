import Testing
@testable import Swarm

/// Claude Code's folder trust check, read as a prompt for the conversation.
struct ClaudeTrustCheckTests {
    private static let screen = [
        "❯ claude",
        "────────────────────────────────────────",
        " Accessing workspace:",
        "",
        " /Users/me/web",
        "",
        " Quick safety check: Is this a project you created or one you trust? (Like your own code, a well-known open source project, or work from your team). If not, take a moment to review what's in this folder first.",
        "",
        " Claude Code'll be able to read, edit, and execute files here.",
        "",
        " ⚠ This folder configures hooks that can run commands without asking, declared in .claude/settings.json",
        "",
        " Trusting this folder loads .claude/settings.json (runs commands).",
        " Security guide",
        "",
        " ❯ No, exit",
        "   Yes, I trust this folder",
        "",
        " Enter to confirm · Esc to cancel",
    ]

    @Test func readsTheTrustCheckAsAShortQuestion() throws {
        let prompt = try #require(ClaudeScreen.prompt(in: Self.screen))
        #expect(prompt.question == "Is this a project you created or one you trust?")
        #expect(prompt.options.map(\.label) == ["No, exit", "Yes, I trust this folder"])
        #expect(prompt.selected == 0)
        #expect(prompt.context == ["Accessing workspace", "/Users/me/web",
                                   "⚠ This folder configures hooks that can run commands without asking, declared in .claude/settings.json"])
    }

    @Test func otherCursorMenusKeepTheirQuestion() throws {
        let screen = ["────", " Pick one?", "", " ❯ First", "   Second", "", " Enter to confirm · Esc to cancel"]
        let prompt = try #require(ClaudeScreen.prompt(in: screen))
        #expect(prompt.question == "Pick one?")
        #expect(prompt.context.isEmpty)
    }

    @Test func cursorOnChatAboutThisUnderRuleStillParsesSurvey() throws {
        let screen = [
            "────────────────────────────────────────────────────────────",
            " ←  ☐ Migration  ☐ Default  ✔ Submit  →",
            "",
            "Should the migration copy each browser's saved theme?",
            "",
            "  1. Copy it (Recommended)",
            "     The theme carries over.",
            "  2. Start from System",
            "  3. Type something.",
            "────────────────────────────────────────────────────────────",
            "❯ 4. Chat about this",
            "",
            "Enter to select · ↑/↓ to navigate · Esc to cancel",
        ]
        let prompt = try #require(ClaudeScreen.prompt(in: screen))
        #expect(prompt.inForm)
        #expect(prompt.selected == 3)
        #expect(prompt.options.count == 4)
        #expect(prompt.options[2].isFreeText)
        #expect(!prompt.options[3].isFreeText)
    }

    @Test func multiSelectMarksCheckboxTypeSomethingWithoutMarkingSubmit() throws {
        let screen = [
            "────────────────────────────────────────────────────────────",
            " ☐ Scope  ☐ Rollout  ✔ Submit",
            "",
            "Which platforms should ship first?",
            "",
            "❯ 1. [ ] iPhone",
            "   Runs on iOS 26.",
            "  2. [ ] Mac",
            "  3. [ ] Type something.",
            "  4. Next",
            "────────────────────────────────────────────────────────────",
            "  5. Chat about this",
            "",
            "Enter to select · ↑/↓ to navigate · Esc to cancel",
        ]
        let prompt = try #require(ClaudeScreen.prompt(in: screen))
        #expect(prompt.inForm)
        #expect(prompt.isMultiSelect)
        #expect(prompt.options.count == 5)
        #expect(prompt.options[0].detail == "Runs on iOS 26.")
        #expect(prompt.options[2].isFreeText)
        #expect(prompt.options[2].typed == nil)
        #expect(!prompt.options[3].isFreeText)
        #expect(!prompt.options[4].isFreeText)
    }

    @Test func typedFreeTextBeforeChatAboutThisWithExtraOption() throws {
        let screen = [
            "────────────────────────────────────────────────────────────",
            "Which database should store drafts?",
            "",
            "❯ 1. SQLite",
            "  2. JSON files",
            "  3. Core Data",
            "────────────────────────────────────────────────────────────",
            "  4. Chat about this",
            "  5. Skip interview and plan immediately",
            "",
            "Enter to select · ↑/↓ to navigate · Esc to cancel",
        ]
        let prompt = try #require(ClaudeScreen.prompt(in: screen))
        #expect(prompt.options.count == 5)
        #expect(prompt.options[2].isFreeText)
        #expect(prompt.options[2].typed == "Core Data")
        #expect(!prompt.options[3].isFreeText)
        #expect(!prompt.options[4].isFreeText)
    }

    @Test func reviewScreenKeepsInFormAndCanGoBackAcrossBlankLines() throws {
        let screen = [
            "────────────────────────────────────────────────────────────",
            " ←  ☒ Migration  ☒ Default  ✔ Submit  →",
            "",
            "Review your answers",
            "",
            "● Should the migration copy each browser's saved theme?",
            "  → Copy it",
            "",
            "❯ 1. Submit answers",
            "  2. Cancel",
            "",
            "Enter to select · ↑/↓ to navigate · Esc to cancel",
        ]
        let prompt = try #require(ClaudeScreen.prompt(in: screen))
        #expect(prompt.inForm)
        #expect(prompt.canGoBack)
        #expect(prompt.isReview)
        #expect(prompt.answers.count == 1)
        #expect(!prompt.options.contains { $0.isFreeText })
    }
}
