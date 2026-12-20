import Foundation
import Testing
@testable import Swarm

/// The reader's thread: items joined up, history in front, and what lines bring besides items.
struct TranscriptThreadTests {
    private func thread() -> TranscriptThread { TranscriptThread(source: ClaudeTranscripts()) }

    @Test func resultJoinsItsCall() {
        var t = thread()
        _ = t.append([.tool(toolCall("t1"), id: "i1"), .toolResult("t1", text: "ok", isError: false)], imagesIn: nil)
        guard case .tool(let call) = t.items.first?.kind else { Issue.record("no call"); return }
        #expect(call.result == "ok")
        #expect(t.blocks.all.count == 1)
    }

    @Test func thinkingFoldsIntoStepsInOrder() {
        var t = thread()
        _ = t.append([.thinking("Inspecting files", id: "s1-thinking"), .tool(toolCall("t1"), id: "s1-0")], imagesIn: nil)
        #expect(t.blocks.all.map(\.id) == ["s1-thinking"])
        guard case .tools(let calls) = t.blocks.all.first?.content else { Issue.record("not a tools block"); return }
        #expect(calls.map(\.id) == ["s1-thinking", "t1"])
        #expect(calls[0].category == .thinking)
        #expect(calls[0].detail == "Inspecting files")
    }

    /// The first window can start between a call and its result: the call comes in later, with
    /// earlier history, and takes the result kept for it.
    @Test func resultReadBeforeItsCall() {
        var t = thread()
        _ = t.append([.toolResult("t1", text: "done", isError: true), .toolImages("t1", [pngData]),
                      .assistant("After", id: "a")], imagesIn: nil)
        _ = t.prepend([.tool(toolCall("t1"), id: "i1")], imagesIn: nil)
        #expect(t.items.map(\.id) == ["i1", "a"])
        guard case .tool(let call) = t.items.first?.kind else { Issue.record("no call"); return }
        #expect(call.result == "done")
        #expect(call.isError)
        #expect(call.images == [pngData])
        #expect(t.blocks.all == ChatBlock.group(t.items))
    }

    @Test func historyNeverOverridesNewerDetails() {
        var t = thread()
        let todo = Todo(id: 0, content: "Now", status: .inProgress)
        _ = t.append([.title("New title"), .plan([todo]), .workingDirectory("/new")], imagesIn: nil)
        _ = t.prepend([.title("Old title"), .plan([Todo(id: 0, content: "Then", status: .completed)]),
                       .workingDirectory("/old")], imagesIn: nil)
        #expect(t.title == "New title")
        #expect(t.todos == [todo])
        #expect(t.agentFolder == "/new")
    }

    @Test func historyFillsMissingTitle() {
        var t = thread()
        _ = t.append([.assistant("Hi", id: "a")], imagesIn: nil)
        _ = t.prepend([.title("Older"), .title("Old")], imagesIn: nil)
        #expect(t.title == "Old")
    }

    @Test func onlyLiveLinesBringArrivals() {
        var t = thread()
        let live = t.append([.user("Hello", images: [pngData], id: "u1"), .imageSource("/tmp/a.png")], imagesIn: nil)
        #expect(live.arrivals == [.message(id: "u1", text: "Hello", images: 1), .imageSource("/tmp/a.png")])
        let history = t.prepend([.user("Earlier", images: [], id: "u0")], imagesIn: nil)
        #expect(history.arrivals.isEmpty)
    }

    @Test func answerToQuestionIsAnArrival() {
        var t = thread()
        let question = toolCall("q", name: "AskUserQuestion", category: .question)
        let news = t.append([.tool(question, id: "i"), .toolResult("q", text: "Use the second", isError: false)], imagesIn: nil)
        #expect(news.arrivals == [.answer("Use the second")])
    }

    @Test func settingsKeepTheLatestOfEach() {
        var t = thread()
        let news = t.append([.settings(model: "a", effort: "Low", permissions: nil),
                             .settings(model: "b", effort: nil, permissions: "p")], imagesIn: nil)
        #expect(news.settings == TranscriptSettings(model: "b", effort: "Low", permissions: "p"))
    }

    @Test func tasksMergeAndSort() {
        var t = thread()
        let start = Date.now.addingTimeInterval(-60)
        _ = t.append([.backgroundTask("b", .init(kind: .shell, title: "Build", status: .running, at: start)),
                      .backgroundTask("a", .init(kind: .agent, title: "Review", status: .running, at: start.addingTimeInterval(10))),
                      .backgroundTask("b", .init(status: .completed, at: start.addingTimeInterval(20)))], imagesIn: nil)
        #expect(t.runningTasks.map(\.id) == ["a"])
        #expect(t.finishedTasks.map(\.id) == ["b"])
        // History read later holds the start: a finished task stays finished.
        t.merge([(id: "b", update: .init(status: .running, at: start.addingTimeInterval(-5)))])
        #expect(t.finishedTasks.first?.status == .completed)
        #expect(t.finishedTasks.first?.startedAt == start.addingTimeInterval(-5))
    }

    @Test func resetKeepsDetailsOfTheSameTranscript() {
        var t = thread()
        _ = t.append([.title("T"), .assistant("Hi", id: "a")], imagesIn: nil)
        let version = t.blocks.version
        t.reset(keepingDetails: true)
        #expect(t.items.isEmpty && t.blocks.all.isEmpty)
        #expect(t.blocks.version > version)
        #expect(t.title == "T")
        t.reset(keepingDetails: false)
        #expect(t.title == nil)
    }

    @Test func standInsPointAtTheTranscript() throws {
        var t = thread()
        let standIn = try #require(TranscriptImage.data(base64: TranscriptImage.standInPrefix + "120:4000"))
        _ = t.append([.user("", images: [standIn], id: "u")], imagesIn: "/t.jsonl")
        guard case .user(_, let images) = t.items.first?.kind else { Issue.record("no message"); return }
        #expect(images.first.flatMap(TranscriptImage.ref(in:))?.path == "/t.jsonl")
    }
}
