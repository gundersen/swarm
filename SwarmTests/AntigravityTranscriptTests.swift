import Foundation
import Testing
@testable import Swarm

/// Antigravity transcript lines, from transcript_full.jsonl as agy 1.5.27 wrote them, read into the
/// conversation's events.
struct AntigravityTranscriptTests {
    static let user = #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-09T19:37:17Z","content":"<USER_REQUEST>\nFix the bug in add in calc.py, then run python3 -c to check add(2, 3) == 5.\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nThe current local time is: 2026-12-09T20:37:17+01:00.\n</ADDITIONAL_METADATA>\n<USER_SETTINGS_CHANGE>\nThe user changed setting `Model Selection` from None to Gemini 4 Neon (High). No need to comment on this change if the user doesn't ask about it. If reporting what model you are, please use a human readable name instead of the exact string.\n</USER_SETTINGS_CHANGE>"}"#
    static let read = #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-09T19:37:17Z","model":"gemini-4-neon-high","input_tokens":9573,"cache_read_tokens":0,"output_tokens":53,"tool_calls":[{"name":"read_file","args":{"Path":"/Users/me/app/calc.py"}}]}"#
    static let readResult = #"{"step_index":2,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-09T19:37:20Z","content":"Created At: 2026-12-09T20:37:20+01:00\nCompleted At: 2026-12-09T20:37:21+01:00\nShowing lines 1-5 of 5\n1: def add(a, b):\n2:     return a - b\n3: \n4: def mul(a, b):\n5:     return a * b"}"#
    static let edit = #"{"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-09T19:37:21Z","model":"gemini-4-neon-high","input_tokens":2342,"cache_read_tokens":7353,"output_tokens":98,"tool_calls":[{"name":"edit_file","args":{"Path":"/Users/me/app/calc.py","Replacement":"def add(a, b):\n    return a + b","Target":"def add(a, b):\n    return a - b"}}]}"#
    static let editResult = #"{"step_index":4,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-09T19:37:29Z","content":"Created At: 2026-12-09T20:37:29+01:00\nCompleted At: 2026-12-09T20:37:41+01:00\nMade 1 replacement in /Users/me/app/calc.py starting at line 1 (+1/-1 lines)."}"#
    static let denied = #"{"step_index":9,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-09T19:39:23Z","model":"gemini-4-neon-high","input_tokens":2254,"cache_read_tokens":7927,"output_tokens":184,"tool_calls":[{"name":"run_command","args":{"CommandLine":"find . -not -path '*/.git*' -not -path '*/__pycache__*' -type f | sort | xargs wc -l","WaitMsBeforeAsync":5000,"toolSummary":"List repo files and line counts"}}]}"#
    static let deniedResult = #"{"step_index":10,"source":"MODEL","type":"GENERIC","status":"ERROR","error":"permission check failed for unsandboxed \"find . -not -path '*/.git*' -not -path '*/__pycache__*' -type f | sort | xargs wc -l\": user denied permission to run command:\nfind . -not -path '*/.git*' -not -path '*/__pycache__*' -type f | sort | xargs wc -l\nDo not attempt to circumvent this denial by rephrasing the command, using alternative tools/scripts (e.g. python, sh, curl), or accessing the same target resource. Proceed without performing this action.","created_at":"2026-12-09T19:39:26Z","content":"Created At: 2026-12-09T20:39:26+01:00\nCompleted At: 2026-12-09T20:39:36+01:00\nEncountered error in step execution: permission check failed for unsandboxed \"find . -not -path '*/.git*' -not -path '*/__pycache__*' -type f | sort | xargs wc -l\": user denied permission to run command:\nfind . -not -path '*/.git*' -not -path '*/__pycache__*' -type f | sort | xargs wc -l\nDo not attempt to circumvent this denial by rephrasing the command, using alternative tools/scripts (e.g. python, sh, curl), or accessing the same target resource. Proceed without performing this action."}"#
    static let steps = #"{"step_index":25,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-09T19:40:20Z","model":"gemini-4-neon-high","input_tokens":2683,"cache_read_tokens":11397,"output_tokens":256,"content":"Found that the latest stable Python release on python.org is **Python 3.15.3**. Next, I will check the git log as requested.","tool_calls":[{"name":"update_steps","args":{"steps":[{"status":"done","title":"Grep repo for 'def '"},{"status":"done","title":"List directory contents"},{"status":"done","title":"Create test_calc.py with pytest tests"},{"status":"done","title":"Search latest stable Python version"},{"status":"in_progress","title":"Check git log"},{"status":"pending","title":"Ask preferred test runner"}]}},{"name":"run_command","args":{"CommandLine":"git log --oneline","WaitMsBeforeAsync":5000,"toolSummary":"Check git log"}}]}"#
    static let stepsOK = #"{"step_index":26,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-09T19:40:24Z","content":"Created At: 2026-12-09T20:40:24+01:00\nCompleted At: 2026-12-09T20:40:25+01:00\nOK"}"#
    static let bgRunning = #"{"step_index":27,"source":"MODEL","type":"GENERIC","status":"RUNNING","created_at":"2026-12-09T19:40:24Z","content":"Created At: 2026-12-09T20:40:24+01:00\nTool is running as a background task with task id: aaaa0000-0000-4000-8000-000000000001/task-27\nTask Description: git log --oneline\nTask logs are available at: file:///Users/me/.gemini/antigravity-cli/brain/aaaa0000-0000-4000-8000-000000000001/.system_generated/tasks/task-27.log"}"#
    static let bgFinished = #"{"step_index":36,"source":"SYSTEM","type":"SYSTEM_MESSAGE","status":"DONE","created_at":"2026-12-09T19:40:53Z","content":"The following is a <SYSTEM_MESSAGE> not actually sent by the user. It is provided by the system as important information to pay attention to.\n\n<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-09T19:40:51Z sender=aaaa0000-0000-4000-8000-000000000001/task-34 priority=MESSAGE_PRIORITY_HIGH content=Task id \"aaaa0000-0000-4000-8000-000000000001/task-34\" finished with result:\nDuration: 7s\nCommand exited with code 0.\n\nCommand output:\n5c6530a (HEAD -> main) init\r\n\nLog: file:///Users/me/.gemini/antigravity-cli/brain/aaaa0000-0000-4000-8000-000000000001/.system_generated/tasks/task-34.log\n</SYSTEM_MESSAGE>"}"#
    static let ask = #"{"step_index":37,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-09T19:40:53Z","model":"gemini-4-neon-high","input_tokens":2579,"cache_read_tokens":13913,"output_tokens":404,"content":"Checked the git log and found one commit: `5c6530a (HEAD -> main) init`. Next, I will ask which test runner you prefer.","tool_calls":[{"name":"update_steps","args":{"steps":[{"status":"done","title":"Grep repo for 'def '"},{"status":"done","title":"List directory contents"},{"status":"done","title":"Create test_calc.py with pytest tests"},{"status":"done","title":"Search latest stable Python version"},{"status":"done","title":"Check git log"},{"status":"in_progress","title":"Ask preferred test runner"}]}},{"name":"ask_question","args":{"questions":[{"is_multi_select":false,"options":["(Recommended) pytest","unittest (standard library)","nose2"],"question":"Which Python test runner do you prefer for this project?"}]}}]}"#
    static let askOK = #"{"step_index":38,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-09T19:41:08Z","content":"Created At: 2026-12-09T20:41:08+01:00\nCompleted At: 2026-12-09T20:41:09+01:00\nOK"}"#
    static let answer = #"{"step_index":39,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-09T19:41:08Z","content":"Created At: 2026-12-09T20:41:08+01:00\nCompleted At: 2026-12-09T20:41:23+01:00\nDuration: 14s\nA1: unittest (standard library)"}"#
    static let search = #"{"step_index":22,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-09T19:40:15Z","model":"gemini-4-neon-high","input_tokens":2468,"cache_read_tokens":10978,"output_tokens":257,"content":"Created [test_calc.py](file:///Users/me/app/test_calc.py) with two pytest tests covering `add` and `mul`. Next, I will search the web for the latest stable Python version.","tool_calls":[{"name":"update_steps","args":{"steps":[{"status":"done","title":"Grep repo for 'def '"},{"status":"done","title":"List directory contents"},{"status":"done","title":"Create test_calc.py with pytest tests"},{"status":"in_progress","title":"Search latest stable Python version"},{"status":"pending","title":"Check git log"},{"status":"pending","title":"Ask preferred test runner"}]}},{"name":"search_web","args":{"domain":"python.org","query":"latest stable Python release version python.org downloads"}}]}"#
    static let multiEdit = #"{"step_index":7,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-09T19:45:14Z","model":"gemini-4-neon-high","input_tokens":2249,"cache_read_tokens":10542,"output_tokens":582,"thinking":"Initial assumption was that standard file system exploration","tool_calls":[{"name":"edit_file","args":{"Edits":[{"Replacement":"def add(a, b):\n    \"\"\"Return the sum of a and b.\"\"\"\n    return a + b","Target":"def add(a, b):\n    return a + b"},{"Replacement":"def mul(a, b):\n    \"\"\"Return the product of a and b.\"\"\"\n    return a * b","Target":"def mul(a, b):\n    return a * b"}],"Path":"/Users/me/app/calc.py"}}]}"#
    static let subagent = #"{"step_index":9,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-09T19:45:20Z","model":"gemini-4-neon-high","input_tokens":2680,"cache_read_tokens":10742,"output_tokens":772,"thinking":"Target file modified via batch edits. Initiating a subagent ","tool_calls":[{"name":"read_file","args":{"Path":"/Users/me/app/calc.py"}},{"name":"invoke_subagent","args":{"Prompt":"Review /Users/me/app/calc.py for correctness, docstrings, code style, type safety, and edge cases. Do not modify any files. Return a concise summary of your findings.","Role":"Code Reviewer","TypeName":"research"}}]}"#
    static let subReadResult = #"{"step_index":10,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-09T19:45:27Z","content":"Created At: 2026-12-09T20:45:27+01:00\nCompleted At: 2026-12-09T20:45:28+01:00\nShowing lines 1-7 of 7\n1: def add(a, b):\n2:     \"\"\"Return the sum of a and b.\"\"\"\n3:     return a + b\n4: \n5: def mul(a, b):\n6:     \"\"\"Return the product of a and b.\"\"\"\n7:     return a * b"}"#
    static let subagentStarted = #"{"step_index":11,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-09T19:45:28Z","content":"Created At: 2026-12-09T20:45:28+01:00\nCompleted At: 2026-12-09T20:45:28+01:00\nCreated the following subagent:\n{\n  \"conversationId\":  \"bbbb0000-0000-4000-8000-000000000002\",\n  \"logAbsoluteUri\":  \"file:///Users/me/.gemini/antigravity-cli/brain/bbbb0000-0000-4000-8000-000000000002/.system_generated/logs/transcript.jsonl\",\n  \"workspaceUris\":  [\n    \"file:///Users/me/app\"\n  ]\n}\nThe subagent will send you a message when it has completed its task or requires guidance. There is no need to poll for its response."}"#
    static let subagentReport = #"{"step_index":13,"source":"SYSTEM","type":"SYSTEM_MESSAGE","status":"DONE","created_at":"2026-12-09T19:45:52Z","content":"The following is a <SYSTEM_MESSAGE> not actually sent by the user. It is provided by the system as important information to pay attention to.\n\n<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-09T19:45:52Z sender=bbbb0000-0000-4000-8000-000000000002 priority=MESSAGE_PRIORITY_HIGH content=Review of `/Users/me/app/calc.py` (7 lines):\n\n**Correctness**\n- `add(a, b)` and `mul(a, b)` are functionally correct for standard numeric inputs (`a + b`, `a * b`).\n\n**Docstrings**\n- Both functions have concise, PEP 257–compliant one-line docstrings (imperative mood, trailing period).\n- No module-level docstring (minor, recommended by PEP 257).\n\n**Code Style (PEP 8)**\n- **Violation (E302):** Only 1 blank line separates top-level functions `add` (lines 1–3) and `mul` (lines 5–7); PEP 8 requires 2 blank lines between top-level definitions (note: `test_calc.py` uses 2).\n- Indentation, operator spacing, naming, and trailing EOF newline are all clean.\n\n**Type Safety**\n- No type annotations on parameters or return values. Adding annotations (e.g., `float` or `int | float`, or a numeric `TypeVar`/overloads if preserving `int` vs `float`/`Decimal` return types matters) would enable static type checking.\n\n**Edge Cases**\n- **Duck-typed non-numerics:** Without type/runtime guards, `add(\"a\", \"b\")` / `add([1], [2])` concatenate sequences and `mul(\"a\", 3)` repeats sequences; `bool` behaves as `int` (`add(True, True) == 2`). Incompatible types (e.g., `None`, `Decimal` + `float`, `mul(\"a\", \"b\")`) raise `TypeError\n</SYSTEM_MESSAGE>"}"#

