import Foundation
import Testing
@testable import Swarm

/// Antigravity's screen at 80 columns, as tmux showed it while agy 1.5.27 ran with Gemini 4 Neon.
struct AntigravityScreenTests {
    private static func lines(_ s: String) -> [String] { s.components(separatedBy: "\n") }
    private let agent = AntigravityPlugin()

    static let idle = lines(#"""
warning: unrecognized --mode value "default" (valid: accept-edits, auto, plan)

      ▄▀▀▄        Antigravity CLI 1.5.27
     ▀▀▀▀▀▀       me@example.com (Google AI Pro)
    ▀▀▀▀▀▀▀▀      Gemini 4 Neon (High)
   ▄▀▀    ▀▀▄     ~/app
  ▄▀▀      ▀▀▄


 ┃ Auto is now the default agent mode
 ┃ Press Shift+Tab to switch agent modes, or change Agent Mode in /config.
 ┃ esc to dismiss
────────────────────────────────────────────────────────────────────────────────
> Auto mode: edits & safe commands auto-approved (shift+tab to cycle)
────────────────────────────────────────────────────────────────────────────────
? for shortcuts                                      auto · Gemini 4 Neon · high
"""#)

    static let working = lines(#"""
warning: unrecognized --mode value "default" (valid: accept-edits, auto, plan)

      ▄▀▀▄        Antigravity CLI 1.5.27
     ▀▀▀▀▀▀       me@example.com (Google AI Pro)
    ▀▀▀▀▀▀▀▀      Gemini 4 Neon (High)
   ▄▀▀    ▀▀▄     ~/app
  ▄▀▀      ▀▀▄

────────────────────────────────────────────────────────────
> Fix the bug in add in calc.py, then run python3 -c to check add(2, 3) == 5.

● Explored 1 file (calc.py) (ctrl+o to expand)
⢿  Reading file...
────────────────────────────────────────────────────────────────────────────────
>
────────────────────────────────────────────────────────────────────────────────
esc to cancel                                               Gemini 4 Neon · high
"""#)

    static let editApproval = lines(#"""
   ▄▀▀    ▀▀▄     ~/app
  ▄▀▀      ▀▀▄

────────────────────────────────────────────────────────────
> Fix the bug in add in calc.py, then run python3 -c to check add(2, 3) == 5.

● Explored 1 file (calc.py)
● Edited 1 file (calc.py) (ctrl+o to expand)

Pending edit
────────────────────────────────────────────────────────────────────────────────

/Users/me/app/calc.py  +1 -1
  1     def add(a, b):
  2  -      return a - b
  2  +      return a + b

  shift+tab to auto-approve file edits
Accept this file edit?
> 1. Yes, accept this change
  2. No, reject this change

  ↑/↓ Navigate · f full diff
esc to cancel                                               Gemini 4 Neon · high
"""#)

    static let commandApproval = lines(#"""
> Fix the bug in add in calc.py, then run python3 -c to check add(2, 3) == 5.

● Explored 1 file (calc.py)
● Edited 1 file (calc.py)
● Ran (python3 -c "from calc import add; assert add(2,...) (ctrl+o to expand)

Command
────────────────────────────────────────────────────────────────────────────────

Requesting permission for:
   python3 -c "from calc import add; assert add(2, 3) == 5; print(add(2,
3))"

Run this command?
> 1. Yes, run command
  2. Yes, and always allow in this conversation for commands that start with
'python3 -c "from calc import add; assert add(2, 3) == 5; print(add(2, 3))"'
  3. Yes, and always allow for commands that start with 'python3 -c "from calc
import add; assert add(2, 3) == 5; print(add(2, 3))"' (Persist to
settings.json)
  4. No, cancel

  ↑/↓ Navigate · tab Amend · ctrl+g edit/expand command
esc to cancel                                               Gemini 4 Neon · high
"""#)

    static let question = lines(#"""
● Explored 1 file (task-27.log)
● Ran (GIT_CONFIG_GLOBAL=/dev/null git --no-pager log...) (ctrl+o to expand)

