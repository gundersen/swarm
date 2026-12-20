import Foundation
import Testing
@testable import Swarm

/// Desert Ant models as New Session lists them, and how a session starts on one.
struct DesertAntTests {
    /// As `da models --group llm --json` prints it: runnableHere is false for every model not on
    /// disk, even one that fits.
    private let catalog = #"""
    [
      {"id": "qwen4-35b-a3b", "name": "Qwen4 35B-A3B", "ramFit": "too large", "compatibility": "supported (Metal)", "runnableHere": false},
      {"id": "diffusion-gemma-26b", "name": "DiffusionGemma 26B", "ramFit": "fits", "compatibility": "needs a GPU", "runnableHere": false},
      {"id": "inkling-2-mini", "name": "Inkling 2 Mini", "ramFit": "fits", "compatibility": "supported (Metal)", "runnableHere": true,
       "localPath": "/m/inkling-2-mini-silver.antk", "sizeBytes": 9900000000, "editions": ["Desert Ant Silver"]},
      {"id": "gemma-4-e2b", "name": "Gemma 4 E2B", "ramFit": "fits", "compatibility": "supported (Metal)", "runnableHere": false},
      {"id": "qwen3.5-9b", "name": "Qwen3.5 9B", "ramFit": "tight", "compatibility": "supported (Metal)", "runnableHere": false},
      {"id": "qwen3.5-4b", "name": "Qwen3.5 4B", "ramFit": "fits", "compatibility": "supported (Metal)", "runnableHere": false}
    ]
    """#

    @Test func downloadedFirstThenRecommendedAndNeverOnesThatDontRun() {
        let doctor = #"{"llmReadiness": {"downloaded": ["qwen3.5-4b"], "recommended": ["qwen3.5-9b", "qwen3.5-4b"]}}"#
        let cards = #"""

        @@info
        {"id": "qwen3.5-9b", "approximateDownloadBytes": 4785012736}
        @@info
        {"id": "gemma-4-e2b", "approximateDownloadBytes": 3752525824}
        """#
        let models = DesertAntPlugin.models(in: catalog + "\n@@doctor\n" + doctor + cards)
        #expect(models.map(\.id) == ["qwen3.5-4b", "inkling-2-mini", "qwen3.5-9b", "gemma-4-e2b"])
        #expect(models.map(\.onMachine) == [true, true, false, false])
        let size = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        #expect(models.map(\.detail) == [nil, size(9_900_000_000), size(4_785_012_736), size(3_752_525_824)])
        #expect(models.first?.name == "Qwen3.5 4B")
    }

    /// A model on disk comes first even when doctor says nothing.
    @Test func catalogAloneWhenDoctorSaysNothing() {
        #expect(DesertAntPlugin.models(in: catalog + "\n@@doctor\n").map(\.id) == ["inkling-2-mini", "gemma-4-e2b", "qwen3.5-9b", "qwen3.5-4b"])
    }

    @Test func noModelsWithoutTheCLI() {
        #expect(DesertAntPlugin.models(in: "").isEmpty)
    }

    @Test func startsSwarmAntOnTheModel() {
        let plugin = DesertAntPlugin()
        #expect(plugin.launchCommand(named: "api", model: "qwen3.5-4b", installIfMissing: false)
                == #""$HOME/.cache/swarm/bin/swarm-ant" 'qwen3.5-4b' 'api'"#)
        #expect(plugin.launchCommand(named: "api", installIfMissing: false) == "da chat")
        #expect(plugin.matches(process: "desertant"))
        #expect(!plugin.matches(process: "pi"))
    }

    /// On first launch the machine may have no CLI: `swarm-ant --prepare` installs it, or updates
    /// one too old, and installs Pi, before the session starts.
    @Test func firstLaunchSetsTheMachineUp() {
        let run = DesertAntPlugin().launchCommand(named: "api", model: "qwen3.5-4b", installIfMissing: true)
        #expect(run.contains(#"command -v 'da' >/dev/null 2>&1 || "$HOME/.cache/swarm/bin/swarm-ant" --prepare && "#))
        #expect(run.hasSuffix(#""$HOME/.cache/swarm/bin/swarm-ant" 'qwen3.5-4b' 'api'"#))
    }

    @Test func otherAgentsIgnoreTheModel() {
        #expect(ClaudePlugin().launchCommand(named: "work", model: "x", installIfMissing: false) == "claude -n 'work'")
    }
}
