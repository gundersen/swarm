import Foundation

/// A session to act on: a name on this host, or on another one the app reaches.
public struct Target: Equatable, Sendable {
    /// Nil for this host.
    public var host: String?
    public var name: String

    public init(host: String? = nil, name: String) {
        self.host = host
        self.name = name
    }

    /// `name`, `host/name`, or the app's own id form `host//name`. With `--host`, the name is taken as is.
    public static func parse(_ text: String, host: String?) -> Target {
        if let host { return Target(host: host, name: text) }
        guard let slash = text.firstIndex(of: "/"), slash != text.startIndex else { return Target(name: text) }
        var name = text[text.index(after: slash)...]
        if name.hasPrefix("/") { name = name.dropFirst() }
        return Target(host: String(text[..<slash]), name: String(name))
    }

    /// For messages: `host/name`, or the name alone on this host.
    public var display: String { host.map { "\($0)/\(name)" } ?? name }
}

/// What `swarm` was asked to do.
public enum SwarmCommand: Equatable, Sendable {
    case new(Target, dir: String?, group: String?, command: [String])
    case close(Target)
    case group(Target, group: String?)
    /// `all` lists every host; `host` one other host.
    case list(all: Bool, host: String?)
    case read(Target, lines: Int)
    case send(Target, text: String)
    case open(path: String)
    case notify(text: String)
    case hosts
    /// Plan usage: this host's, another's, or every host's (`all`); `json` for scripts and the app.
    case usage(all: Bool, host: String?, json: Bool)
    /// For the Swarm app, not in the usage: follows or sets this Mac's clipboard while its screen is shared.
    case clipboard(watch: Bool)
    case help
    case version

    public struct UsageError: Error, Equatable {
        public var message: String?
        public init(_ message: String? = nil) { self.message = message }
    }

    public static let usageText = """
    swarm new <name> [-d dir] [-g group] [command...]
                             start a session next to this one, in its group unless -g
    swarm close <name>       end a session started with swarm new
    swarm group <name> [group]   put a session in a group, or out of it without one
    swarm list [--all]       sessions with their command, folder and group; --all on every host
    swarm read <name> [lines]    the session's screen, the last 60 lines by default
    swarm send <name> <text>     type text into the session and press Enter
    swarm open <path>        show a file or folder in this session's Files panel
    swarm notify <text>      push text to the user's phone, from this session
    swarm hosts              the machines Swarm reaches, and whether each answers
    swarm usage [--all] [--json] Claude's and Codex's plan usage, and when each window resets

    A name can carry its host, host/name, or take --host <host>, to act on another machine
    through the Swarm app: new, close, group, read, send, list and usage.
    """