    private func events(_ lines: String...) -> [TranscriptEvent] {
        transcriptEvents(lines, parser: AntigravityTranscriptParser())
    }

    @Test func yourMessageWithoutItsWrapping() {
        let found = events(Self.user)
        #expect(found.contains(.user("Fix the bug in add in calc.py, then run python3 -c to check add(2, 3) == 5.", images: [], id: "s0")))
        #expect(found.contains(.settings(model: "Gemini 4 Neon", effort: "High", permissions: nil)))
    }

    @Test func resultsPairWithTheirCallsInTurn() {
        let found = events(Self.read, Self.readResult, Self.edit, Self.editResult)
        let calls = toolCalls(in: found)
        #expect(calls.map(\.call.summary) == ["Read calc.py", "Edit calc.py"])
        #expect(calls[1].call.edits == [.init(old: "def add(a, b):\n    return a - b", new: "def add(a, b):\n    return a + b")])
        #expect(found.contains(.toolResult("s1-0", text: "Showing lines 1-5 of 5\n1: def add(a, b):\n2:     return a - b\n3: \n4: def mul(a, b):\n5:     return a * b", isError: false)))
        #expect(found.contains(.toolResult("s3-0", text: "Made 1 replacement in /Users/me/app/calc.py starting at line 1 (+1/-1 lines).", isError: false)))
        #expect(found.contains(.settings(model: "Gemini 4 Neon", effort: "High", permissions: nil)))
    }

