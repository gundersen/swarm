import Foundation

/// `KEY=value` lines, as the APNs config and each phone's file hold them. Quotes around a value are dropped.
public enum Pairs {
    public static func parse(_ text: String) -> [String: String] {
        var pairs: [String: String] = [:]
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, key.allSatisfy({ ($0.isUppercase && $0.isASCII) || $0 == "_" }) else { continue }
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\"") { value.removeFirst() }
            if value.hasSuffix("\"") { value.removeLast() }
            pairs[key] = value
        }
        return pairs
    }
}

/// A Claude Code event's push: the session needs you, or it finished.
public enum PushKind: String, Codable, Sendable {
    case needs, done
}

/// The tmux session a push is about, as Swarm names it.
public struct PushSession: Codable, Equatable, Sendable {
    public var name: String
    /// `socket/name`, empty socket for the default server: the key rules and focus use.
    public var key: String
    public var socket: String
    /// Someone typed in it in the last 45 seconds.
    public var typing: Bool

    public init(name: String, key: String, socket: String, typing: Bool = false) {
        self.name = name
        self.key = key
        self.socket = socket
        self.typing = typing
    }

    /// For `--test`, or a message from outside tmux: no session to open.
    public static func none(_ name: String) -> PushSession { PushSession(name: name, key: "", socket: "") }

    /// The id the app gives the session on that phone, host/socket/name; empty with no session.
    public func id(onHost host: String) -> String { key.isEmpty ? "" : "\(host)/\(key)" }
}

/// A phone the app registered on this host: ~/.cache/swarm/push/<token>, `KEY=value` lines for its
/// settings, `S<tab>rule<tab>socket/name` for each session with its own rule, and `FOCUS=<time> <key>`
/// for the session open on its screen, which the app writes while it's in front.
public struct Phone: Codable, Equatable, Sendable {
    public var token: String
    public var settings: [String: String]
    public var rules: [String: String]

    public static func isValidToken(_ token: String) -> Bool {
        (64...200).contains(token.count) && token.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    /// Nil for a file that isn't a phone, or misses a setting a push needs.
    public static func parse(token: String, text: String) -> Phone? {
        guard isValidToken(token) else { return nil }
        let settings = Pairs.parse(text)
        var rules: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard f.count == 3, f[0] == "S", !f[1].isEmpty, f[1].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }),
                  !f[2].isEmpty else { continue }
            rules[String(f[2])] = String(f[1])
        }
        guard settings["TOPIC"]?.isEmpty == false, settings["HOST"]?.isEmpty == false,
              ["sandbox", "production"].contains(settings["ENV"] ?? "") else { return nil }
        return Phone(token: token, settings: settings, rules: rules)
    }

    public var host: String { settings["HOST"] ?? "" }
    public var env: String { settings["ENV"] ?? "" }
    public var topic: String { settings["TOPIC"] ?? "" }

    /// How the phone takes finished sessions: off, quiet (into Notification Center) or banner.
    public var finishedStyle: String {
        let done = settings["DONE"] ?? ""
        return done == "quiet" || done == "banner" ? done : "off"
    }

    /// The plan usage, in percent, at which the phone wants a push; nil when it wants none.
    public var usageThreshold: Int? {
        guard let share = Int(settings["USAGE"] ?? ""), (1...100).contains(share) else { return nil }
        return share
    }

    /// Whether the phone wants this push, by its settings and its rule for the session.
    public func wants(_ kind: PushKind, _ session: PushSession) -> Bool {
        let rule = rules[session.key] ?? ""
        if rule == "off" { return false }
        if session.typing && (settings["QUIET"] ?? "1") == "1" { return false }
        if rule == "everything" { return true }
        if rule == "needsYou" { return kind == .needs }
        if kind == .needs { return (settings["NEEDS"] ?? "1") == "1" }
        return finishedStyle != "off"
    }

    /// The phone shows a Live Activity, which a push can wake Swarm to bring up to date.
    public var isLive: Bool { settings["LIVE"] == "1" }

    /// The session open on the phone's screen and when the app last said so, in this host's clock.
    public var focus: (key: String, at: Double)? {
        guard let value = settings["FOCUS"], let space = value.firstIndex(of: " "),
              let at = Double(value[..<space]) else { return nil }
        let key = String(value[value.index(after: space)...])
        return key.isEmpty ? nil : (key, at)
    }

    /// The app refreshes the focus every 10 seconds while the session is on screen, and clears it when
    /// the app leaves the front; a focus older than this went stale, such as when the phone locked.
    public static let focusWindow: Double = 20

    /// Whether the user is looking at the session on this phone: then a push for it is noise.
    public func isLooking(at session: PushSession, now: Double) -> Bool {
        guard !session.key.isEmpty, let focus, focus.key == session.key else { return false }
        return now - focus.at < Self.focusWindow && focus.at <= now + 5
    }
}

