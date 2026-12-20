import Foundation
import Observation

/// A machine that runs tmux.
struct Host: Codable, Hashable, Identifiable, Sendable {
    var id: String { name }
    /// The short name used everywhere in the UI, same as the ssh alias.
    var name: String
    /// The address to dial: the Tailscale MagicDNS name, so the host is reachable off the home network too.
    var address: String
    var user: String = Host.defaultUser
    var port: Int = 22
    /// Extra tmux servers on named sockets (tmux -L), like studio:reachy.
    var sockets: [String] = []
    /// Where the New Session sheet starts; nil means the default folder.
    var folder: String?

    /// SWARM_USER from .env, else the local user name.
    static let defaultUser = AppConfig.string("SwarmUser") ?? NSUserName()
    /// SWARM_START_FOLDER from .env, else ~/Developer.
    static let defaultFolder = AppConfig.string("SwarmStartFolder") ?? "~/Developer"
    var startFolder: String {
        let f = folder?.trimmingCharacters(in: .whitespaces) ?? ""
        return f.isEmpty ? Host.defaultFolder : f
    }
}

extension Host {
    /// The hosts from SWARM_HOSTS in .env; the first is the default for new sessions.
    static var defaults: [Host] { AppConfig.hosts }

    /// Whether this is the Mac the app runs on: localhost, or this Mac's network name, which is
    /// also its tailnet name. Never on iPhone and iPad.
    var isThisMac: Bool {
        #if os(macOS)
        let names = [name, address].map(Self.firstLabel)
        if names.contains("localhost") || address == "127.0.0.1" { return true }
        return names.contains(Self.firstLabel(ProcessInfo.processInfo.hostName))
        #else
        false
        #endif
    }

    /// `studio` from `studio.tail1234.ts.net` or `studio.local`, lowercased.
    static func firstLabel(_ name: String) -> String {
        name.split(separator: ".").first.map { $0.lowercased() } ?? ""
    }
}

@Observable
final class HostStore {
    var hosts: [Host] { didSet { save() } }
    var defaultHostName: String { didSet { UserDefaults.standard.set(defaultHostName, forKey: DefaultsKey.defaultHost) } }

    init() {
        if let data = UserDefaults.standard.data(forKey: DefaultsKey.hosts),
           let saved = try? JSONDecoder().decode([Host].self, from: data), !saved.isEmpty {
            let seen = Set(UserDefaults.standard.stringArray(forKey: DefaultsKey.seenDefaultHosts)
                           ?? Host.defaults.prefix(6).map(\.name))
            hosts = saved + Host.defaults.filter { d in !seen.contains(d.name) && !saved.contains { $0.name == d.name } }
        } else {
            hosts = Host.defaults
        }
        UserDefaults.standard.set(Host.defaults.map(\.name), forKey: DefaultsKey.seenDefaultHosts)
        defaultHostName = UserDefaults.standard.string(forKey: DefaultsKey.defaultHost) ?? Host.defaults.first?.name ?? ""
        save()
    }

    var defaultHost: Host? { hosts.first { $0.name == defaultHostName } ?? hosts.first }

    /// Where a new session starts: this Mac when it's one of the machines, else the default.
    var newSessionHost: Host? { hosts.first(where: \.isThisMac) ?? defaultHost }

    /// The machines for picking one, this Mac first.
    var thisMacFirst: [Host] { hosts.filter(\.isThisMac) + hosts.filter { !$0.isThisMac } }

    func host(named name: String) -> Host? { hosts.first { $0.name == name } }

    func resetToDefaults() {
        hosts = Host.defaults
        defaultHostName = Host.defaults.first?.name ?? ""
    }

    private func save() {
        if let data = try? JSONEncoder().encode(hosts) {
            UserDefaults.standard.set(data, forKey: DefaultsKey.hosts)
        }
    }
}

/// Small display preferences.
@Observable
final class Preferences {
    /// The terminal's text size, fixed to match Ghostty on the Mac.
    let fontSize: Double = 12
    var refreshInterval: Double { didSet { UserDefaults.standard.set(refreshInterval, forKey: DefaultsKey.refreshInterval) } }
    /// Esc, Ctrl, Tab and arrows above the keyboard; off by default, since hardware keyboards have them.
    var showKeyBar: Bool { didSet { UserDefaults.standard.set(showKeyBar, forKey: DefaultsKey.showKeyBar) } }
    /// Default light/dark appearance for terminals across all sessions.
    var terminalAppearance: TerminalAppearance {
        didSet { UserDefaults.standard.set(terminalAppearance.rawValue, forKey: DefaultsKey.terminalAppearance) }
    }
    /// Per-session terminal appearance overrides (`light` or `dark`), keyed by session ID.
    var sessionTerminalAppearances: [String: TerminalAppearance] {
        didSet {
            let raw = sessionTerminalAppearances.mapValues(\.rawValue)
            UserDefaults.standard.set(raw, forKey: DefaultsKey.terminalSessionAppearances)
        }
    }

    init() {
        UserDefaults.standard.removeObject(forKey: DefaultsKey.legacyFontSize)
        let refresh = UserDefaults.standard.double(forKey: DefaultsKey.refreshInterval)
        refreshInterval = refresh > 0 ? refresh : 6
        showKeyBar = UserDefaults.standard.bool(forKey: DefaultsKey.showKeyBar)
        terminalAppearance = UserDefaults.standard.string(forKey: DefaultsKey.terminalAppearance)
            .flatMap(TerminalAppearance.init(rawValue:)) ?? .matchApp
        let saved = UserDefaults.standard.dictionary(forKey: DefaultsKey.terminalSessionAppearances) as? [String: String] ?? [:]
        sessionTerminalAppearances = saved.compactMapValues { raw in
            guard let value = TerminalAppearance(rawValue: raw), value != .matchApp else { return nil }
            return value
        }
    }

    /// The per-session override for `sessionID`, or `.matchApp` when following the global setting.
    func terminalAppearanceOverride(for sessionID: String) -> TerminalAppearance {
        sessionTerminalAppearances[sessionID] ?? .matchApp
    }

    /// Sets or clears a per-session terminal appearance override.
    func setTerminalAppearance(_ value: TerminalAppearance, for sessionID: String) {
        if value == .matchApp {
            sessionTerminalAppearances.removeValue(forKey: sessionID)
        } else {
            sessionTerminalAppearances[sessionID] = value
        }
    }

    /// The effective terminal appearance for `sessionID`: session override if set, else global default.
    func effectiveTerminalAppearance(for sessionID: String) -> TerminalAppearance {
        sessionTerminalAppearances[sessionID] ?? terminalAppearance
    }
}
