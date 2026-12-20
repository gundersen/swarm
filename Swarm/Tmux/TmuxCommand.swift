import Foundation

/// The tmux commands sent about one session, as remote command strings.
/// Keys and pastes are steps joined with `script`; the rest are whole commands.
/// Never `refresh-client`: it can freeze the tmux server that hosts every agent.
struct TmuxCommand {
    /// The session's server: `-L name ` or nothing.
    let flags: String
    let sessionName: String
    /// A pane (%4), else the session's active pane.
    let target: String

    init(_ session: TmuxSession, pane: String? = nil) {
        flags = session.tmuxFlags
        sessionName = session.name
        target = pane ?? "=\(session.name):"
    }

    private var tmux: String { "\(tmuxWithTimeout) \(flags)" }

    /// Steps run in order, each only if the one before worked.
    static func script(_ steps: String...) -> String {
        "export \(homebrewPATH); " + steps.joined(separator: " && ")
    }

    static func sleep(_ seconds: Double) -> String { "sleep \(seconds)" }

    /// Keys by name (Enter, Escape, C-j), one send-keys each, with an optional pause between.
    func sendKeys(_ keys: [String], pause: Double? = nil) -> String {
        keys.map { "\(tmux)send-keys -t \(shellQuoted(target)) \(shellQuoted($0))" }
            .joined(separator: pause.map { " && sleep \($0) && " } ?? " && ")
    }

    func sendKey(_ key: String, times: Int) -> String {
        "\(tmux)send-keys -t \(shellQuoted(target)) -N \(times) \(shellQuoted(key))"
    }

    /// Text typed literally, not read as key names.
    func sendLiteral(_ text: String) -> String {
        "\(tmux)send-keys -l -t \(shellQuoted(target)) -- \(shellQuoted(text))"
    }

    /// Text pasted as one bracketed block, so its newlines don't each submit. Each paste gets
    /// its own buffer, so two devices pasting on one host at once can't swap messages.
    func paste(_ text: String) -> String {
        let b64 = Data(text.utf8).base64EncodedString()
        let buffer = "swarm-\(UUID().uuidString.prefix(8))"
        return "printf %s \(b64) | base64 -d | \(tmux)load-buffer -b \(buffer) - && "
            + "\(tmux)paste-buffer -p -d -b \(buffer) -t \(shellQuoted(target))"
    }

    /// The pane's screen with wrapped lines joined, optionally styled and limited to the last lines.
    /// With `last`, the last lines that show something: a menu drawn near the top of a tall pane,
    /// such as Claude's folder trust check, has rows of blank screen under it, and a plain tail
    /// read only those. A row counts as blank with only spaces and style codes.
    func capturePane(styled: Bool = false, last: Int? = nil) -> String {
        "\(homebrewPATH) \(tmux)capture-pane\(styled ? " -e" : "") -p -J -t \(shellQuoted(target)) 2>/dev/null"
            + (last.map { n in
                " | awk '{ l[NR] = $0 } END { n = NR; while (n > 0 && l[n] ~ /^([[:space:]]|\\033\\[[0-9;]*m)*$/) n--; "
                    + "for (i = (n > \(n) ? n - \(n) + 1 : 1); i <= n; i++) print l[i] }'"
            } ?? "")
    }

    /// Ends the session. Run twice, the second finds no session and fails, so it isn't retried.
    var kill: RemoteCommand<Void> {
        RemoteCommand(.line("\(homebrewPATH) \(tmux)kill-session -t \(shellQuoted("=" + sessionName))"), retry: .unsent)
    }

    /// Renames the session. Not retried: a second run would find the old name gone.
    func rename(to newName: String) -> RemoteCommand<Void> {
        RemoteCommand(.line("\(homebrewPATH) \(tmux)rename-session -t \(shellQuoted("=" + sessionName)) \(shellQuoted(newName)) 2>&1"), retry: .unsent)
    }

