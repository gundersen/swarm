import Foundation
import Testing
@testable import Swarm

/// Telling when a message sent from the app arrived in the transcript.
struct ConversationPendingTests {
    @Test func matchesEitherWayRound() {
        #expect(PendingMessages.matches(sent: "fix it", arrived: "fix it", images: 0))
        // An agent folds queued messages into one.
        #expect(PendingMessages.matches(sent: "fix it", arrived: "fix it then test", images: 0))
        #expect(PendingMessages.matches(sent: "fix it then test", arrived: "fix it", images: 0))
        #expect(!PendingMessages.matches(sent: "fix it", arrived: "ship it", images: 0))
    }

    @Test func imagesAloneMatchImagesAlone() {
        #expect(PendingMessages.matches(sent: "", arrived: "", images: 2))
        #expect(!PendingMessages.matches(sent: "", arrived: "", images: 0))
        #expect(!PendingMessages.matches(sent: "", arrived: "words", images: 1))
        #expect(!PendingMessages.matches(sent: "words", arrived: "", images: 1))
    }

    @Test func normalizingIgnoresCaseSpacingAndUploads() {
        let pending = PendingMessages()
        #expect(pending.normalized("  Fix   THE\nbuild ") == "fix the build")
        #expect(pending.normalized("See /Users/me/.cache/swarm/image-1.png please") == "see please")
    }

    @Test func aRereadSettlesWhatArrivedWhileNoOneFollowed() {
        let shown = [
            ChatBlock(id: "1", content: .user("Check latency", [])),
            ChatBlock(id: "2", content: .assistant("On it.")),
        ]
        let reread = shown + [
            ChatBlock(id: "3", content: .user("Run the tests too", [])),
            ChatBlock(id: "4", content: .assistant("Running them.")),
        ]
        let missed = Conversation.missedArrivals(in: reread, after: shown, splits: [])
        #expect(missed == [.message(id: "3", text: "Run the tests too", images: 0)])

        var pending = PendingMessages()
        pending.add(PendingMessage(text: "Run the tests too", queued: true))
        for arrival in missed { pending.settle(with: arrival) }
        #expect(pending.isEmpty)
    }

    @Test func anImageSentAloneSettlesWhenClaudeLabelsIt() {
        // Claude records an image sent while it works as "[Image #4]" and the image.
        let line = #"{"type":"attachment","uuid":"u1","isSidechain":false,"attachment":{"type":"queued_command","prompt":[{"type":"text","text":"[Image #4]"},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"\#(pngBase64)"}}]}}"#
        let arrivals = transcriptEvents([line], parser: ClaudeTranscripts().makeParser()).compactMap { event -> TranscriptArrival? in
            guard case .user(let text, let images, let id) = event else { return nil }
            return .message(id: id, text: text, images: images.count)
        }
        #expect(arrivals.count == 1)
        var pending = PendingMessages { ClaudeTranscripts().textForMatching($0) }
        pending.add(PendingMessage(text: "/Users/me/.cache/swarm/image-2026-12-19T072712-5eebe5.png", queued: true))
        for arrival in arrivals { pending.settle(with: arrival) }
        #expect(pending.isEmpty)
    }

    @Test func aThreadReadAnewSettlesNothing() {
        // None of the shown blocks are in it, so an old "yes" can't settle a new one.
        let shown = [ChatBlock(id: "9", content: .assistant("Ship it?"))]
        let reread = [ChatBlock(id: "1", content: .user("yes", [])), ChatBlock(id: "2", content: .assistant("Shipped."))]
        #expect(Conversation.missedArrivals(in: reread, after: shown, splits: []).isEmpty)
        // Nor does a reread with nothing new.
        #expect(Conversation.missedArrivals(in: shown, after: shown, splits: []).isEmpty)
    }

    @Test func arrivalSettlesAndTakesThePlace() {
        var pending = PendingMessages()
        let message = PendingMessage(text: "Run the tests")
        pending.add(message)
        pending.add(PendingMessage(text: "Then deploy"))
        pending.settle(with: .message(id: "u1", text: "run the  tests", images: 0))
        #expect(pending.all.map(\.text) == ["Then deploy"])
        #expect(pending.tookPlace == ["u1"])
        pending.settle(with: .message(id: "u2", text: "Something else", images: 0))
        #expect(pending.all.count == 1)
        #expect(!pending.tookPlace.contains("u2"))
    }

    @Test func wouldSettleDetectsMatchingArrivalsWithoutMutating() {
        var pending = PendingMessages()
        #expect(!pending.wouldSettle([.message(id: "u1", text: "Hello", images: 0)]))

        pending.add(PendingMessage(text: "Run the tests"))
        pending.add(PendingMessage(text: "/Users/me/.cache/swarm/image-7.png"))

        #expect(!pending.wouldSettle([.message(id: "u0", text: "Unrelated", images: 0)]))
        #expect(pending.wouldSettle([.message(id: "u1", text: "run the tests", images: 0)]))
        #expect(pending.wouldSettle([.answer(#"User answered: "Run the tests""#)]))
        #expect(pending.wouldSettle([.imageSource("/Users/me/.cache/swarm/image-7.png")]))
        #expect(pending.all.count == 2)
    }