▸ Thought for 3s, 241 tokens

  Waiting for the git log command to finish.

  Checked the git log and found one commit: 5c6530a (HEAD -> main) init.
  Next, I will ask which test runner you prefer.

? Which Python test runner do you prefer for this project?

Question
────────────────────────────────────────────────────────────────────────────────

Question 1/1: Which Python test runner do you prefer for this project?

> 1. (Recommended) pytest
  2. unittest (standard library)
  3. nose2
  4. Write-in...

  ↑/↓ Navigate · enter Select · esc Skip
esc to cancel                                        auto · Gemini 4 Neon · high
"""#)

    static let trust = lines(#"""
Accessing workspace:

/Users/me/app

Do you trust the contents of this project?

Antigravity CLI requires permission to read, edit, and execute files here.

> Yes, I trust this folder
  No, exit

  ↑/↓ Navigate · enter Confirm
                                                     auto · Gemini 4 Neon · high
"""#)

    static let modelPicker = lines(#"""
  print(add(2, 3))" — exited with code 0 and printed 5.

────────────────────────────────────────────────────────────────────────────────
>
────────────────────────────────────────────────────────────────────────────────
Switch Model

  Search:
          ────────────────────

> Gemini 4 Neon     (current)
  Gemini 4 Carbon
  Gemini 4 Hydrogen
  Orchestrator
  Claude Opus 5.5
  Claude Sonnet 5.5

  Effort  ◂      ●━━━━━━━━━━●━━━━━━━━━━◉──────────○      ▸
                low      medium      high       xhigh
            Deeper reasoning for complex problems — slower but stronger

Keyboard: ↑/↓ Navigate  ←/→ Effort  enter Select  esc Go Back

                                                            Gemini 4 Neon · high
"""#)

    static let slashCommands = lines(#"""
     ▀▀▀▀▀▀       me@example.com (Google AI Pro)
    ▀▀▀▀▀▀▀▀      Gemini 4 Neon (High)
   ▄▀▀    ▀▀▄     ~/app
  ▄▀▀      ▀▀▄

────────────────────────────────────────────────────────────
> Fix the bug in add in calc.py, then run python3 -c to check add(2, 3) == 5.

● Explored 1 file (calc.py)
● Edited 1 file (calc.py)
● Ran (python3 -c "from calc import add; assert add(2,...) (ctrl+o to expand)

  Fixed add in calc.py:1-2 to return a + b instead of a - b.

  Verified with python3 -c "from calc import add; assert add(2, 3) == 5;
  print(add(2, 3))" — exited with code 0 and printed 5.

────────────────────────────────────────────────────────────────────────────────
> /model
────────────────────────────────────────────────────────────────────────────────
> /model  Set a model, or run a single prompt on another model

  ↑/↓ Navigate · enter Select · tab Complete
esc to cancel                                               Gemini 4 Neon · high
"""#)

    static let queued = lines(#"""
     claude-sonnet-5-5-low, claude-sonnet-5-5-medium, claude-sonnet-5-5-high)

> /model
  ⎿  Model set to Claude Opus 5.5 (Medium)

> /model
  ⎿  Model set to Orchestrator (Neon)

> /model
  ⎿  Model set to Gemini 4 Hydrogen (Medium)

> /model
  ⎿  Model set to Gemini 4 Neon (High)

────────────────────────────────────────────────────────────
> List every file in this repo with its line count, using one shell command,
  then explain each file in two sentences.
⣻  Loading...
└ Tip: Use /btw to ask a question without breaking context.
▸ Also mention the git log. (alt+m to send immediately)
────────────────────────────────────────────────────────────────────────────────
>
────────────────────────────────────────────────────────────────────────────────
  Press up to edit queued messages                          Gemini 4 Neon · high
"""#)

    static let acceptEdits = lines(#"""
warning: unrecognized --mode value "default" (valid: accept-edits, auto, plan)

      ▄▀▀▄        Antigravity CLI 1.5.27
     ▀▀▀▀▀▀       me@example.com (Google AI Pro)
    ▀▀▀▀▀▀▀▀      Gemini 4 Neon (High)
   ▄▀▀    ▀▀▄     ~/app
  ▄▀▀      ▀▀▄

