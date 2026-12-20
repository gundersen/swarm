#if DEBUG
import Foundation
import SwiftUI

/// A made-up transcript read on the main actor, for demo mode, which has no host to follow.
struct DemoTranscript {
    private var thread: TranscriptThread
    private let parser: any TranscriptParser
    private var version = 0

    init(source: any TranscriptSource) {
        thread = TranscriptThread(source: source)
        parser = source.makeParser()
    }

    /// The thread with `data`'s lines read.
    mutating func read(_ data: Data, animated: Bool) -> TranscriptChange {
        let news = thread.append(TranscriptRecorder.events(of: data, with: parser), imagesIn: nil)
        version += 1
        return TranscriptChange(version: version, kind: animated ? .arrival : .reread, thread: thread, news: news, hasEarlier: false)
    }

    /// The lines a sent message brings in Claude Code's format, one by one as a live session
    /// writes them: the message, a reply, a tool and its result, and the last reply. `n` keeps
    /// ids apart between sends.
    /// The lines a send plays, each with the seconds to wait before it, stamped when it plays.
    static func lines(answering text: String, n: Int) -> [(wait: Double, record: [String: Any])] {
        [
            (0, ["type": "user", "uuid": "send-\(n)-u", "message": ["role": "user", "content": text]]),
            (3, ["type": "assistant", "uuid": "send-\(n)-th", "message": ["role": "assistant", "id": "send-\(n)-m0",
             "content": [["type": "thinking", "thinking": "The change touches the settings screen. The settings tests cover it, so run those first and see whether anything broke before reading the diff again."]]]]),
            (1.5, ["type": "assistant", "uuid": "send-\(n)-t", "message": ["role": "assistant", "id": "send-\(n)-m2",
             "content": [["type": "tool_use", "id": "toolu_send\(n)", "name": "Bash",
                          "input": ["command": "npm test -- settings", "description": "Run the settings tests"]]]]]),
            (6, ["type": "user", "uuid": "send-\(n)-r", "message": ["role": "user",
             "content": [["type": "tool_result", "tool_use_id": "toolu_send\(n)", "content": "Test Suites: 2 passed\n13 passed", "is_error": false]]]]),
            (2.5, ["type": "assistant", "uuid": "send-\(n)-a2", "message": ["role": "assistant", "id": "send-\(n)-m3",
             "content": [["type": "text", "text": "All 13 settings tests still pass after the change."]]]]),
        ]
    }
}

extension Conversation {
    /// Fills the conversation from a made-up transcript and screen, for demo mode: at once, on
    /// the main actor, so the demo opens with its conversation in place.
    func loadDemo(transcript: String, screen lines: [String]) {
        guard let source = agent.transcripts else { return }
        demo = DemoTranscript(source: source)
        demoRead(Data(transcript.utf8), animated: false)
        let read = agent.read(screen: lines)
        assume {
            $0 = ScreenState(working: read.working, status: read.status, prompt: read.prompt, suggestion: DebugFlag.demoSuggestion.value,
                             footer: read.footer, mode: read.mode, model: "Opus 5.5", effort: "Medium")
        }
        show(TranscriptStatus(loading: false))
    }

    private func demoRead(_ data: Data, animated: Bool) {
        guard let change = demo?.read(data, animated: animated) else { return }
        if animated { withAnimation(Motion.quick) { show(change) } } else { show(change) }
    }

    /// Plays out a send as a live session shows it, for checking how the thread moves: the
    /// message pending, then the transcript bringing it, a tool and its result, and the reply.
    /// With `sent` false, the messages arrive as from someone else, nothing pending.
    func demoSend(_ text: String, sent: Bool = true) async {
        let lines = DemoTranscript.lines(answering: text, n: items.count)
        if sent { showPending(text) }
        // The agent starts on it before the transcript has it, as Claude does.
        try? await Task.sleep(for: .seconds(0.5))
        assume { $0.working = true; $0.status = "Hatching… · ↓ 0.4k tokens" }
        try? await Task.sleep(for: .seconds(0.7))
        for (i, line) in lines.enumerated() {
            if line.wait > 0 { try? await Task.sleep(for: .seconds(line.wait)) }
            var record = line.record
            record["timestamp"] = Date.now.formatted(.iso8601)
            if i == 2 {
                assume { $0.status = "Hatching… · ↓ 1.8k tokens" }
                if let queued = DebugFlag.demoQueue.value { showPending(queued) }
            }
            if let data = try? JSONSerialization.data(withJSONObject: record) { demoRead(data, animated: true) }
        }
        assume { $0.working = false; $0.status = nil }
    }
}
#endif
