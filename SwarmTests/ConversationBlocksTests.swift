import Foundation
import Testing
@testable import Swarm

/// Grouping items into rows, and regrouping only from the first changed item.
struct ConversationBlocksTests {
    @Test func toolRunFoldsIntoOneBlock() {
        let items = [
            ChatItem(id: "u", kind: .user("Go")),
            ChatItem(id: "a", kind: .assistant("On it")),
            ChatItem(id: "t1", kind: .tool(toolCall("1"))),
            ChatItem(id: "t2", kind: .tool(toolCall("2"))),
            ChatItem(id: "a2", kind: .assistant("Done")),
        ]
        let blocks = ChatBlock.group(items)
        #expect(blocks.map(\.id) == ["u", "a", "t1", "a2"])
        guard case .tools(let calls) = blocks[2].content else { Issue.record("not a tools block"); return }
        #expect(calls.map(\.id) == ["1", "2"])
    }

    @Test func openQuestionHasNoRowUntilAnswered() {
        var question = toolCall("q", name: "AskUserQuestion", category: .question,
                                questions: [.init(header: "Scope", text: "Which?")])
        #expect(ChatBlock.group([ChatItem(id: "q", kind: .tool(question))]).isEmpty)
        question.result = #"answered: "Which?"="This one". You can now"#
        let blocks = ChatBlock.group([ChatItem(id: "q", kind: .tool(question))])
        guard case .answers = blocks.first?.content else { Issue.record("no answers row"); return }
    }

    /// A question first in the window, answered later, used to stay hidden: no block started at
    /// or before it, so regrouping began after it.
    @Test func answerToFirstItemShows() {
        var question = toolCall("q", name: "AskUserQuestion", category: .question,
                                questions: [.init(header: "Scope", text: "Which?")])
        var items = [ChatItem(id: "q", kind: .tool(question)), ChatItem(id: "a", kind: .assistant("Waiting"))]
        var blocks = ChatBlocks()
        blocks.regroup(items, from: 0)
        question.result = "answered"
        items[0].kind = .tool(question)
        blocks.regroup(items, from: 0)
        #expect(blocks.all == ChatBlock.group(items))
        #expect(blocks.all.count == 2)
    }

    @Test func incrementalRegroupingMatchesGroupingFromTheTop() {
        for seed in 1...40 {
            var random = SeededRandom(seed: UInt64(seed))
            var items: [ChatItem] = []
            var blocks = ChatBlocks()
            for step in 0..<60 {
                let changed: Int
                let tools = items.indices.filter { if case .tool = items[$0].kind { true } else { false } }
                if !tools.isEmpty, Int.random(in: 0..<4, using: &random) == 0 {
                    // A result arriving for an earlier call.
                    let index = tools.randomElement(using: &random) ?? tools[0]
                    guard case .tool(var call) = items[index].kind else { continue }
                    call.result = "result \(step)"
                    items[index].kind = .tool(call)
                    changed = index
                } else {
                    changed = items.count
                    for n in 0..<Int.random(in: 1...3, using: &random) {
                        items.append(randomItem(id: "\(step)-\(n)", using: &random))
                    }
                }
                blocks.regroup(items, from: changed)
                #expect(blocks.all == ChatBlock.group(items), "seed \(seed), step \(step)")
            }
        }
    }

    @Test func thinkingFoldsIntoToolRunsAndIsSearchable() {
        let items = [
            ChatItem(id: "t1", kind: .tool(toolCall("1"))),
            ChatItem(id: "th", kind: .thinking("Checking `ThreadFooter.swift`")),
            ChatItem(id: "t2", kind: .tool(toolCall("2"))),
        ]
        let blocks = ChatBlock.group(items)
        #expect(blocks.map(\.id) == ["t1"])
        guard case .tools(let calls) = blocks[0].content else { Issue.record("not a tools block"); return }
        #expect(calls.map(\.id) == ["1", "th", "2"])
        #expect(calls[1].category == .thinking)
        #expect(calls[1].summary == "Checking ThreadFooter.swift")
        #expect(calls[1].detail == "Checking `ThreadFooter.swift`")
        #expect(calls[1].detailIsProse)
        #expect(!blocks[0].isMessage)
        #expect(blocks[0].searchText.contains("threadfooter.swift"))
        #expect(StepsRow.describe(calls) == "Ran 2 commands")
        #expect(StepsRow.headerSymbol(for: calls) == "list.bullet")

        let onlyThought = [calls[1]]
        #expect(StepsRow.describe(onlyThought) == "Thought")
        #expect(StepsRow.headerSymbol(for: onlyThought) == "brain")
        #expect(StepsRow.describe([calls[1], calls[1]]) == "Thought 2 times")

        let thoughtAndRead = [calls[1], toolCall("r1", name: "Read", category: .read)]
        #expect(StepsRow.describe(thoughtAndRead) == thoughtAndRead[1].summary)
        #expect(StepsRow.headerSymbol(for: thoughtAndRead) == "doc.text")
    }

    @Test func thinkingPreviewStripsMarkdownMarkers() {
        #expect(SummaryRow.preview(of: "Checking `ThreadFooter.swift` and **status**.\n\nSecond paragraph.")
                == "Checking ThreadFooter.swift and status.")
        #expect(SummaryRow.preview(of: "### Next step\nDetails") == "Next step")
        #expect(SummaryRow.preview(of: "- **Plan** first\n- Edit") == "Plan first")
        #expect(SummaryRow.preview(of: "\n   \n") == "Thought")
        #expect(SummaryRow.preview(of: "#123 fix") == "#123 fix")
    }

    @Test func unreadCountsMessagesFromTheFirstNewBlock() {
        let old = Date(timeIntervalSince1970: 100), new = Date(timeIntervalSince1970: 200)
        let blocks = ChatBlock.group([
            ChatItem(id: "a", kind: .assistant("old"), date: old),
            ChatItem(id: "b", kind: .user("new"), date: new),
            ChatItem(id: "t", kind: .tool(toolCall("1")), date: new),
            ChatItem(id: "c", kind: .assistant("newer"), date: new),
        ])
        let unread = ChatBlocks.unread(in: blocks, after: 150)
        #expect(unread?.id == "b")
        #expect(unread?.count == 2)
        #expect(ChatBlocks.unread(in: blocks, after: 199.5) == nil)
    }

    private func randomItem(id: String, using random: inout SeededRandom) -> ChatItem {
        switch Int.random(in: 0..<7, using: &random) {
        case 0: ChatItem(id: id, kind: .user("u"))
        case 1: ChatItem(id: id, kind: .assistant("a"))
        case 2: ChatItem(id: id, kind: .event("e"))
        case 3: ChatItem(id: id, kind: .thinking("t"))
        case 4: ChatItem(id: id, kind: .tool(toolCall(id, name: "AskUserQuestion", category: .question,
                                                       questions: [.init(header: "H", text: "Q?")])))
        default: ChatItem(id: id, kind: .tool(toolCall(id)))
        }
    }
}

/// A repeatable generator, so a failing sequence can be run again.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