    @Test func imageSentAloneSettlesByItsPath() {
        var pending = PendingMessages()
        pending.add(PendingMessage(text: "/Users/me/.cache/swarm/image-7.png"))
        pending.settle(with: .imageSource("/Users/me/.cache/swarm/image-7.png"))
        #expect(pending.isEmpty)
    }

    @Test func answerSettles() {
        var pending = PendingMessages()
        pending.add(PendingMessage(text: "The second one"))
        pending.settle(with: .answer(#"User answered: "Which?"="The second one". You can now continue"#))
        #expect(pending.isEmpty)
    }

    @Test func oldMessagesExpireAndStick() {
        var pending = PendingMessages()
        pending.add(PendingMessage(text: "Hello"))
        #expect(!pending.hasStuck(now: .now))
        #expect(pending.hasStuck(now: .now.addingTimeInterval(20)))
        pending.settle(with: .message(id: "x", text: "unrelated", images: 0), now: .now.addingTimeInterval(31 * 60))
        #expect(pending.isEmpty)
    }

    @Test func resetForANewTranscript() {
        var pending = PendingMessages()
        pending.add(PendingMessage(text: "Hello"))
        pending.settle(with: .message(id: "u", text: "Hello", images: 0))
        pending.add(PendingMessage(text: "Again"))
        pending.reset(keepingMessages: true)
        #expect(pending.tookPlace.isEmpty && pending.all.count == 1)
        pending.reset(keepingMessages: false)
        #expect(pending.isEmpty)
    }

    @Test func promptKeepsTheFooterItHides() {
        let before = ScreenState(footer: ["2 background tasks"], mode: .plan)
        var menu = ScreenState(prompt: AgentPrompt(question: "Allow?", options: []), footer: ["menu border"], mode: .standard)
        #expect(menu.shown(over: before).footer == before.footer)
        #expect(menu.shown(over: before).mode == .plan)
        menu.prompt = nil
        #expect(menu.shown(over: before) == menu)
    }

    @Test func promoteMovesOnlyChosenMessageAheadOfQueuedRest() {
        var pending = PendingMessages()
        let sent = PendingMessage(text: "Already sending", queued: false)
        let first = PendingMessage(text: "First", queued: true)
        let second = PendingMessage(text: "Second", queued: true)
        let third = PendingMessage(text: "Third", queued: true)
        for m in [sent, first, second, third] { pending.add(m) }

        pending.promote(second.id)

        #expect(pending.all.map(\.id) == [sent.id, second.id, first.id, third.id])
        #expect(pending.all.map(\.queued) == [false, false, true, true])
    }

    @Test func recallQueueWaitsBetweenRecallAndBackspace() throws {
        let host = Host(name: "mini", address: "mini", user: "me")
        let session = TmuxSession(host: "mini", name: "app", windows: 1, attached: false,
                                  activity: .now, created: .now, command: "claude", path: "/app", tail: [])
        let pane = PaneInput(host: host, tmux: TmuxCommand(session), source: ClaudeTranscripts())
        let cmd = try #require(pane.recallQueueCommand(length: 60))
        let up = try #require(cmd.range(of: "'Up'"))
        let sleep = try #require(cmd.range(of: "sleep 0.4"))
        let bspace = try #require(cmd.range(of: "-N 60 'BSpace'"))
        #expect(up.upperBound < sleep.lowerBound)
        #expect(sleep.upperBound < bspace.lowerBound)
    }

    @Test func answerCommandFlattensNewlines() {
        let host = Host(name: "mini", address: "mini", user: "me")
        let session = TmuxSession(host: "mini", name: "app", windows: 1, attached: false,
                                  activity: .now, created: .now, command: "claude", path: "/app", tail: [])
        let pane = PaneInput(host: host, tmux: TmuxCommand(session), source: ClaudeTranscripts())
        let cmd = pane.answerCommand("first line\nsecond line\r\nthird", moving: ["3"], submit: ["Enter"])
        #expect(cmd.contains("'first line second line third'"))
        #expect(!cmd.contains("\n"))
    }

    @Test func sendActionBlocksModalPromptsWithoutFreeText() {
        let freeText = AgentPrompt.Option(key: "3", label: "Type something.", isFreeText: true)
        let survey = AgentPrompt(question: "Pick one?", options: [
            .init(key: "1", label: "A"),
            .init(key: "2", label: "B"),
            freeText,
        ])
        let review = AgentPrompt(question: "Review your answers", options: [
            .init(key: "1", label: "Submit answers"),
            .init(key: "2", label: "Cancel"),
        ])

        #expect(AgentInput.sendAction(isCommand: false, prompt: nil) == .sendToPane)
        #expect(AgentInput.sendAction(isCommand: false, prompt: survey) == .answerFreeText(freeText))
        #expect(AgentInput.sendAction(isCommand: true, prompt: survey) == .blockedByPrompt)
        #expect(AgentInput.sendAction(isCommand: false, prompt: review) == .blockedByPrompt)
    }

    @Test @MainActor func sendChecksLiveScreenAndNeverLeavesGhostBubbleOnReviewPrompt() async {
        final class FakeScreen: ScreenShowing {
            var screen = ScreenState()
            let nextPrompt: AgentPrompt
            init(nextPrompt: AgentPrompt) { self.nextPrompt = nextPrompt }
            func readScreen() async { screen.prompt = nextPrompt }
            func assume(_ change: (inout ScreenState) -> Void) { change(&screen) }
        }

        let host = Host(name: "mini", address: "mini", user: "me")
        let session = TmuxSession(host: "mini", name: "app", windows: 1, attached: false,
                                  activity: .now, created: .now, command: "claude", path: "/app", tail: [])
        let source = ClaudeTranscripts()
        let reader = TranscriptReader(host: host, session: session, source: source)
        let input = AgentInput(pane: PaneInput(host: host, tmux: TmuxCommand(session), source: source),
                               agent: ClaudePlugin(), source: source, reader: reader)
        let review = AgentPrompt(question: "Review your answers", options: [
            .init(key: "1", label: "Submit answers"),
            .init(key: "2", label: "Cancel"),
        ])
        let screen = FakeScreen(nextPrompt: review)
        input.screen = screen

        do {
            try await input.send("Wait, change question 1")
            Issue.record("Expected AgentSendError.promptOpen")
        } catch let error as AgentSendError {
            #expect(error == .promptOpen)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(input.pending.isEmpty)
    }

    @Test func codexMenuMarksFreeTextAndUsesArrows() throws {
        let lines = [
            "Which format?",
            "› 1. JSON",
            "  2. YAML",
            "  3. Other",
            "Enter to confirm",
        ]
        let prompt = try #require(ScreenText.menu(in: lines, cursors: "›>"))
        #expect(prompt.options[2].isFreeText)
        #expect(CodexPlugin().keysToFocusFreeText(prompt.options[2], in: prompt) == ["Down", "Down", "Enter"])
    }

    @Test func screenQueuedSyncRestoresPreservesLocalAndSettlesTruncated() {
        var pending = PendingMessages()
        let local = PendingMessage(text: "Which other small LLM should we port to our Metal backend?", queued: true)
        pending.add(local)

        // First screen poll: local message matches truncated screen copy (keeping full text & ID);
        // two other messages queued before relaunch appear from screen.
        pending.syncFromScreen([
            "How large is our sdk in an app now?",
            "Which other small LLM should we port to our …",
            "Status?",
        ])
        #expect(pending.all.count == 3)
        #expect(pending.all.contains { $0.id == local.id && $0.text == local.text && !$0.fromScreen })
        let screenIDs = pending.all.filter(\.fromScreen).map(\.id)
        #expect(screenIDs.count == 2)

        // Repeated poll keeps stable IDs.
        pending.syncFromScreen([
            "How large is our sdk in an app now?",
            "Which other small LLM should we port to our …",
            "Status?",
        ])
        #expect(pending.all.filter(\.fromScreen).map(\.id) == screenIDs)

        // Screen-synced truncated message settles cleanly when full transcript arrives.
        pending.syncFromScreen(["Check the benchmark numbers on Linux…"])
        #expect(pending.all.contains { $0.fromScreen && $0.text == "Check the benchmark numbers on Linux…" })
        pending.settle(with: .message(id: "u9", text: "Check the benchmark numbers on Linux and Windows", images: 0))
        #expect(pending.tookPlace.contains("u9"))
        #expect(!pending.all.contains { $0.fromScreen })
        // Local message was not dropped by syncFromScreen.
        #expect(pending.all.contains { $0.id == local.id })
    }

    @Test func splitMergedRestoresIndividualQueuedMessagesWithFullText() {
        var pending = PendingMessages()
        pending.syncFromScreen([
            "How large is our sdk in an app now?",
            "Which other small LLM should we port to our …",
            "Status?",
        ])
        let merged = """
        How large is our sdk in an app now?
        Which other small LLM should we port to our backend next?
        Status?
        """
        #expect(pending.splitMerged(merged) == [
            "How large is our sdk in an app now?",
            "Which other small LLM should we port to our backend next?",
            "Status?",
        ])
    }
}
