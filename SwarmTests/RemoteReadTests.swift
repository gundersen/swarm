import Foundation
import Testing
@testable import Swarm

/// What the app's reads on a host make of their output.
struct RemoteReadTests {
    private static func session() -> TmuxSession {
        TmuxSession(host: "mini", socket: nil, name: "web", windows: 1, attached: false, activity: .now, created: .now,
                    command: "zsh", path: "~", tail: [])
    }

    @Test func aLocateFindsTheTranscript() throws {
        let location = try #require(TranscriptLocation(locateOutput: "abc-123\n%4\n/home/me/.claude/projects/x/abc-123.jsonl\n"))
        #expect(location.conversationID == "abc-123")
        #expect(location.pane == "%4")
        #expect(location.path == "/home/me/.claude/projects/x/abc-123.jsonl")
    }

    @Test func aNewerTranscriptWins() throws {
        let location = try #require(TranscriptLocation(locateOutput: "\n\n/t/old.jsonl\n/t/new.jsonl"))
        #expect(location.conversationID == nil)
        #expect(location.pane == nil)
        #expect(location.path == "/t/new.jsonl")
    }

    /// No transcript yet is a new conversation; a stray line is not a path.
    @Test func noTranscriptIsNoLocation() {
        #expect(TranscriptLocation(locateOutput: "") == nil)
        #expect(TranscriptLocation(locateOutput: "id\n%1\nnot a path\n") == nil)
    }

    @Test func clearedLiveAgentReportsEmptyLocation() throws {
        let bare = try #require(TranscriptLocation(locateOutput: "@empty\n"))
        #expect(bare.conversationID == nil)
        #expect(bare.pane == nil)
        #expect(bare.path == nil)

        let withID = try #require(TranscriptLocation(locateOutput: "new-id\n\n@empty\n"))
        #expect(withID.conversationID == "new-id")
        #expect(withID.pane == nil)
        #expect(withID.path == nil)
    }

    @Test func slashCommandsCoverAllTranscriptAgents() {
        let agy = AntigravityTranscripts()
        #expect(agy.startsNewConversation("/clear"))
        #expect(agy.startsNewConversation("/new"))
        #expect(!agy.startsNewConversation("/compact"))
        #expect(!agy.startsNewConversation("/model gemini-4-neon"))
        #expect(AntigravityTranscripts.builtIns.contains { $0.name == "clear" })
        #expect(AntigravityTranscripts.builtIns.contains { $0.name == "new" })
        #expect(AntigravityTranscripts.builtIns.contains { $0.name == "swarm" })
        #expect(ClaudeTranscripts.builtIns.contains { $0.name == "clear" })
        #expect(ClaudeTranscripts.builtIns.contains { $0.name == "effort" })
        #expect(ClaudeTranscripts.builtIns.contains { $0.name == "rename" })
        #expect(CodexTranscripts.builtIns.contains { $0.name == "new" })
        #expect(CodexTranscripts.builtIns.contains { $0.name == "clear" })
        #expect(CodexTranscripts.builtIns.contains { $0.name == "compact" })
        #expect(PiTranscripts.builtIns.contains { $0.name == "new" })
        #expect(PiTranscripts.builtIns.contains { $0.name == "thinking" })
        #expect(PiTranscripts.builtIns.contains { $0.name == "compact" })
    }

    @Test func thePanesFolderIsTrimmedAndMayBeMissing() {
        let command = TmuxCommand(Self.session()).currentPath
        #expect(command.retry == .idempotent)
        #expect(command.parse("/Users/me/web\n") == "/Users/me/web")
        #expect(command.parse("  \n") == nil)
    }

    @Test func aFolderOutsideARepositoryHasNoStatus() {
        #expect(GitStatus.folderStatus(from: "") == nil)
    }

    @Test func aFoldersStatusSplitsFilesFromSubfolders() throws {
        let out = """
        @@swarm:root
        /r
        @@swarm:prefix
        app/
        @@swarm:branch
        main
        @@swarm:ab
        2\t1
        @@swarm:dirty
         M app/a.swift
        @@swarm:gitdir
        /r/.git/worktrees/fix
        @@swarm:status
         M app/a.swift
        ?? app/sub/b.swift
        @@swarm:numstat
        3\t1\tapp/a.swift
        """
        let status = try #require(GitStatus.folderStatus(from: out))
        #expect(status.root == "/r")
        #expect(status.branch == "main")
        #expect(status.ahead == 2 && status.behind == 1)
        #expect(status.repoDirty)
        #expect(status.isWorktree)
        #expect(status.files["a.swift"] == GitChange(kind: .modified, added: 3, removed: 1))
        #expect(status.folders["sub"]?.newFiles == 1)
    }
}
