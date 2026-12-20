import Foundation
import Testing
@testable import Swarm

/// Which commands a host gets: the Swift build on a Mac, the scripts anywhere else.
struct HostKitTests {
    @Test func aMacWithOldCommandsGetsTheSwiftOnes() {
        let probe = HostKit.parseProbe("Darwin\narm64\nabc\n\n")
        #expect(probe == HostKit.Probe(system: "Darwin", arch: "arm64", hashes: ["swarm": "abc"]))
        #expect(probe.runsSwiftTools)
        #expect(HostKit.parseProbe("Darwin\nx86_64\n\n\n").runsSwiftTools)
    }

    @Test func linuxGetsTheScripts() {
        #expect(!HostKit.parseProbe("Linux\nx86_64\n\n\n").runsSwiftTools)
        #expect(!HostKit.parseProbe("Linux\naarch64\n\n\n").runsSwiftTools)
        #expect(!HostKit.parseProbe("").runsSwiftTools)
    }

    @Test func putWritesOnlyWhatChanged() {
        let line = HostKit.put("hi\n", "$HOME/.cache/swarm/host", mode: "600")
        #expect(line.contains(Data("hi\n".utf8).base64EncodedString()))
        #expect(line.contains("cmp -s"))
        #expect(line.contains("chmod 600"))
    }

    @Test func skillInstallsForAntigravityAndClaude() {
        let lines = HostKit.skillInstallLines("---\nname: swarm\n---\n")
        #expect(lines.contains { $0.contains("$HOME/.agents/skills/swarm/SKILL.md") && !$0.hasPrefix("{ [ -d") })
        #expect(lines.contains { $0.contains("$HOME/.claude/skills/swarm/SKILL.md") })
    }
}
