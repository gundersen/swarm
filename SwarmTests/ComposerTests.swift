import Foundation
import Testing
@testable import Swarm

/// The slash-command list's arrow keys, and the composer's draft rules.
struct ComposerTests {
    private static let commands = ["clear", "compact", "config", "context"].map { SlashCommand(name: $0, detail: "") }

    @Test func firstMatchIsHighlighted() {
        var picker = SlashCommandPicker()
        picker.update(Self.commands)
        #expect(picker.highlighted?.name == "clear")
    }

    @Test func arrowsWrapAtTheEnds() {
        var picker = SlashCommandPicker()
        picker.update(Self.commands)
        picker.move(.up)
        #expect(picker.highlighted?.name == "context")
        picker.move(.down)
        #expect(picker.highlighted?.name == "clear")
    }

    @Test func newMatchesStartAtTheTop() {
        var picker = SlashCommandPicker()
        picker.update(Self.commands)
        picker.move(.down)
        picker.update(Array(Self.commands.prefix(2)))
        #expect(picker.highlighted?.name == "clear")
    }

    @Test func fewerMatchesKeepTheHighlightInRange() {
        var picker = SlashCommandPicker()
        picker.update(Self.commands)
        picker.move(.up)
        picker.update(Self.commands.map { SlashCommand(name: $0.name, detail: "changed") })
        #expect(picker.highlighted?.name == "context")
    }

    @Test func noMatchesNoHighlight() {
        var picker = SlashCommandPicker()
        picker.move(.down)
        #expect(picker.highlighted == nil)
    }

    @Test func expandsForThreeLinesOrALongDraft() {
        #expect(!ComposerDraft.worthExpanding("one\ntwo"))
        #expect(ComposerDraft.worthExpanding("one\ntwo\nthree"))
        #expect(ComposerDraft.worthExpanding(String(repeating: "a", count: 161)))
    }

    @Test func quoteGoesUnderTheDraft() {
        #expect(ComposerDraft.quoting(" line one\nline two \n", into: "") == "> line one\n> line two\n\n")
        #expect(ComposerDraft.quoting("q", into: "hi\n") == "hi\n\n> q\n\n")
    }

    @Test func messageCarriesThePaths() {
        #expect(ComposerDraft.message("  look ", paths: ["/tmp/a.png", "/tmp/b.png"]) == "look /tmp/a.png /tmp/b.png")
        #expect(ComposerDraft.message(" ", paths: ["/tmp/a.png"]) == "/tmp/a.png")
    }

    @Test func failedSendGoesBeforeWhatWasTypedSince() {
        #expect(ComposerDraft.restoring("sent", into: "") == "sent")
        #expect(ComposerDraft.restoring("sent", into: "new") == "sent new")
    }

    /// A draft saved halfway through a message that has since gone isn't brought back.
    @Test func aDraftOfTheSentMessageIsStale() {
        let sent = "Do you continue to work on the CUDA implementation?"
        #expect(ComposerDraft.isStale("Do you continue to work on the CUDA impleme", sent: sent))
        #expect(ComposerDraft.isStale(sent, sent: sent))
        #expect(!ComposerDraft.isStale("Something else", sent: sent))
        #expect(!ComposerDraft.isStale("Do you", sent: nil))
    }

    @Test func droppedPathsAreQuotedWhenNeeded() {
        #expect(ComposerDraft.droppedPaths(["/Users/me/Developer/app"]) == "/Users/me/Developer/app")
        #expect(ComposerDraft.droppedPaths(["/Users/me/My Files", "/tmp/a.txt"]) == "'/Users/me/My Files' /tmp/a.txt")
        #expect(ComposerDraft.droppedPaths(["/tmp/it's"]) == #"'/tmp/it'\''s'"#)
    }

    @Test func returnSendsASlashCommand() {
        let commands = ["compact", "model", "review"]
        #expect(ComposerDraft.returnSends("/compact", commands: commands))
        #expect(ComposerDraft.returnSends("/model sonnet", commands: commands))
        #expect(!ComposerDraft.returnSends("/review\nthe new parser", commands: commands))
        #expect(!ComposerDraft.returnSends("/Users/me/Developer", commands: commands))
        #expect(!ComposerDraft.returnSends("/tmp/log.txt", commands: commands))
        #expect(!ComposerDraft.returnSends("/comp", commands: commands))
        #expect(!ComposerDraft.returnSends("Look at /tmp", commands: commands))
        #expect(!ComposerDraft.returnSends("/", commands: commands))
    }

    @Test func returnKeySubmitsOnlyWhenEnabledWithoutModifiersOrIME() {
        #expect(!ComposerDraft.shouldSubmitOnReturn(sendWithReturn: false, hasModifier: false, hasMarkedText: false))
        #expect(ComposerDraft.shouldSubmitOnReturn(sendWithReturn: true, hasModifier: false, hasMarkedText: false))
        #expect(!ComposerDraft.shouldSubmitOnReturn(sendWithReturn: true, hasModifier: true, hasMarkedText: false))
        #expect(!ComposerDraft.shouldSubmitOnReturn(sendWithReturn: true, hasModifier: false, hasMarkedText: true))
    }
}
