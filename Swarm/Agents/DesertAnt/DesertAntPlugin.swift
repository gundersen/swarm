import Foundation

/// Desert Ant language models on the machine, through the Desert Ant CLI (`da`). New Session sets
/// the machine up, lists its models and starts `swarm-ant`, which runs Pi against the machine's
/// `da serve`: the running one, or one it starts and stops with the last session using it. Pi on
/// the `desert-ant` provider stays a Desert Ant session, read through Pi's transcript and screen;
/// before Pi is up, while a model downloads or loads, and in a `da chat` started by hand, the
/// pane runs the CLI itself.
struct DesertAntPlugin: AgentPlugin {
    let kind = AgentKind("desert-ant")
    let name = "Desert Ant"
    let shortName = "Desert Ant"
    let command = "da"
    let rowLabel = "desert ant"
    let mark = AgentMark.drawn { DesertAntMark.image(size: $0) }
    let listedFirst = true
    /// Pi on the `desert-ant` provider is a Desert Ant session, however it started.
    var runsInside: (agent: AgentKind, provider: String)? { (PiPlugin().kind, "desert-ant") }
    /// Pi's conversation and screen, which a Desert Ant session is once Pi is up.
    var transcripts: (any TranscriptSource)? { PiTranscripts() }
    func read(screen lines: [String]) -> AgentScreen { PiPlugin().read(screen: lines) }

    /// `swarm-ant`, which HostKit puts on every machine.
    private static let ant = "\"$HOME/.cache/swarm/bin/swarm-ant\""

    /// Installs or updates the CLI, and installs Pi, which `swarm-ant` runs the models in.
    var installCommand: String? { "\(Self.ant) --prepare" }

    var setup: AgentSetup? {
        // Each prints a line only when it has news, so a missing script reads as ready and the
        // model list says what's wrong.
        AgentSetup(
            status: RemoteCommand(.line("[ -x \(Self.ant) ] && \(Self.ant) --status; true"),
                                  timeout: 20, retry: .idempotent, parse: Self.line),
            run: RemoteCommand(.line("\(Self.ant) --prepare; true"), timeout: 900, retry: .unsent, parse: Self.line))
    }

    private static func line(_ out: String) -> String? {
        let text = out.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// `da` is a link to `desertant`, the name tmux sees.
    func matches(process: String) -> Bool { process == "desertant" || process == "da" }

    /// With no model picked, the CLI's own chat asks for one.
    func command(named name: String) -> String { "da chat" }
    /// Through `swarm-ant`, which reads the model from the Pi session and serves it again.
    func resumeCommand(conversation id: String) -> String? { "\(Self.ant) --resume \(shellQuoted(id))" }

    func command(named name: String, model: String) -> String {
        "\(Self.ant) \(shellQuoted(model)) \(shellQuoted(name))"
    }

    var launchModels: RemoteCommand<[AgentModel]>? {
        let script = """
        export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
        command -v da >/dev/null 2>&1 || exit 0
        list=$(da models --group llm --json 2>/dev/null)
        printf '%s\\n' "$list"
        echo '\(Self.separator)'
        da doctor --json 2>/dev/null
        # Each model's card, for its download size, which the list leaves out.
        for id in $(printf '%s\\n' "$list" | sed -n 's/^    "id" *: *"\\([^"]*\\)".*/\\1/p'); do
          echo '\(Self.cardSeparator)'
          da info "$id" --json 2>/dev/null
        done
        """
        return RemoteCommand(.script(script), timeout: 20, retry: .idempotent, parse: Self.models)
    }

    private static let separator = "@@doctor"
    private static let cardSeparator = "@@info"

    /// The language models that run on the machine, from `da models --group llm --json` and the
    /// readiness in `da doctor --json` after the separator: those on disk first, then the CLI's
    /// recommendations in its order, then the rest. Each one's size, on disk or to download,
    /// comes from its `da info --json` card after the cards' separators.
    nonisolated static func models(in output: String) -> [AgentModel] {
        let cards = output.components(separatedBy: "\n\(cardSeparator)\n")
        var bytes: [String: Int64] = [:]
        for card in cards.dropFirst() {
            guard let c = json(card) as? [String: Any], let id = c["id"] as? String,
                  let n = c["approximateDownloadBytes"] as? NSNumber else { continue }
            bytes[id] = n.int64Value
        }
        let parts = cards[0].components(separatedBy: "\n\(separator)\n")
        guard let catalog = parts.first.flatMap({ json($0) as? [[String: Any]] }) else { return [] }
        let readiness = (parts.count > 1 ? json(parts[1]) as? [String: Any] : nil)?["llmReadiness"] as? [String: Any]
        let downloaded = readiness?["downloaded"] as? [String] ?? []
        let recommended = readiness?["recommended"] as? [String] ?? []
        // The list's runnableHere holds only for a model already on disk, so whether one runs
        // here comes from its memory fit and its backend instead.
        let models = catalog.compactMap { entry -> AgentModel? in
            guard let id = entry["id"] as? String, entry["ramFit"] as? String != "too large",
                  (entry["compatibility"] as? String)?.hasPrefix("supported") != false else { return nil }
            let local = entry["localPath"] is String || downloaded.contains(id)
            let size = ((entry["sizeBytes"] as? NSNumber)?.int64Value ?? bytes[id]).map {
                ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
            }
            return AgentModel(id: id, name: entry["name"] as? String ?? id, detail: size, onMachine: local)
        }
        func rank(_ m: AgentModel) -> Int {
            let later = downloaded.count + recommended.count + 1
            if m.onMachine { return downloaded.firstIndex(of: m.id) ?? downloaded.count }
            if let i = recommended.firstIndex(of: m.id) { return later + i }
            return later + recommended.count
        }
        return models.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    private static func json(_ text: String) -> Any? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))
    }
}