────────────────────────────────────────────────────────────────────────────────
> Accept-edits mode: file edits auto-approved (shift+tab to cycle)
────────────────────────────────────────────────────────────────────────────────
? for shortcuts                              accept-edits · Gemini 4 Neon · high
"""#)

    static let orchestrator = lines(#"""
> /effort
  ⎿  Effort set to medium

> /model
  ⎿  Model set to Gemini 4 Carbon (Medium)

> /model
  ⎿  Model set to Gemini 4 Neon (High)

> /model
  ⎿  Invalid model "claude-opus-5.5" (available: gemini-4-neon-high,
     gemini-4-neon-xhigh, gemini-4-neon-medium, gemini-4-neon-low,
     gemini-4-carbon-medium, gemini-4-carbon-high, gemini-4-carbon-low,
     gemini-4-hydrogen-high, gemini-4-hydrogen-xhigh, gemini-4-hydrogen-medium,
     gemini-4-hydrogen-low, gemini-pro-orchestrator-neon,
     gemini-pro-orchestrator, gemini-pro-orchestrator-argon,
     claude-opus-5-5-low, claude-opus-5-5-medium, claude-opus-5-5-high,
     claude-sonnet-5-5-low, claude-sonnet-5-5-medium, claude-sonnet-5-5-high)

────────────────────────────────────────────────────────────────────────────────
> /model Orchestrator (Neon)
────────────────────────────────────────────────────────────────────────────────
                                                            Gemini 4 Neon · high
