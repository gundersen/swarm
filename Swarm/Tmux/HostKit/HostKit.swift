import Foundation
import Citadel
import NIOCore

/// The `swarm` command and the skill that teaches agents to use it, put on each host
/// once per launch: ~/.cache/swarm/bin/swarm, and the skill where Claude, Antigravity, Codex or Pi live.
/// Also swarm-push, which Claude Code's hooks run to push to your phone (scripts/install-host.sh
/// adds the hooks), and ~/.local/state/swarm/host, the name the app gives the host, so `swarm` can tell
/// `host/name` for its own host from another one.
///
/// A Mac gets the Swift build of both commands (host/SwarmTools, built universal by scripts/build.sh
/// into Resources/HostTools). Any other host, such as Linux, has no Swift runtime, so it gets
/// swarm-command.sh and swarm-push.pl, which do the same. So does a Mac the binary doesn't run on.
/// Keep the two in step.
/// Where Swarm keeps its files on a host. The cache holds what can be lost: the commands, images,
/// usage reports, replies. What can't be rebuilt, the state log, each phone's push file and the
/// host's name, lives in the state folder, since cleanup tools treat ~/.cache as safe to delete.
/// The Swift tools (`Paths` in host/SwarmTools) and the scripts use the same folders.
enum HostPaths {
    static let cache = "$HOME/.cache/swarm"
    static let state = "$HOME/.local/state/swarm"
    /// What moved from the cache to the state folder.
    static let moved = ["state.log", "push", "host"]