    public static func parse(_ arguments: [String]) throws(UsageError) -> SwarmCommand {
        guard let verb = arguments.first else { return .help }
        var rest = Array(arguments.dropFirst())
        // --host <host> right after the verb, or anywhere before the positional values.
        var host: String?
        func takeHost() throws(UsageError) {
            while let i = rest.firstIndex(where: { $0 == "--host" || $0.hasPrefix("--host=") }) {
                if let end = rest.firstIndex(of: "--"), end < i { return }
                if rest[i] == "--host" {
                    guard i + 1 < rest.count, !rest[i + 1].isEmpty else { throw UsageError("--host needs a host") }
                    host = rest[i + 1]
                    rest.removeSubrange(i...(i + 1))
                } else {
                    host = String(rest[i].dropFirst("--host=".count))
                    rest.remove(at: i)
                    guard host?.isEmpty == false else { throw UsageError("--host needs a host") }
                }
            }
        }
        func name() throws(UsageError) -> Target {
            guard let first = rest.first, !first.isEmpty else { throw UsageError() }
            rest.removeFirst()
            return Target.parse(first, host: host)
        }

        switch verb {
        case "new":
            // Only before the name or among the options: the command after them is the session's own.
            if rest.first == "--host" {
                guard rest.count >= 2, !rest[1].isEmpty else { throw UsageError("--host needs a host") }
                host = rest[1]
                rest.removeFirst(2)
            }
            let target = try name()
            var dir: String?, group: String?, optionHost: String?
            loop: while let option = rest.first {
                switch option {
                case "-d", "-g", "--host":
                    guard rest.count >= 2 else { throw UsageError() }
                    switch option {
                    case "-d": dir = rest[1]
                    case "-g": group = rest[1]
                    default: optionHost = rest[1]
                    }
                    rest.removeFirst(2)
                case "--":
                    rest.removeFirst()
                    break loop
                default:
                    break loop
                }
            }
            let named = optionHost.map { Target(host: $0, name: target.host == nil ? target.name : target.display) } ?? target
            return .new(named, dir: dir, group: group, command: rest)
        case "close":
            try takeHost()
            return .close(try name())
        case "group":
            try takeHost()
            let target = try name()
            return .group(target, group: rest.first.flatMap { $0.isEmpty ? nil : $0 })
        case "list":
            try takeHost()
            let all = rest.contains("--all") || rest.contains("-a")
            return .list(all: all, host: all ? nil : host)
        case "read":
            try takeHost()
            let target = try name()
            guard let text = rest.first else { return .read(target, lines: 60) }
            guard let lines = Int(text), lines > 0 else { throw UsageError("lines is a number, such as 60") }
            return .read(target, lines: lines)
        case "send":
            try takeHost()
            let target = try name()
            guard !rest.isEmpty else { throw UsageError() }
            return .send(target, text: rest.joined(separator: " "))
        case "open":
            guard let path = rest.first, !path.isEmpty else { throw UsageError() }
            return .open(path: path)
        case "notify":
            guard !rest.isEmpty else { throw UsageError() }
            return .notify(text: rest.joined(separator: " "))
        case "hosts":
            return .hosts
        case "usage":
            try takeHost()
            let all = rest.contains("--all") || rest.contains("-a")
            return .usage(all: all, host: all ? nil : host, json: rest.contains("--json"))
        case "clipboard":
            switch rest.first {
            case "watch": return .clipboard(watch: true)
            case "set": return .clipboard(watch: false)
            default: throw UsageError("clipboard watch, or clipboard set with the text on standard input")
            }
        case "help", "-h", "--help":
            return .help
        case "--version", "version":
            return .version
        default:
            throw UsageError()
        }
    }

    /// The host the command acts on, when it's another one.
    public var host: String? {
        switch self {
        case .new(let t, _, _, _), .close(let t), .group(let t, _), .read(let t, _), .send(let t, _): t.host
        case .list(_, let host): host
        case .usage(_, let host, _): host
        default: nil
        }
    }

    /// The same command for this host: what the app runs on the target host as `swarm <arguments>`.
    public var localArguments: [String] {
        switch self {
        case let .new(t, dir, group, command):
            var a = ["new", t.name]
            if let dir { a += ["-d", dir] }
            if let group { a += ["-g", group] }
            return a + (command.isEmpty ? [] : ["--"] + command)
        case .close(let t): return ["close", t.name]
        case let .group(t, group): return ["group", t.name] + (group.map { [$0] } ?? [])
        case .list: return ["list"]
        case let .read(t, lines): return ["read", t.name, String(lines)]
        case let .send(t, text): return ["send", t.name, text]
        case .open(let path): return ["open", path]
        case .notify(let text): return ["notify", text]
        case .hosts: return ["hosts"]
        case let .usage(_, _, json): return ["usage"] + (json ? ["--json"] : [])
        case .clipboard(let watch): return ["clipboard", watch ? "watch" : "set"]
        case .help: return ["help"]
        case .version: return ["--version"]
        }
    }

    /// With the host set aside: the command as it runs on its own host.
    public var onTargetHost: SwarmCommand {
        switch self {
        case let .new(t, dir, group, command): .new(Target(name: t.name), dir: dir, group: group, command: command)
        case .close(let t): .close(Target(name: t.name))
        case let .group(t, group): .group(Target(name: t.name), group: group)
        case let .read(t, lines): .read(Target(name: t.name), lines: lines)
        case let .send(t, text): .send(Target(name: t.name), text: text)
        case .list(let all, _): .list(all: all, host: nil)
        case let .usage(all, _, json): .usage(all: all, host: nil, json: json)
        default: self
        }
    }
}

/// The path `swarm open` sends the app, written plainly: `$TMPDIR/x.html` gives `/var/folders/.../T//x.html`.
public enum OpenPath {
    /// `path`, absolute, without empty, `.` or `..` parts. Symlinks stay as they are.
    public static func clean(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch part {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(part)
            }
        }
        return "/" + parts.joined(separator: "/")
    }
}