    /// The pane's current working directory, nil when tmux printed none.
    var currentPath: RemoteCommand<String?> {
        RemoteCommand(.line("\(homebrewPATH) \(tmux)display-message -p -t \(shellQuoted(target)) '#{pane_current_path}'"),
                      retry: .idempotent) { out in
            let path = out.trimmingCharacters(in: .whitespacesAndNewlines)
            return path.isEmpty ? nil : path
        }
    }

    /// Attaches a terminal for as long as it's open, so plain tmux, never `tmuxWithTimeout`.
    var attach: String { Self.attach(name: sessionName, flags: flags) }

    static func attach(name: String, flags: String = "") -> String {
        "\(homebrewPATH) exec tmux -u \(flags)attach -t \(shellQuoted("=" + name))"
    }

    /// Starts sessions again after their machine restarted, unless a device already did for this
    /// boot: each in its folder (the home folder when that's gone), typing its `run` into its
    /// shell. One that runs already, such as one started by hand since, is left alone. Prints
    /// an `@R~|~socket~|~name` line for each session it started.
    /// Without `boot`, as for Reopen Closed Session, it starts them without taking the boot's lock.
    static func startAgain(_ sessions: [(socket: String?, name: String, path: String, run: String?)], boot: String?) -> String {
        var lines = [
            "export \(homebrewPATH)",
            "t() { \(tmuxWithTimeout) \"$@\"; }",
        ]
        if let boot {
            let lock = "\"$st/restored-\"\(shellQuoted(boot))"
            lines += [
                "st=\"$HOME/.local/state/swarm\"",
                "mkdir -p \"$st\" && mkdir \(lock) 2>/dev/null || exit 0",
                "for d in \"$st\"/restored-*; do [ \"$d\" = \(lock) ] || rmdir \"$d\" 2>/dev/null; done",
            ]
        }
        lines += [
            #"""
            start() {
              sock=$1 name=$2 dir=$3 run=$4
              if [ -n "$sock" ]; then set -- -L "$sock"; else set --; fi
              t "$@" has-session -t "=$name" 2>/dev/null && return
              [ -d "$dir" ] || dir=$HOME
              t "$@" new-session -d -s "$name" -c "$dir" || return
              [ -n "$run" ] && t "$@" send-keys -t "=$name:" "$run" Enter
              echo "@R~|~$sock~|~$name"
            }
            """#,
        ]
        for s in sessions {
            lines.append("start \(shellQuoted(s.socket ?? "")) \(shellQuoted(s.name)) \(shellQuoted(s.path)) \(shellQuoted(s.run ?? ""))")
        }
        lines.append("true")
        return lines.joined(separator: "\n")
    }

    /// Attaches if the name is taken, else creates the session and types `run` into its shell.
    /// With `createFolder`, makes the folder first: tmux silently starts in the home folder
    /// when `-c` names one that doesn't exist. This writes on the machine because the New
    /// Session sheet says it will.
    static func newSession(name: String, directory: String?, run: String?, createFolder: Bool = false) -> String {
        var folder = ""
        var mkdir = ""
        if let dir = directory?.trimmingCharacters(in: .whitespaces), !dir.isEmpty {
            folder = " -c \(shellPath(dir))"
            if createFolder, dir != "~" { mkdir = "mkdir -p \(shellPath(dir)); " }
        }
        if let run, !run.isEmpty {
            let target = shellQuoted("=" + name)
            return "export \(homebrewPATH); \(mkdir)tmux has-session -t \(target) 2>/dev/null"
                + " || { tmux new-session -d -s \(shellQuoted(name))\(folder) && tmux send-keys -t \(shellQuoted("=" + name + ":")) \(shellQuoted(run)) Enter; }"
                + "; exec tmux -u attach -t \(target)"
        }
        return "\(mkdir)\(homebrewPATH) exec tmux -u new-session -A -s \(shellQuoted(name))\(folder)"
    }
}