    /// Moves what an older Swarm kept in the cache to the state folder, once, and leaves a link
    /// behind for older Swarm builds on other devices. An old copy made again since (by such a
    /// build after a cleanup) is merged in: its log lines appended, its phone files moved over.
    static let migrate = #"""
    s="$HOME/.local/state/swarm"; c="$HOME/.cache/swarm"
    mkdir -p "$s" "$c" && chmod 700 "$s" "$c"
    for f in state.log push host; do
      if [ -e "$c/$f" ] && [ ! -L "$c/$f" ]; then
        if [ ! -e "$s/$f" ]; then mv "$c/$f" "$s/$f"
        elif [ "$f" = state.log ]; then cat "$c/$f" >> "$s/$f" && rm -f "$c/$f"
        elif [ "$f" = push ]; then mv "$c/push/"* "$s/push/" 2>/dev/null; rm -rf "$c/push"
        else rm -f "$c/$f"; fi
      fi
      [ -e "$c/$f" ] || [ -L "$c/$f" ] || ln -s "$s/$f" "$c/$f"
    done
    """#
}

enum HostKit {
    /// What a host has: its system, and the hash of each installed command, to upload only what changed.
    struct Probe: Equatable, Sendable {
        var system: String
        var arch: String
        var hashes: [String: String]

        var runsSwiftTools: Bool { system == "Darwin" && (arch == "arm64" || arch == "x86_64") }
    }

    /// A Swift command in the app: gzipped, so the iOS app carries no macOS executable for App Store
    /// checks to flag, with the SHA-256 of the unzipped binary beside it.
    struct Tool: Sendable {
        var name: String
        var gzipped: Data
        var sha256: String
    }

    static let toolNames = ["swarm", "swarm-push"]

    static let probe = RemoteCommand(.script("""
    uname -s; uname -m
    for f in \(toolNames.joined(separator: " ")); do
      printf '%s\\n' "$(shasum -a 256 "$HOME/.cache/swarm/bin/$f" 2>/dev/null | cut -d ' ' -f 1)"
    done
    """), timeout: RemoteTimeout.short, retry: .idempotent, parse: parseProbe)

    nonisolated static func parseProbe(_ out: String) -> Probe {
        let lines = out.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        var hashes: [String: String] = [:]
        for (i, name) in toolNames.enumerated() where lines.count > i + 2 && !lines[i + 2].isEmpty { hashes[name] = lines[i + 2] }
        return Probe(system: lines.first ?? "", arch: lines.count > 1 ? lines[1] : "", hashes: hashes)
    }

    /// Writes only files that changed, so running it again is harmless.
    static func install(on host: Host) async throws {
        guard let command = resource("swarm-command", "sh"), let skill = resource("swarm-skill", "md"),
              let push = resource("swarm-push", "pl"), let ant = antScript else { return }
        let pool = ConnectionPool.shared
        let scripts = ["swarm": command, "swarm-push": push]
        var lines = ["umask 077", HostPaths.migrate]
        let probe = try await pool.run(probe, on: host)
        if probe.runsSwiftTools, let tools = tools() {
            let stale = tools.filter { probe.hashes[$0.name] != $0.sha256 }
            if !stale.isEmpty {
                try await upload(stale, to: host)
                // Each binary runs once before it replaces the command; one that won't run on this
                // Mac, such as on a macOS older than it was built for, leaves the script in its place.
                for tool in stale {
                    let bin = "$HOME/.cache/swarm/bin/\(tool.name)"
                    lines.append("""
                    if gunzip -c "\(bin).gz.upload" > "\(bin).new" && chmod 700 "\(bin).new" && "\(bin).new" --version >/dev/null 2>&1; then \
                    mv "\(bin).new" "\(bin)"; else rm -f "\(bin).new"; \(put(scripts[tool.name] ?? "", bin, mode: "700")); fi; \
                    rm -f "\(bin).gz.upload"
                    """)
                }
            }
        } else {
            lines.append(put(command, "$HOME/.cache/swarm/bin/swarm", mode: "700"))
            lines.append(put(push, "$HOME/.cache/swarm/bin/swarm-push", mode: "700"))
        }
        lines += [
            put(ant, "$HOME/.cache/swarm/bin/swarm-ant", mode: "700"),
            put(host.name + "\n", "\(HostPaths.state)/host", mode: "600"),
        ] + skillInstallLines(skill) + [
            "true",
        ]
        try await pool.run(RemoteCommand<Void>(.script(lines.joined(separator: "\n")), retry: .idempotent), on: host)
    }

    /// Installs the `swarm` skill into the shared `~/.agents/skills` directory (discovered natively
    /// by Antigravity, Codex, and Pi even before an agent is first installed on the host) and into
    /// `~/.claude/skills` when Claude Code is present.
    nonisolated static func skillInstallLines(_ skill: String) -> [String] {
        [
            "[ -d \"$HOME/.claude\" ] && \(put(skill, "$HOME/.claude/skills/swarm/SKILL.md", mode: "644"))",
            put(skill, "$HOME/.agents/skills/swarm/SKILL.md", mode: "644"),
        ]
    }

    /// A file written whole and swapped in, only when it changed.
    nonisolated static func put(_ text: String, _ path: String, mode: String) -> String {
        let b64 = Data(text.utf8).base64EncodedString()
        return """
        { mkdir -p "$(dirname "\(path)")" && echo \(b64) | base64 -d > "\(path).new" && \
        { cmp -s "\(path).new" "\(path)" && rm -f "\(path).new" || mv "\(path).new" "\(path)"; } && chmod \(mode) "\(path)"; }
        """
    }

    /// The Swift commands in this build; nil when the build has none, such as one made without scripts/build.sh.
    static func tools() -> [Tool]? {
        let tools = toolNames.compactMap { name -> Tool? in
            guard let gz = Bundle.main.url(forResource: name, withExtension: "gz").flatMap({ try? Data(contentsOf: $0) }),
                  let sha = resource(name, "sha256")?.trimmingCharacters(in: .whitespacesAndNewlines), sha.count == 64 else { return nil }
            return Tool(name: name, gzipped: gz, sha256: sha)
        }
        return tools.count == toolNames.count ? tools : nil
    }

    /// Over SFTP, since a binary is too big for a command line: next to the command, as <name>.gz.upload.
    private static func upload(_ tools: [Tool], to host: Host) async throws {
        let sftp = try await ConnectionPool.shared.sftp(for: host)
        let home = try await sftp.getRealPath(atPath: ".")
        for dir in [home + "/.cache", home + "/.cache/swarm", home + "/.cache/swarm/bin"] {
            try? await sftp.createDirectory(atPath: dir)
        }
        var privateFile = SFTPFileAttributes()
        privateFile.permissions = 0o600
        for tool in tools {
            let file = try await sftp.openFile(filePath: "\(home)/.cache/swarm/bin/\(tool.name).gz.upload",
                                               flags: [.write, .create, .truncate], attributes: privateFile)
            do {
                try await file.write(ByteBuffer(bytes: tool.gzipped), at: 0)
                try await file.close()
            } catch {
                try? await file.close()
                throw error
            }
        }
    }

    /// Runs Pi on a Desert Ant model, for `DesertAntPlugin`: a shell script on every machine.
    static var antScript: String? { resource("swarm-ant", "sh") }

    private static func resource(_ name: String, _ ext: String) -> String? {
        Bundle.main.url(forResource: name, withExtension: ext).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}