"""#)

    @Test func idleInAutoMode() {
        let screen = agent.read(screen: Self.idle)
        #expect(!screen.working)
        #expect(screen.prompt == nil)
        #expect(screen.mode == .auto)
        #expect(screen.model == "Gemini 4 Neon")
        #expect(screen.effort == "High")
        #expect(agent.state(status: nil, screen: screen) == .idle)
    }

    @Test func workingShowsTheStep() {
        let screen = agent.read(screen: Self.working)
        #expect(screen.working)
        #expect(screen.status == "Reading file…")
        #expect(screen.mode == .standard)
        #expect(agent.state(status: nil, screen: screen) == .working)

        let state = ScreenReader.state(of: Self.working.joined(separator: "\n"), agent: agent)
        #expect(state.working)
        #expect(state.status == "Reading file…")
    }

    @Test func bareSpinnerLeavesStatusNil() {
        let lines = ["⠋", "────────────────────────────────────────────────────────────────────────────────", ">", "────────────────────────────────────────────────────────────────────────────────"]
        let screen = agent.read(screen: lines)
        #expect(screen.working)
        #expect(screen.status == nil)
    }

    @Test func thinkingSpinnerReportsStatus() {
        let lines = ["⠋  Thinking... (4s, 241 tokens)", "────────────────────────────────────────────────────────────────────────────────", ">", "────────────────────────────────────────────────────────────────────────────────"]
        let screen = agent.read(screen: lines)
        #expect(screen.working)
        #expect(screen.status == "Thinking… (4s, 241 tokens)")
    }

    @Test func stepCountPrefixIsStrippedFromSpinnerStatus() {
        let lines = ["⣻  0/6 steps · Running command... 19s", "────────────────────────────────────────────────────────────────────────────────", ">", "────────────────────────────────────────────────────────────────────────────────"]
        let screen = agent.read(screen: lines)
        #expect(screen.working)
        #expect(screen.status == "Running command… 19s")

        let onlySteps = ["⣻  2/6 steps", "────────────────────────────────────────────────────────────────────────────────", ">", "────────────────────────────────────────────────────────────────────────────────"]
        let bare = agent.read(screen: onlySteps)
        #expect(bare.working)
        #expect(bare.status == nil)
    }

    @Test func editApproval() throws {
        let prompt = try #require(agent.read(screen: Self.editApproval).prompt)
        #expect(prompt.question == "Accept this file edit?")
        #expect(prompt.options.map(\.label) == ["Yes, accept this change", "No, reject this change"])
        #expect(prompt.options.map(\.key) == ["1", "2"])
        #expect(prompt.selected == 0)
        #expect(prompt.context.first == "Pending edit")
        #expect(prompt.context.contains { $0.contains("return a + b") })
        #expect(!prompt.context.contains { $0.contains("shift+tab") })
        #expect(agent.keys(choosing: prompt.options[0], in: prompt) == ["1"])
    }

    @Test func commandApprovalJoinsWrappedLines() throws {
        let prompt = try #require(agent.read(screen: Self.commandApproval).prompt)
        #expect(prompt.question == "Run this command?")
        #expect(prompt.options.count == 4)
        #expect(prompt.options[1].label == #"Yes, and always allow in this conversation for commands that start with 'python3 -c "from calc import add; assert add(2, 3) == 5; print(add(2, 3))"'"#)
        #expect(prompt.options[2].label.hasSuffix("(Persist to settings.json)"))
        #expect(prompt.options[3].label == "No, cancel")
        #expect(prompt.context == ["Command", #"python3 -c "from calc import add; assert add(2, 3) == 5; print(add(2, 3))""#])
    }

    @Test func questionWithWriteIn() throws {
        let screen = agent.read(screen: Self.question)
        let prompt = try #require(screen.prompt)
        #expect(prompt.question == "Which Python test runner do you prefer for this project?")
        #expect(prompt.options.map(\.label) == ["(Recommended) pytest", "unittest (standard library)", "nose2", "Write-in..."])
        #expect(prompt.options[3].isFreeText)
        #expect(prompt.context.isEmpty)
        #expect(agent.state(status: nil, screen: screen) == .needsYou)
        #expect(screen.headline == "Waiting for the git log command to finish.")
    }

    @Test func trustCheckWithoutNumbers() throws {
        let prompt = try #require(agent.read(screen: Self.trust).prompt)
        #expect(prompt.question == "Do you trust the contents of this project?")
        #expect(prompt.options.map(\.label) == ["Yes, I trust this folder", "No, exit"])
        #expect(prompt.options.map(\.key) == ["", ""])
        #expect(agent.keys(choosing: prompt.options[1], in: prompt) == ["Down", "Enter"])
        #expect(agent.keys(choosing: prompt.options[0], in: prompt) == ["Enter"])
    }

    @Test func modelPicker() throws {
        let prompt = try #require(agent.read(screen: Self.modelPicker).prompt)
        #expect(prompt.question == "Switch Model")
        #expect(prompt.options.map(\.label) == ["Gemini 4 Neon", "Gemini 4 Carbon", "Gemini 4 Hydrogen", "Orchestrator",
                                                "Claude Opus 5.5", "Claude Sonnet 5.5"])
        #expect(prompt.options[0].isCurrent)
        #expect(agent.keys(choosing: prompt.options[2], in: prompt) == ["Down", "Down", "Enter"])
    }

    @Test func slashCommandListIsNoQuestion() {
        #expect(agent.read(screen: Self.slashCommands).prompt == nil)
    }

    @Test func lastReplyIsTheHeadline() {
        let screen = agent.read(screen: Self.slashCommands)
        #expect(screen.headline == "Fixed add in calc.py:1-2 to return a + b instead of a - b.")
    }

    @Test func queuedMessageStaysOutOfTheContent() {
        let content = agent.content(of: Self.queued)
        #expect(!content.contains { $0.hasPrefix("▸ ") })
        let screen = agent.read(screen: Self.queued)
        #expect(screen.working)
        #expect(screen.queued == ["Also mention the git log."])
    }

    @Test func acceptEditsMode() {
        #expect(agent.read(screen: Self.acceptEdits).mode == .acceptEdits)
    }

    @Test func orchestratorShowsBothModels() {
        let s = AntigravityScreen.settings(statusLine: "? for shortcuts                              Orchestrator · Gemini 4 Neon · high")
        #expect(s.model == "Orchestrator · Gemini 4 Neon")
        #expect(s.effort == "High")
        #expect(s.mode == .standard)
        #expect(s.backgroundCount == 0)
    }

    @Test func backgroundTaskFooterAndStatusLine() {
        let lines = Self.lines(#"""
        ● Checked 1 task (task-249) (ctrl+o to expand)

          Waiting for checks to finish.
        ────────────────────────────────────────────────────────────────────────────────
        >
        ────────────────────────────────────────────────────────────────────────────────
          ● [21:36:12] scripts/linux-check/run.sh running
        ? for shortcuts         auto · Gemini 4 Neon · high · 1 task(s) · /tasks
        """#)
        let screen = agent.read(screen: lines)
        #expect(screen.mode == .auto)
        #expect(screen.model == "Gemini 4 Neon")
        #expect(screen.effort == "High")
        #expect(screen.backgroundCount == 1)
        #expect(screen.footer == ["● [21:36:12] scripts/linux-check/run.sh running"])
        #expect(screen.headline == "Waiting for checks to finish.")
    }

    @Test func questionWithWriteInAndIndentedDescriptions() throws {
        let screen = Self.lines(#"""
        Question
        ────────────────────────────────────────────────────────────────────────────────

        Question 1/2: Which storage format should we use?

        > 1. SQLite
             Fast queries and indexing
          2. JSONL
             Human-readable append log
          3. Write-in...

          ↑/↓ Navigate · enter Select · esc Skip
        """#)
        let prompt = try #require(agent.read(screen: screen).prompt)
        #expect(prompt.options.count == 3)
        #expect(prompt.options[0].detail == "Fast queries and indexing")
        #expect(prompt.options[2].isFreeText)
        #expect(agent.keysToFocusFreeText(prompt.options[2], in: prompt) == ["3"])
        var focused = prompt
        focused.selected = 2
        #expect(agent.keysToFocusFreeText(focused.options[2], in: focused) == ["Enter"])
    }

    @Test func scriptsReadLivePresenceLocksBeforeLastConversations() {
        let scan = agent.scanScript ?? ""
        #expect(scan.contains("presence/"))
        #expect(scan.contains("[ ! -d \"$ag/presence\" ]"))
        let session = TmuxSession(host: "mini", name: "app", windows: 1, attached: false, activity: .now, created: .now,
                                  command: "agy", path: "/Users/me/app", tail: [])
        let locate = AntigravityTranscripts().locateScript(session: session)
        #expect(locate.contains("presence/"))
        #expect(locate.contains("[ ! -d \"$ag/presence\" ]"))
    }

    @Test func quotaWarningSurfacesLatestNoticeWithoutErrorID() {
        let lines = Self.lines(#"""
        ────────────────────────────────────────────────────────────
        > Upgraded

        ⚠ Individual quota reached. Please upgrade your subscription to increase your
          limits. Resets in 1h55m57s.
          Error ID: 00000000-0000-0000-0000-000000000001-10

        ⚠ Individual quota reached. Please upgrade your subscription to increase your
          limits. Resets in 1h55m56s.
          Error ID: 00000000-0000-0000-0000-000000000001-
          12
        ────────────────────────────────────────────────────────────────────────────────
        >
        ────────────────────────────────────────────────────────────────────────────────
        ? for shortcuts                                      auto · Gemini 4 Neon · high
        """#)
        let expected = "Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 1h55m56s."
        let screen = agent.read(screen: lines)
        #expect(screen.notice == expected)
        #expect(ScreenReader.state(of: lines.joined(separator: "\n"), agent: agent).notice == expected)

        var session = TmuxSession(host: "mini", name: "app", windows: 1, attached: false, activity: .now, created: .now,
                                  command: "agy", path: "/Users/me/app", tail: lines)
        session.readScreen()
        #expect(session.news == expected)
        #expect(session.listed.screen.notice == expected)
    }

    @Test func warningClearsWhileWorkingOrInsideUserPrompt() {
        let working = Self.lines(#"""
        ⚠ Individual quota reached. Resets in 1m.
        Error ID: 00000000-0000-0000-0000-000000000001-10
        ⠋  Thinking...
        ────────────────────────────────────────────────────────────────────────────────
        >
        ────────────────────────────────────────────────────────────────────────────────
        """#)
        #expect(agent.read(screen: working).notice == nil)

        let pasted = Self.lines(#"""
        ────────────────────────────────────────────────────────────
        > ⚠ Individual quota reached. Resets in 1m.
          Error ID: 00000000-0000-0000-0000-000000000001-10
        ────────────────────────────────────────────────────────────────────────────────
        >
        ────────────────────────────────────────────────────────────────────────────────
        """#)
        #expect(agent.read(screen: pasted).notice == nil)
        #expect(agent.read(screen: Self.idle).notice == nil)
    }

    @Test func subagentApprovalBannerBecomesPromptWithShortcutKeys() throws {
        let lines = Self.lines(#"""
        ● Edited 1 file (run_bench.ps1)
        ● Ran 1 command, checked 1 ... (ctrl+o to expand)

         │ self needs approval for Bash
         │ ─────────────────────────────────────
         │
         │ ● Bash(scp /Users/me/.gemini/antigravity-
         │ cli/brain/00000000-0000-0000-0000-
         │ 000000000001/scratch/kernel_v7.cu
         │ user@linux-05:~/work-
         │ dir/kernel_v7.cu)
         │
         │ ctrl+k approve · alt+j manage
        ▸ How large is our sdk in an app now?
        ▸ Which other smal... (alt+m to send immediately)
        ────────────────────────────────────────
        >
        ────────────────────────────────────────
         ● Agent(self: GPU Kernel Optimize...
        ────────────────────────────────────────
         Press up to edit queued messages
        """#)
        let screen = agent.read(screen: lines)
        let prompt = try #require(screen.prompt)
        #expect(prompt.question == "self needs approval for Bash")
        #expect(prompt.context == [
            "Bash",
            "scp /Users/me/.gemini/antigravity-cli/brain/00000000-0000-0000-0000-000000000001/scratch/kernel_v7.cu user@linux-05:~/work-dir/kernel_v7.cu",
        ])
        #expect(prompt.options.map(\.label) == ["Approve", "Manage"])
        #expect(prompt.options.map(\.key) == ["C-k", "M-j"])
        #expect(agent.keys(choosing: prompt.options[0], in: prompt) == ["C-k"])
        #expect(agent.keys(choosing: prompt.options[1], in: prompt) == ["M-j"])
        #expect(!prompt.canCancel)
        #expect(prompt.allowsTyping)
        #expect(agent.state(status: nil, screen: screen) == .needsYou)
        #expect(AgentInput.sendAction(isCommand: false, prompt: prompt) == .sendToPane)
        #expect(screen.activeAgents == ["GPU Kernel Optimize…"])
        #expect(screen.footer.isEmpty)
        #expect(screen.queued == ["How large is our sdk in an app now?", "Which other smal…"])
    }

    @Test func activeSubagentFooterParsesEvenWithoutBottomStatusLine() {
        let lines = Self.lines(#"""
        ● Edited 1 file (main.swift)
        ────────────────────────────────────────
        >
        ────────────────────────────────────────
          ● Agent(research: Codebase Researcher)
        """#)
        let screen = agent.read(screen: lines)
        #expect(screen.activeAgents == ["Codebase Researcher"])
        #expect(screen.footer.isEmpty)
    }

    @Test func narrowSubagentApprovalHandlesWrappedHintBlockBarAndTallFooter() throws {
        let lines = Self.lines(#"""
        ● Ran 2 commands (ctrl+o to expand)

         ▏ self (Qwen4-35B-A3B Silver)
         ▏ needs approval for Bash
         ▏ ───────────────────────────────────
         ▏
         ▏ ● Bash(scp /tmp/eval.txt
         ▏ user@linux-04:~/eval.txt)
         ▏
         ▏ ctrl+k approve · alt+j
         ▏ manage
        ▸ Wait until the evals finish before
          updating the chart (alt+m to send immediately)
        ────────────────────────────────────────
        > Draft line one
          draft line two
        ────────────────────────────────────────
          ● Agent(self: Datacenter CUDA Sweep)
          ● Agent(self: Qwen4-35B-A3B Silver)
          ● [07:32:22] run_bench.sh running
          ● [07:35:10] perplexity.sh running
        ────────────────────────────────────────
         Press up to edit queued messages
        esc to cancel   auto · Gemini 4 Neon · high
        """#)
        let screen = agent.read(screen: lines)
        let prompt = try #require(screen.prompt)
        #expect(prompt.question == "self (Qwen4-35B-A3B Silver) needs approval for Bash")
        #expect(prompt.context == ["Bash", "scp /tmp/eval.txt user@linux-04:~/eval.txt"])
        #expect(prompt.options.map(\.label) == ["Approve", "Manage"])
        #expect(prompt.options.map(\.key) == ["C-k", "M-j"])
        #expect(agent.state(status: nil, screen: screen) == .needsYou)
        #expect(screen.activeAgents == ["Datacenter CUDA Sweep", "Qwen4-35B-A3B Silver"])
    }

    /// The input box as the app erases it after taking the queue back, from agy 1.5.32.
    @Test func readsTheInputBox() {
        let rule = String(repeating: "─", count: 80)
        let footer = "esc to cancel                                    auto · Gemini 4 Carbon · medium"
        let queued = ["○ Running (sleep 60) (ctrl+o to expand)", "⢿  Running command... 3s",
                      "▸ First queued: line one...", "▸ Second queued message (alt+m to send immediately)",
                      rule, ">", rule, "  Press up to edit queued messages\t\t auto · Gemini 4 Carbon · medium"]
        let agent = AntigravityPlugin()
        let waiting = agent.read(screen: queued)
        #expect(waiting.queued == ["First queued: line one…", "Second queued message"])
        #expect(waiting.input == "")

        let recalled = ["> Run the shell command", "", "⡿  Running command... 3s", rule,
                        "> First queued: line one",
                        "  line two of the first, which is long enough that it should wrap across the",
                        "  width of this terminal pane at least once",
                        "  Second queued message", rule, footer]
        #expect(agent.read(screen: recalled).input == """
            First queued: line one
            line two of the first, which is long enough that it should wrap across the
            width of this terminal pane at least once
            Second queued message
            """)
        #expect(agent.read(screen: ["no box here", footer]).input == nil)
    }

    @Test func aMessageLeftInTheBoxIsSeen() {
        let box = "Follow up for labs:\n\n> On iPhone and iPad, the default doesn't\ndraft"
        #expect(AgentInput.boxHolds(box, "Follow up for labs:\n\n> On iPhone and iPad, the default doesn't draft"))
        #expect(!AgentInput.boxHolds("", "Status?"))
        #expect(!AgentInput.boxHolds("Older text Status?", "Status?"))
    }

    @Test func aSubagentLineWithItsTaskReadsAsNameAndTask() {
        #expect(AntigravityScreen.parseActiveAgent("● Agent(self: M6 Metal Optimizer) · Gemini 4 Neon  Run tinyPyTorchParity on current release build · 2h18m44s")
                == "M6 Metal Optimizer: Run tinyPyTorchParity on current release build")
        #expect(AntigravityScreen.parseActiveAgent("● Agent(self: M6 Metal Optimizer) · Gemini 4 Neon  Generating · 2h18m7s") == "M6 Metal Optimizer")
        #expect(AntigravityScreen.parseActiveAgent("● Agent(self: GPU Kernel Optimize...") == "GPU Kernel Optimize…")
    }

    /// A line of Agent View: the list's side padded to the divider's column, as agy draws it.
    private func row(_ left: String, _ right: String, width: Int = 62) -> String {
        left.padding(toLength: width, withPad: " ", startingAt: 0) + "│ " + right
    }

    /// Agent View, from agy 1.5.40: the list on the left, the open conversation on the right,
    /// and another conversation waiting for an approval.
    @Test func agentViewReadsTheOpenConversationAndOneWaitingElsewhere() {
        let lines = [
            row(" ◆ Agent View                     ⚑ 1 needs you", " ◆ Editing AI Pitch Draft"),
            row("  ▾ Needs you  1", "─────────────────────────────────────"),
            row("  ◆ Execute Kernels In…  Approve: Editing update_doc…  1h", "Just pulled them."),
            row("", ""),
            row("  ▾ Working  1", "⣯  Reading file..."),
            row("› ● Editing AI Pitch Draft                     now", "─────────────────────────────────────"),
            row("", ">"),
            row("", "─────────────────────────────────────"),
            row(" ? all keys · alt+[ list", "esc to cancel   auto · Gemini Neon · high"),
        ]
        let screen = AntigravityScreen.read(lines)
        #expect(screen.working)
        #expect(screen.status == "Reading file…")
        #expect(screen.waiting == "Execute Kernels In…: Approve: Editing update_doc…")
        #expect(AntigravityPlugin().state(status: nil, screen: screen) == .needsYou)
    }

    /// A subagent's own Agent View inside the open conversation: its list waits on you.
    @Test func aNestedAgentViewIsReadToo() {
        let inner = { (l: String, r: String) in self.row(l, r, width: 30) }
        let lines = [
            row(" ◆ Agent View", inner(" ◆ Subagents", " ◆ Rival Quant Evaluator")),
            row("  ▾ Working  1", inner("  ▾ Needs you  1", "─────────────────────")),
            row("› ○ Execute Kernels Inkling", inner("  ◆ Rival Quant  Approve: Bash  2m", "")),
            row("", inner("", "⣯  Thinking...")),
            row("", inner("", "─────────────────────")),
            row("", inner("", ">")),
            row("", inner("", "─────────────────────")),
            row(" ? all keys", inner("", "esc to cancel   auto · Gemini Neon · high")),
        ]
        let screen = AntigravityScreen.read(lines)
        #expect(screen.working)
        #expect(screen.waiting == "Rival Quant: Approve: Bash")
    }

    /// Agent View on a narrow pane, from agy 1.5.40 at 74 columns: the list on top, the open
    /// conversation under it.
    @Test func aStackedAgentViewIsReadToo() {
        let lines = [
            " ◆ Agent View                                               ⚑ 1 needs you",
            "  ▾ Needs you  1",
            "  ◆ Execute Kernels Inkling …  Approve: Writing 2026-12-20-llm-riv…     4m",
            "  ▾ Unread  1",
            "  ● Editing AI Pitch Draft                                              1h",
            "  ▾ Recent  6",
            "›   Editing Text To Remove Shade                                       17m",
            "    8 older · ↓/enter to load more · / to search",
            " ? all keys · alt+] chat",
            "──────────────────────────────────────────────────────────────────────────",
            " ◆ Editing Text To Remove Shade",
            "  Want me to kill it, or leave it to finish?",
            "──────────────────────────────────────────────────────────────────────────",
            ">",
            "──────────────────────────────────────────────────────────────────────────",
            "? for shortcuts   auto · Gemini Neon · high · ⚑ 1 needs you · alt+[ agents",
        ]
        let screen = AntigravityScreen.read(lines)
        #expect(screen.waiting == "Execute Kernels Inkling …: Approve: Writing 2026-12-20-llm-riv…")
        #expect(!screen.working)
        #expect(screen.model == "Gemini Neon")
        #expect(AntigravityScreen.stackedView(Array(lines[10...])) == nil)
    }

    @Test func agentViewWithNothingWaitingNeedsNothing() {
        let lines = [
            row(" ◆ Agent View", " ◆ Execute Kernels Inkling Briefing"),
            row("  ▾ Working  1", "─────────────────────────────────────"),
            row("› ○ Execute Kernels Inkling Briefing           now", ""),
            row("", "⣯  Thinking..."),
            row("  ▾ Unread  2", "─────────────────────────────────────"),
            row("  ● Editing AI Pitch Draft                      1m", ">"),
            row("", "─────────────────────────────────────"),
            row(" ? all keys · alt+[ list", "esc to cancel   auto · Gemini Neon · high"),
        ]
        let screen = AntigravityScreen.read(lines)
        #expect(screen.working)
        #expect(screen.waiting == nil)
        #expect(AntigravityPlugin().state(status: nil, screen: screen) == .working)
    }

    @Test func aTableIsNotAnAgentView() {
        let table = (0..<8).map { "  model \($0)                  │ 42.1 tok/s │ 3.2 GB" }
        #expect(AntigravityScreen.splitView(table + [">", "esc to cancel"]) == nil)
    }
}