/// One push, ready to send: to Apple from here, or handed to a relay.
public struct OutgoingPush: Codable, Equatable, Sendable {
    public var token: String
    public var env: String
    public var topic: String
    /// Lets the push replace the app's own notification for the session; empty when the id isn't plain enough.
    public var collapse: String
    public var payload: Data
    /// "alert", or "background" for a silent push that only wakes the app.
    public var type: String

    public init(token: String, env: String, topic: String, collapse: String, payload: Data, type: String = "alert") {
        self.token = token
        self.env = env
        self.topic = topic
        self.collapse = collapse
        self.payload = payload
        self.type = type
    }

    public var isBackground: Bool { type == "background" }

    /// An alert that also wakes Swarm, which counts as the phone's wake.
    public var wakesApp: Bool {
        guard let aps = (try? JSONSerialization.jsonObject(with: payload) as? [String: Any])?["aps"] as? [String: Any] else { return false }
        return aps["content-available"] as? Int == 1
    }

    /// A silent push that wakes Swarm in the background to read the sessions and update its Live
    /// Activity: nothing about the session goes in it.
    public static func wake(for phone: Phone) -> OutgoingPush {
        let data = (try? JSONSerialization.data(withJSONObject: ["aps": ["content-available": 1]], options: [.sortedKeys])) ?? Data()
        return OutgoingPush(token: phone.token, env: phone.env, topic: phone.topic, collapse: "", payload: data, type: "background")
    }

    /// A session needing you comes as a banner, with sound unless another push just made one. A finished
    /// one comes quietly unless the phone asks for a banner. Needing you sorts above finished in the stack.
    /// `message` is the transcript entry the push is about, so a tap opens the conversation there.
    public static func make(for phone: Phone, session: PushSession, kind: PushKind, title: String, body: String,
                            sound: Bool, message: String? = nil) -> OutgoingPush {
        let id = session.id(onHost: phone.host)
        let quiet = kind == .done && phone.finishedStyle != "banner"
        var aps: [String: Any] = [
            "alert": ["title": title, "body": body],
            "interruption-level": quiet ? "passive" : "active",
            "relevance-score": kind == .needs ? 1 : 0.4,
        ]
        if sound && !quiet && (phone.settings["SOUND"] ?? "1") != "0" { aps["sound"] = "default" }
        // Wakes Swarm too, to bring its Live Activity up to date.
        if phone.isLive { aps["content-available"] = 1 }
        var payload: [String: Any] = ["aps": aps]
        if !id.isEmpty {
            aps["thread-id"] = id
            payload["aps"] = aps
            payload["session"] = id
            if let message, !message.isEmpty { payload["message"] = message }
        }
        let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return OutgoingPush(token: phone.token, env: phone.env, topic: phone.topic, collapse: collapseID("needs-\(id)"), payload: data)
    }

