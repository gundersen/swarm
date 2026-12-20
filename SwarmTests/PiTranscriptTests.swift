import Foundation
import Testing
@testable import Swarm

/// Pi session lines, read into the conversation's events.
struct PiTranscriptTests {
    private func events(_ lines: String...) -> [TranscriptEvent] {
        transcriptEvents(lines, parser: PiTranscriptParser())
    }

    @Test func userMessage() {
        let found = events(#"{"type":"message","id":"p1","timestamp":"2026-01-02T10:00:00.000Z","message":{"role":"user","content":[{"type":"text","text":"Hi Pi"}]}}"#)
        #expect(found == [.user("Hi Pi", images: [], id: "p1")])
    }

    @Test func assistantTextAndToolCall() {
        let found = events(#"{"type":"message","id":"p2","message":{"role":"assistant","content":[{"type":"text","text":"Reading it"},{"type":"toolCall","id":"t1","name":"read","arguments":{"path":"/a/b.swift"}}]}}"#)
        #expect(found.first == .assistant("Reading it", id: "p2-0"))
        let calls = toolCalls(in: found)
        #expect(calls.first?.id == "p2-1")
        #expect(calls.first?.call.summary == "Read b.swift")
        #expect(calls.first?.call.category == .read)
    }

    @Test func toolResultWithImage() {
        let found = events(#"{"type":"message","id":"p3","message":{"role":"toolResult","toolCallId":"t1","isError":true,"content":[{"type":"text","text":"no such file"},{"type":"image","data":"\#(pngBase64)","mimeType":"image/png"}]}}"#)
        #expect(found == [.toolResult("t1", text: "no such file", isError: true), .toolImages("t1", [pngData])])
    }

    @Test func userImage() {
        let found = events(#"{"type":"message","id":"p4","message":{"role":"user","content":[{"type":"image","data":"\#(pngBase64)","mimeType":"image/png"}]}}"#)
        #expect(found == [.user("", images: [pngData], id: "p4")])
    }

    /// `da serve` puts the next tool's name into the reply, as Pi saved it: a block of just the
    /// name, or the name glued to the end of a sentence.
    @Test func leakedToolNamesComeOff() {
        let alone = events(#"{"type":"message","id":"a","message":{"role":"assistant","content":[{"type":"thinking","thinking":"Find it."},{"type":"text","text":"bash"},{"type":"toolCall","id":"t1","name":"bash","arguments":{"command":"ls"}}]}}"#)
        #expect(!alone.contains { if case .assistant = $0 { true } else { false } })
        let glued = events(#"{"type":"message","id":"b","message":{"role":"assistant","content":[{"type":"text","text":"The folder has ~20 docs. Let me read them.read"},{"type":"toolCall","id":"t2","name":"read","arguments":{"path":"/a.md"}},{"type":"toolCall","id":"t3","name":"read","arguments":{"path":"/b.md"}}]}}"#)
        #expect(glued.first == .assistant("The folder has ~20 docs. Let me read them.", id: "b-0"))
        let meant = events(#"{"type":"message","id":"c","message":{"role":"assistant","content":[{"type":"text","text":"I'll check it with bash"},{"type":"toolCall","id":"t4","name":"bash","arguments":{"command":"ls"}}]}}"#)
        #expect(meant.first == .assistant("I'll check it with bash", id: "c-0"))
        let noCall = events(#"{"type":"message","id":"d","message":{"role":"assistant","content":[{"type":"text","text":"read"}]}}"#)
        #expect(noCall.first == .assistant("read", id: "d-0"))
    }

    @Test func searchAndListTools() {
        let found = events(#"{"type":"message","id":"s","message":{"role":"assistant","content":[{"type":"toolCall","id":"g","name":"grep","arguments":{"pattern":"TODO","path":"/src"}},{"type":"toolCall","id":"f","name":"find","arguments":{"pattern":"*.md"}},{"type":"toolCall","id":"l","name":"ls","arguments":{"path":"/src/docs"}}]}}"#)
        let calls = toolCalls(in: found).map(\.call)
        #expect(calls.map(\.summary) == ["Search for TODO", "Find *.md", "List docs"])
        #expect(calls.map(\.category) == [.search, .search, .read])
    }

    /// Context as Pi's footer counts it: the last reply's tokens over the model's window.
    @Test func contextFromTheLastReply() {
        let line = #"{"type":"message","message":{"role":"assistant","provider":"desert-ant","model":"inkling-2-mini","thinkingLevel":"medium","usage":{"input":28469,"output":138,"cacheRead":0,"cacheWrite":0}}}"#
        let models = #"{"providers":{"desert-ant":{"models":[{"id":"inkling-2-mini","contextWindow":32768}]}}}"#
        let usage = PiTranscripts.usage(fromSession: line + "\n@@\n" + models)
        #expect(usage?.contextPercent == 87)
        #expect(usage?.model == "inkling-2-mini")
        #expect(usage?.effort == "Medium")
        #expect(usage?.limits.isEmpty == true)
        // A built-in model isn't in models.json: no window, so no percentage.
        #expect(PiTranscripts.usage(fromSession: line + "\n@@\n{}")?.contextPercent == nil)
        #expect(PiTranscripts.usage(fromSession: "") == nil)
    }

    @Test func modelChange() {
        #expect(events(#"{"type":"model_change","modelId":"qwen3"}"#) == [.settings(model: "qwen3", effort: nil, permissions: nil)])
    }
}