    @Test func aDeniedCommandIsAnError() {
        let found = events(Self.denied, Self.deniedResult)
        #expect(toolCalls(in: found).first?.call.category == .command)
        guard case .toolResult("s9-0", let text, true)? = found.last else { Issue.record("no error result: \(found)"); return }
        #expect(text.contains("user denied permission"))
        #expect(!text.contains("Do not attempt"))
    }

    @Test func stepsBecomeThePlanAndABackgroundCommandATask() {
        let found = events(Self.steps, Self.stepsOK, Self.bgRunning)
        let plan = found.compactMap { if case .plan(let todos) = $0 { todos } else { nil } }.first
        #expect(plan?.count == 6)
        #expect(plan?[4].status == .inProgress)
        #expect(plan?[0].status == .completed)
        // The plan's own call shows as the plan strip, not a step.
        #expect(toolCalls(in: found).map(\.call.name) == ["run_command"])
        #expect(found.contains(.toolResult("s25-1", text: "Running in the background", isError: false)))
        #expect(found.contains { if case .backgroundTask("aaaa0000-0000-4000-8000-000000000001/task-27", let u) = $0 { u.status == .running && u.kind == .shell } else { false } })
    }

    @Test func aBackgroundCommandFinishes() {
        let found = events(Self.bgFinished)
        #expect(found.contains { if case .backgroundTask("aaaa0000-0000-4000-8000-000000000001/task-34", let u) = $0 { u.status == .completed } else { false } })
    }