    /// A plan window reaching the phone's share: a banner with no session to open. Its id replaces the
    /// push about the same window from another host signed in to the same account.
    public static func usage(for phone: Phone, agent: String, window: String, title: String, body: String,
                             sound: Bool) -> OutgoingPush {
        var aps: [String: Any] = ["alert": ["title": title, "body": body], "interruption-level": "active", "relevance-score": 0.8]
        if sound && (phone.settings["SOUND"] ?? "1") != "0" { aps["sound"] = "default" }
        let data = (try? JSONSerialization.data(withJSONObject: ["aps": aps], options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return OutgoingPush(token: phone.token, env: phone.env, topic: phone.topic, collapse: collapseID("usage-\(agent)-\(window)"),
                            payload: data)
    }

    /// The id that lets a push replace an earlier one, when it's plain enough for a header: a session
    /// name can hold anything, and Apple takes at most 64 bytes.
    public static func collapseID(_ id: String) -> String {
        guard let prefix = ["needs-", "usage-"].first(where: id.hasPrefix), id.utf8.count <= 64, id.count > prefix.count else { return "" }
        let ok = id.dropFirst(prefix.count).allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._/-".contains($0)) }
        return ok ? id : ""
    }

    /// One line for a relay's `swarm-push --deliver`: token, env, topic, collapse id or -, base64 payload,
    /// and the push type. A relay from before the type reads the first five.
    public var relayLine: String {
        [token, env, topic, collapse.isEmpty ? "-" : collapse, payload.base64EncodedString(), type].joined(separator: "\t")
    }

    public static func fromRelayLine(_ line: String) -> OutgoingPush? {
        let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard f.count >= 5, Phone.isValidToken(f[0]), f[1] == "sandbox" || f[1] == "production",
              let payload = Data(base64Encoded: f[4]) else { return nil }
        let type = f.count > 5 && f[5] == "background" ? "background" : "alert"
        return OutgoingPush(token: f[0], env: f[1], topic: f[2], collapse: f[3] == "-" ? "" : f[3], payload: payload, type: type)
    }

    /// A relay's answers, picked out of whatever a login shell printed around them.
    public static func relayResults(_ output: String) -> [String: String] {
        var results: [String: String] = [:]
        for line in output.split(separator: "\n") {
            let words = line.split(separator: " ")
            for (i, word) in words.enumerated() where i + 1 < words.count && Phone.isValidToken(String(word)) {
                let status = String(words[i + 1])
                if status == "ok" || status == "gone" || status.hasPrefix("fail") { results[String(word)] = status }
            }
        }
        return results
    }
}

/// Text for a push body.
public enum PushText {
    /// One line, at most `limit` characters, the cut marked.
    public static func oneLine(_ text: String, limit: Int) -> String {
        let flat = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return flat.count > limit ? String(flat.prefix(limit - 1)) + "…" : flat
    }

    /// The start of Claude's last reply, from the end of its transcript: Markdown marks dropped, 180 characters.
    /// The id of Claude's last entry in the transcript, or of its last with words in it: the
    /// message a push is about.
    public static func lastEntry(transcriptTail data: Data, withText: Bool) -> String? {
        var id: String?
        for line in data.split(separator: 0x0A) {
            guard line.count > 20, String(decoding: line, as: UTF8.self).contains("\"type\":\"assistant\""),
                  let entry = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  entry["type"] as? String == "assistant", let uuid = entry["uuid"] as? String,
                  let content = (entry["message"] as? [String: Any])?["content"] as? [[String: Any]] else { continue }
            let words = content.contains { $0["type"] as? String == "text" && ($0["text"] as? String)?.contains(where: { !$0.isWhitespace }) == true }
            if words || !withText { id = uuid }
        }
        return id
    }

    public static func lastReply(transcriptTail data: Data) -> String? {
        var reply: String?
        for line in data.split(separator: 0x0A) {
            guard line.count > 20, String(decoding: line, as: UTF8.self).contains("\"type\":\"assistant\""),
                  let entry = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let message = entry["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]] else { continue }
            let text = content.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: " ")
            if text.contains(where: { !$0.isWhitespace }) { reply = text }
        }
        guard let reply else { return nil }
        let plain = reply.filter { !"*_`#>".contains($0) }
        let line = oneLine(plain, limit: 180)
        return line.isEmpty ? nil : line
    }
}
