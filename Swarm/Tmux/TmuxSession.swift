import Foundation

/// One tmux session on one host, plus what it is doing right now.
struct TmuxSession: Codable, Hashable, Identifiable, Sendable {
    var id: String { Self.id(host: host, socket: socket, name: name) }

    /// A session's id: host, tmux server (empty for the default one), and name.
    static func id(host: String, socket: String?, name: String) -> String { "\(host)/\(socket ?? "")/\(name)" }

    static func host(ofID id: String) -> String { String(id.prefix { $0 != "/" }) }
    var host: String
    /// A named tmux server (tmux -L), or nil for the default one.
    var socket: String?
    var name: String
    var windows: Int
    var attached: Bool
    var activity: Date
    var created: Date
    /// The active pane's foreground command.
    var command: String
    var path: String
    var tail: [String]
    /// Whether a plain terminal is running something rather than waiting at its prompt.
    var busy: Bool? = nil
    /// The git branch of the session's folder, if it's in a repository.
    var branch: String? = nil
    var run: AgentRun?
    /// The agent's screen as its plugin reads it.
    var screen = AgentScreen()
    /// `HostScan.screenHash` of this tail, worked out once in the scan's parse, off the main
    /// actor: the list asks whether each row is unread on every redraw. Optional so caches
    /// written before it still decode.
    var screenDigest: String? = nil

    /// The hash unread marks compare: the one the scan worked out, else worked out now.
    var screenHash: String { screenDigest ?? HostScan.screenHash(self) }

    var tmuxFlags: String { socket.map { "-L \(shellQuoted($0)) " } ?? "" }

    /// The host, with the socket when it isn't the default server.
    var hostLabel: String { socket.map { "\(host)·\($0)" } ?? host }

    /// The agent in this session, by its process or, while it runs a tool, by its registry's record.
    var agent: (any AgentPlugin)? {
        let byProcess = Agents.plugin(forProcess: command)
        let byRun = run.flatMap { Agents.plugin($0.kind) }
        // A run of an agent inside another, such as Desert Ant inside Pi, is the inner agent's.
        if let byRun, byProcess == nil || byRun.runsInside?.agent == byProcess?.kind { return byRun }
        return byProcess
    }

    var isAgent: Bool { agent != nil }

    /// An agent whose conversation the app can show, not only its terminal.
    var hasConversation: Bool { agent?.transcripts != nil }

    mutating func readScreen() {
        screen = agent?.read(screen: tail) ?? AgentScreen(headline: ScreenText.lastProse(tail))
    }

    var state: AgentState {
        guard let agent else { return busy == true ? .working : .none }
        return agent.state(status: run?.status, screen: screen)
    }

    /// The conversation's title, unless it only repeats the session's name.
    var title: String? {
        guard let t = run?.title?.trimmingCharacters(in: .whitespaces), !t.isEmpty,
              t.lowercased() != name.lowercased() else { return nil }
        return t
    }

    /// The latest line worth reading, or nil for a prompt, a branch name, the session's
    /// own name or path, or boilerplate. Drops Nerd Font icons, which draw as boxes outside a terminal font.
    /// What's new from the session in a line: the agent's last reply, from its transcript, else the
    /// latest words on its screen.
    var news: String? {
        if let notice = screen.notice?.trimmingCharacters(in: .whitespacesAndNewlines), !notice.isEmpty { return notice }
        if let reply = run?.lastReply?.trimmingCharacters(in: .whitespacesAndNewlines), !reply.isEmpty { return reply }
        return informativeHeadline
    }

    private static let boxDrawing = NSRegularExpression.fixed(#"[─━—_=\-│┃╭╮╰╯]{3,}"#)
    private static let multiSpace = NSRegularExpression.fixed(#"\s{2,}"#)
    private static let homePrefix = NSRegularExpression.fixed(#"^/(Users|home)/[^/]+"#)
    private static let userAtHost = NSRegularExpression.fixed(#"^[\w.-]+@[\w.-]+([\s:]|$)"#)

    var informativeHeadline: String? {
        guard let raw = screen.headline else { return nil }
        let words = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.properties.generalCategory != .privateUse }))
        let h = Self.multiSpace.replacing(in: Self.boxDrawing.replacing(in: words, with: " "), with: " ")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "—–-:|·─━")))
        guard h.unicodeScalars.filter({ CharacterSet.letters.contains($0) }).count >= 3 else { return nil }
        let lower = h.lowercased()
        let home = Self.homePrefix.replacing(in: path, with: "~")
        let repeats = [name, host, hostLabel, path, home, (path as NSString).lastPathComponent].map { $0.lowercased() }
        if repeats.contains(lower) { return nil }
        if Self.userAtHost.matches(h) { return nil }
        if let last = h.last, "$%#❯>".contains(last), h.count < 80 { return nil }
        if !h.contains(" ") && h.count <= 32 { return nil }
        // Claude's tool output, such as a command it ran, isn't something it said.
        if h.hasPrefix("⎿") { return nil }
        let boilerplate = ["didn't finish before the previous session ended", "resume this session with",
                           "press ctrl-c again to exit", "last login:",
                           "enter to confirm", "esc to cancel", "remote control disconnected",
                           "automatic replies were not resumed", "running in the background"]
        if (boilerplate + Agents.boilerplate).contains(where: lower.contains) { return nil }
        return h
    }
}

/// An agent's own record of a run in a tmux pane, from its registry on the host.
struct AgentRun: Codable, Hashable, Sendable {
    var kind: AgentKind
    var pid: Int
    var conversation: String
    /// The status word the agent reports in its registry.
    var status: String
    /// The tmux pane it runs in, e.g. %4.
    var pane: String
    var name: String?
    var title: String?
    /// When the last message went either way.
    var lastMessage: Date?
    /// The first line of the agent's last reply, from its transcript.
    var lastReply: String? = nil
    /// For an agent whose terminal can open its other conversations (agy's Agent View): the
    /// conversation the run started with, and its title when another is open now.
    var home: String? = nil
    var homeTitle: String? = nil

    /// Whether the terminal shows another conversation than the one the run started with.
    var awayFromHome: Bool { home.map { !$0.isEmpty && $0 != conversation } ?? false }
}