    @Test func commandResultsStripBoilerplateAndFlagNonZeroExit() {
        let ok = AntigravityTranscriptParser.parsedResult(
            "Created At: 2026-12-09T21:13:36+01:00\nCompleted At: 2026-12-09T21:13:36+01:00\nCommand exited with code 0.\n\nCommand output:\ntotal 0\r\nREADME.md\r\n",
            status: "DONE", error: nil)
        #expect(ok.text == "total 0\nREADME.md")
        #expect(!ok.isError)

        let sandboxFail = AntigravityTranscriptParser.parsedResult(
            "Created At: 2026-12-09T21:14:12+01:00\nCompleted At: 2026-12-09T21:14:15+01:00\nCommand exited with code 1.\n\nThere were sandbox errors that may or may not be related to the failure. If you think the failure is because of running in the sandbox, you can run the command again with `BypassSandbox` set to true to request explicit user permission.\n\nCommand output:\nopen config.yml: operation not permitted\r\n",
            status: "DONE", error: nil)
        #expect(sandboxFail.text == "open config.yml: operation not permitted")
        #expect(sandboxFail.isError)

        let truncated = AntigravityTranscriptParser.parsedResult(
            "Created At: 2026-12-09T21:14:19+01:00\nCompleted At: 2026-12-09T21:14:28+01:00\nThe tool's output was truncated due to being too long. You can find the full output in a file at file:///tmp/output.txt.\n\nHere is a preview with the middle of the output truncated:\nCommand exited with code 0.\n\nCommand output:\n[{\"number\": 1}]\r\n",
            status: "DONE", error: nil)
        #expect(truncated.text == "[{\"number\": 1}]")
        #expect(!truncated.isError)

        let silentFail = AntigravityTranscriptParser.parsedResult(
            "Created At: 2026-12-09T21:14:19+01:00\nCommand exited with code 2.\n\nNo output from the command.",
            status: "DONE", error: nil)
        #expect(silentFail.text == "Exited with code 2")
        #expect(silentFail.isError)

        let taskLog = AntigravityTranscriptParser.parsedResult(
            "Created At: 2026-12-09T21:13:53+01:00\nTask: id/task-4\nStatus: DONE\nLog: file:///tmp/task-4.log\nLog output:\nfatal: bad config\r\n\nLast progress: 3s ago",
            status: "DONE", error: nil)
        #expect(taskLog.text == "fatal: bad config")
        #expect(!taskLog.isError)
    }

    @Test func commandUsesToolSummaryAndBackgroundCompletionUpdatesItsResult() {
        let finished27 = Self.bgFinished.replacingOccurrences(of: "task-34", with: "task-27")
        let found = events(Self.steps, Self.stepsOK, Self.bgRunning, finished27)
        #expect(toolCalls(in: found).first?.call.summary == "Check git log")
        #expect(found.contains(.toolResult("s25-1", text: "5c6530a (HEAD -> main) init", isError: false)))

        let check = AntigravityTranscriptParser.call(name: "manage_task", args: ["Action": "status", "TaskId": "t1"], id: "s7-0")
        #expect(check.summary == "Check a background task")
    }

    @Test func aQuestionAndItsAnswer() {
        let found = events(Self.ask, Self.askOK, Self.answer)
        let ask = toolCalls(in: found).first { $0.call.name == "ask_question" }
        #expect(ask?.call.category == .question)
        #expect(ask?.call.questions.map(\.text) == ["Which Python test runner do you prefer for this project?"])
        #expect(found.contains(.toolResult("s37-1", text: "A1: unittest (standard library)", isError: false)))
        let source = AntigravityTranscripts()
        let answered = source.answers(inResult: "A1: unittest (standard library)", to: ask?.call.questions ?? [])
        #expect(answered.first?.answer == "unittest (standard library)")
    }

    @Test func severalEditsInOneCall() {
        let edit = toolCalls(in: events(Self.multiEdit)).first?.call
        #expect(edit?.edits.count == 2)
        #expect(edit?.edits.first?.new.contains("Return the sum of a and b.") == true)
    }

    @Test func thinkingShowsBeforeToolCallsAndRewritesLinks() {
        let found = events(Self.multiEdit)
        let thoughtIndex = found.firstIndex {
            if case .thinking("Initial assumption was that standard file system exploration", id: "s7-thinking") = $0 { true } else { false }
        }
        let toolIndex = found.firstIndex { if case .tool = $0 { true } else { false } }
        #expect(thoughtIndex != nil)
        #expect(toolIndex != nil)
        #expect((thoughtIndex ?? .max) < (toolIndex ?? 0))

        let withLink = #"{"step_index":12,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-09T19:45:30Z","thinking":"Checking [calc.py](file:///Users/me/app/calc.py#L1-L2)\n\n"}"#
        #expect(events(withLink).contains(.thinking("Checking `/Users/me/app/calc.py`", id: "s12-thinking")))

        let blank = #"{"step_index":13,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-09T19:45:31Z","thinking":"   \n  "}"#
        #expect(!events(blank).contains { if case .thinking = $0 { true } else { false } })
    }

    @Test func aWebSearch() {
        let search = toolCalls(in: events(Self.search)).first { $0.call.name == "search_web" }?.call
        #expect(search?.category == .web)
        #expect(search?.summary == "Search the web for latest stable Python release version python.org downloads")
    }

    @Test func aSubagentAndItsReport() {
        let found = events(Self.subagent, Self.subReadResult, Self.subagentStarted, Self.subagentReport)
        let agent = toolCalls(in: found).first { $0.call.name == "invoke_subagent" }?.call
        #expect(agent?.category == .agent)
        #expect(agent?.summary == "Code Reviewer")
        #expect(found.contains { if case .backgroundTask("bbbb0000-0000-4000-8000-000000000002", let u) = $0 { u.kind == .agent && u.status == .running } else { false } })
        let report = found.compactMap { if case .report(let text, let from, _) = $0 { (text, from) } else { nil } }.first
        #expect(report?.1 == "Code Reviewer")
        #expect(report?.0.hasPrefix("Review of `/Users/me/app/calc.py`") == true)
        #expect(found.contains { if case .backgroundTask("bbbb0000-0000-4000-8000-000000000002", let u) = $0 { u.status == .completed } else { false } })
    }

    @Test func fileLinksBecomePaths() {
        #expect(AntigravityTranscriptParser.plainLinks("Fixed [calc.py](file:///Users/me/app/calc.py#L1-L2) now")
                == "Fixed `/Users/me/app/calc.py` now")
        #expect(AntigravityTranscriptParser.plainLinks("See [doc](file:///Users/me/Mobile%20Documents/iCloud~md~obsidian/My%20Note.md)")
                == "See `/Users/me/Mobile Documents/iCloud~md~obsidian/My Note.md`")
    }

    @Test func modelNames() {
        #expect(AntigravityTranscriptParser.model(slug: "gemini-4-neon-xhigh") == ("Gemini 4 Neon", "XHigh"))
        #expect(AntigravityTranscriptParser.model(slug: "claude-opus-5-5-medium") == ("Claude Opus 5.5", "Medium"))
        #expect(AntigravityTranscriptParser.model(slug: "gemini-pro-orchestrator-neon") == ("Orchestrator (Neon)", nil))
    }

    @Test func planUsage() throws {
        let out = #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.75,"reset_time":"2026-12-16T19:34:34Z"},{"id":"gemini-5h","window":"5h","remaining_fraction":0.4,"reset_time":"2026-12-10T00:34:34Z"}]},{"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","window":"weekly","remaining_fraction":1},{"id":"3p-5h","window":"5h","remaining_fraction":0.9}]}]}}}"#
            + "\n@@\n" + Self.read
        let usage = try #require(AntigravityTranscripts.usage(from: out))
        #expect(usage.model == "Gemini 4 Neon")
        #expect(usage.effort == "High")
        #expect(usage.limits.map(\.percent) == [25, 60, 0, 10])
        #expect(usage.limits[1].label == "5-hour")
        #expect(usage.limits[3].label == "5-hour · Claude and GPT")
        #expect(usage.tightest?.percent == 60)
    }

    @Test func backgroundTasksSettleOnCancelTimerKillAndSubagentReport() {
        let canceled = #"{"step_index":40,"source":"SYSTEM","type":"SYSTEM_MESSAGE","status":"DONE","created_at":"2026-12-09T21:36:53Z","content":"<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-09T21:36:53Z sender=conv/task-447 priority=MESSAGE_PRIORITY_LOW content=Task id \"conv/task-447\" was canceled with result:\nTool execution was canceled\n</SYSTEM_MESSAGE>"}"#
        let fired = #"{"step_index":41,"source":"SYSTEM","type":"SYSTEM_MESSAGE","status":"DONE","created_at":"2026-12-09T21:37:00Z","content":"<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-09T21:37:00Z sender=conv/task-692 priority=MESSAGE_PRIORITY_HIGH content=Check build result\n</SYSTEM_MESSAGE>"}"#
        let stillRunning = #"{"step_index":42,"source":"SYSTEM","type":"SYSTEM_MESSAGE","status":"DONE","created_at":"2026-12-09T21:38:00Z","content":"<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-09T21:38:00Z sender=conv/task-700 priority=MESSAGE_PRIORITY_HIGH content=Background command is still running after 240s\n</SYSTEM_MESSAGE>"}"#
        let orphanSubagent = #"{"step_index":43,"source":"SYSTEM","type":"SYSTEM_MESSAGE","status":"DONE","created_at":"2026-12-09T21:39:00Z","content":"<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-09T21:39:00Z sender=cccc0000-0000-4000-8000-000000000003 priority=MESSAGE_PRIORITY_HIGH content=Done\n</SYSTEM_MESSAGE>"}"#

        let found = events(canceled, fired, stillRunning, orphanSubagent)
        #expect(found.contains { if case .backgroundTask("conv/task-447", let u) = $0 { u.status == .stopped } else { false } })
        #expect(found.contains { if case .backgroundTask("conv/task-692", let u) = $0 { u.status == .completed } else { false } })
        #expect(found.contains { if case .backgroundTask("conv/task-700", let u) = $0 { u.status == .running } else { false } })
        #expect(found.contains { if case .backgroundTask("cccc0000-0000-4000-8000-000000000003", let u) = $0 { u.status == .completed } else { false } })

        #expect(BackgroundTasksButton.summary(count: 1, footer: ["● [06:31:09] DERIVED=.build/dd-sim scripts/test.sh running"],
                                              runningTitles: ["Run unit tests"]) == "1 in background · Run unit tests")
        #expect(BackgroundTasksButton.summary(count: 1, footer: ["● [06:31:09] scripts/test.sh running"])
                == "1 in background · scripts/test.sh")
    }

    @Test func manageSubagentsDoesNotSpawnPhantomAgentAndExtractsSubagentLog() {
        let invoke = #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-10T10:00:00Z","tool_calls":[{"name":"invoke_subagent","args":{"Role":"Audio Ports Lead","TypeName":"self","Prompt":"Check audio"}}]}"#
        let invokeResult = #"{"step_index":2,"source":"USER","type":"GENERIC","status":"DONE","created_at":"2026-12-10T10:00:01Z","content":"{\"conversationId\":\"aaaa1111-0000-4000-8000-000000000001\",\"logAbsoluteUri\":\"file:///tmp/brain/aaaa/transcript.jsonl\"}"}"#
        let listCall = #"{"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-10T10:01:00Z","tool_calls":[{"name":"manage_subagents","args":{"Action":"list"}}]}"#
        let listResult = #"{"step_index":4,"source":"USER","type":"GENERIC","status":"DONE","created_at":"2026-12-10T10:01:01Z","content":"[{\"conversationId\":\"aaaa1111-0000-4000-8000-000000000001\",\"state\":\"running\"}]"}"#
        let killCall = #"{"step_index":5,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-10T10:02:00Z","tool_calls":[{"name":"manage_subagents","args":{"Action":"kill","ConversationIds":["aaaa1111-0000-4000-8000-000000000001"]}}]}"#
        let killResult = #"{"step_index":6,"source":"USER","type":"GENERIC","status":"DONE","created_at":"2026-12-10T10:02:01Z","content":"Killed 1 subagent"}"#

        let found = events(invoke, invokeResult, listCall, listResult, killCall, killResult)
        let started = found.compactMap { event -> BackgroundTask.Update? in
            if case .backgroundTask("aaaa1111-0000-4000-8000-000000000001", let u) = event, u.status == .running { return u }
            return nil
        }
        #expect(started.count == 1)
        #expect(started.first?.title == "Audio Ports Lead")
        #expect(started.first?.outputFile == "/tmp/brain/aaaa/transcript.jsonl")
        #expect(found.contains { if case .backgroundTask("aaaa1111-0000-4000-8000-000000000001", let u) = $0 { u.status == .stopped } else { false } })
    }

    @Test func subagentListSendMessageCheckpointAndOrphanReportAreTracked() {
        let agentID = "bbbb2222-0000-4000-8000-000000000002"
        let orphanID = "cccc3333-0000-4000-8000-000000000003"
        let checkpoint = ##"{"step_index":10,"source":"SYSTEM","type":"CHECKPOINT","status":"DONE","created_at":"2026-12-10T10:00:00Z","content":"# Running Background Tasks\n{\"taskId\":\"conv/task-99\",\"toolName\":\"run_command\",\"toolSummary\":\"Build release\",\"logUri\":\"file:///tmp/task-99.log\"}\n# Subagents (1 total)\n{\"spec\":{\"typeName\":\"self\",\"role\":\"Kernel Optimizer\"},\"result\":{\"conversationId\":\"bbbb2222-0000-4000-8000-000000000002\",\"logAbsoluteUri\":\"file:///tmp/brain/bbbb/transcript.jsonl\"},\"running\":true}"}"##
        let listCall = #"{"step_index":11,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-10T10:01:00Z","tool_calls":[{"name":"manage_subagents","args":{"Action":"list"}}]}"#
        let listIdle = #"{"step_index":12,"source":"USER","type":"GENERIC","status":"DONE","created_at":"2026-12-10T10:01:01Z","content":"You have 1 active subagent(s):\n[{\"role\":\"Kernel Optimizer\",\"type\":\"self\",\"conversationId\":\"bbbb2222-0000-4000-8000-000000000002\",\"transcript\":\"file:///tmp/brain/bbbb/transcript.jsonl\",\"state\":\"idle\"}]"}"#
        let sendMsg = #"{"step_index":13,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-10T10:02:00Z","tool_calls":[{"name":"send_message","args":{"Recipient":"bbbb2222-0000-4000-8000-000000000002","Message":"Run phase 2"}}]}"#
        let sendOk = #"{"step_index":14,"source":"USER","type":"GENERIC","status":"DONE","created_at":"2026-12-10T10:02:01Z","content":"Message sent"}"#
        let orphanReport = #"{"step_index":15,"source":"SYSTEM","type":"SYSTEM_MESSAGE","status":"DONE","created_at":"2026-12-10T10:03:00Z","content":"<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-10T10:03:00Z sender=cccc3333-0000-4000-8000-000000000003 priority=MESSAGE_PRIORITY_HIGH content=All checks green\n</SYSTEM_MESSAGE>"}"#

        let found = events(checkpoint, listCall, listIdle, sendMsg, sendOk, orphanReport)
        #expect(found.contains { if case .backgroundTask("conv/task-99", let u) = $0 { u.title == "Build release" && u.status == .running && u.outputFile == "/tmp/task-99.log" } else { false } })
        let agentUpdates = found.compactMap { event -> BackgroundTask.Update? in
            if case .backgroundTask(agentID, let u) = event { return u }
            return nil
        }
        #expect(agentUpdates.map(\.status) == [.running, .completed, .running])
        #expect(agentUpdates.first?.title == "Kernel Optimizer")
        #expect(agentUpdates.first?.outputFile == "/tmp/brain/bbbb/transcript.jsonl")
        #expect(found.contains { if case .backgroundTask(orphanID, let u) = $0 { u.status == .completed } else { false } })
        #expect(found.contains { if case .report(let text, let from, _) = $0 { text == "All checks green" && from == nil } else { false } })

        let tsv = """
        bbbb2222-0000-4000-8000-000000000002\tagent\trunning\tKernel Optimizer\t/tmp/brain/bbbb/transcript.jsonl\t2026-12-10T10:00:00Z
        conv/task-99\tbash\tcompleted\tBuild release\t/tmp/task-99.log\t2026-12-10T10:01:00Z
        """
        let parsed = AntigravityTranscripts.parseBackgroundTasks(tsv)
        #expect(parsed.count == 2)
        #expect(parsed[0].id == agentID && parsed[0].update.kind == .agent && parsed[0].update.status == .running && parsed[0].update.title == "Kernel Optimizer")
        #expect(parsed[1].id == "conv/task-99" && parsed[1].update.kind == .shell && parsed[1].update.status == .completed)
    }

    /// A timer set to fire on any news, as agy 1.5.40 writes it: cancelled without a word when
    /// news comes first, so it ends once its time has passed.
    @Test func aTimerPastItsTimeHasEnded() {
        let schedule = #"{"step_index":40,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-19T13:54:48Z","tool_calls":[{"name":"schedule","args":{"DurationSeconds":90,"Prompt":"Check the build.","TimerCondition":"any"}}]}"#
        let running = #"{"step_index":41,"source":"MODEL","type":"GENERIC","status":"RUNNING","created_at":"2026-12-19T13:54:48Z","content":"Created At: 2026-12-19T14:54:48+01:00\nTool is running as a background task with task id: conv/task-41\nTask Description: Timer: 1m 30s, Prompt: Check the build."}"#
        let early = #"{"step_index":42,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-19T13:55:00Z","content":"<USER_REQUEST>\nAnd the tests?\n</USER_REQUEST>"}"#
        let later = #"{"step_index":43,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-19T13:57:00Z","content":"<USER_REQUEST>\nStatus?\n</USER_REQUEST>"}"#
        let statuses = { (lines: [String]) in
            transcriptEvents(lines, parser: AntigravityTranscriptParser()).compactMap { event -> BackgroundTask.Status? in
                if case .backgroundTask("conv/task-41", let u) = event { u.status } else { nil }
            }
        }
        #expect(statuses([schedule, running, early]) == [.running])
        #expect(statuses([schedule, running, early, later]) == [.running, .completed])
        #expect(AntigravityTranscriptParser.timerLength(in: "Task Description: Timer: 2m 30s, Prompt: x") == 150)
    }

    @Test func theStatusBarCountsSubagentsAndTasks() {
        let s = AntigravityScreen.settings(statusLine: "esc to cancel     auto · Gemini Neon · high · 1 subagent(s) · 2 task(s) · /tasks")
        #expect(s.model == "Gemini Neon")
        #expect(s.effort == "High")
        #expect(s.backgroundCount == 3)
        #expect(AntigravityScreen.settings(statusLine: "esc to cancel     auto · Gemini Neon · high · 1 subagent · /agents").backgroundCount == 1)
    }
}
