import SwiftUI
#if DEBUG

/// Made-up sessions and a conversation for screenshots, launched with SWARM_DEMO=1. The app
/// makes no SSH connections in demo mode. On the Mac the demo shares the real app's settings,
/// so it saves them first and puts them back when it quits or on the next launch after a crash.
@MainActor
enum DemoMode {
    nonisolated static var isOn: Bool { DebugFlag.demo.isSet }

    static let host = Host(name: "mac", address: "mac", user: "you")
    /// A second machine, a Mac mini, for agents that run while the laptop is away.
    static let mini = Host(name: "mini", address: "mini", user: "you")

    /// The session the screenshots open.
    static let mainSession = TmuxSession.id(host: host.name, socket: nil, name: "web-app")

    // MARK: - Sessions

    static func apply(to model: AppModel) {
        #if os(macOS)
        saveSettings()
        #endif
        model.hosts.hosts = [host, mini]
        model.hosts.defaultHostName = host.name
        let now = Date.now
        func session(_ name: String, _ command: String, on machine: Host = host, minutesAgo: Double, tail: [String], branch: String? = nil) -> TmuxSession {
            var s = TmuxSession(host: machine.name, socket: nil, name: name, windows: 1, attached: false,
                                activity: now.addingTimeInterval(-minutesAgo * 60), created: now.addingTimeInterval(-86_400),
                                command: command, path: "/Users/you/Developer/\(name)", tail: tail, branch: branch)
            s.readScreen()
            return s
        }
        let sessions = [
            session("web-app", "claude", minutesAgo: 2, tail: DebugFlag.demoQuestions.isSet ? question : idle, branch: "dark-mode"),
            session("api", "codex", on: mini, minutesAgo: 0, tail: working("Running the integration tests")),
            session("ios-app", "agy", minutesAgo: 1, tail: idle),
            session("paper-notes", "claude", minutesAgo: 40, tail: idle),
            session("benchmarks", "zsh", on: mini, minutesAgo: 12, tail: ["$ "]),
            session("docs", "claude", minutesAgo: 180, tail: idle),
        ]
        let marks = model.sessions.marks
        marks.showDemo(order: sessions.map(\.id),
                       tags: [sessions[0].id: .blue, sessions[1].id: .blue, sessions[2].id: .blue, sessions[5].id: .blue],
                       icons: [sessions[0].id: "globe", sessions[1].id: "server.rack", sessions[2].id: "iphone"],
                       groups: [sessions[3].id: "Research", sessions[4].id: "Research"])
        model.sessions.showDemo(sessions)
        // Selected, the session covers the list on iPhone; the list shot asks for the list instead.
        if !DebugFlag.listOpen.isSet { model.selectedID = mainSession }
        if let t = unreadFrom { marks.readUpTo[mainSession] = t }
        model.isRestoringSelection = false
    }

    /// Two questions asked together, the first open.
    private static let question = [
        "────────────────────────────────────────────────────────────",
        " ←  ☐ Migration  ☐ Default  ✔ Submit  →",
        "",
        "Should the migration copy each browser's saved theme to the account on first sign-in?",
        "",
        "❯ 1. Copy it (Recommended)",
        "     The theme people picked carries over.",
        "  2. Start from System",
        "     Everyone starts on the default once.",
        "  3. Type something.",
        "────────────────────────────────────────────────────────────",
        "  4. Chat about this",
        "",
        "Enter to select · ↑/↓ to navigate · Esc to cancel",
    ]

    private static let idle = ["╭────────────────────────────────────────╮", "│ >                                      │",
                               "╰────────────────────────────────────────╯", "  ⏵⏵ accept edits on"]
    private static func working(_ what: String) -> [String] {
        ["⏺ Running the integration tests against the staging database.", "", "✻ \(what)… (esc to interrupt)"] + idle
    }

    // MARK: - Conversation

    /// The transcript a demo session shows, in Claude Code's format.
    static func transcript(for session: TmuxSession) -> String {
        session.id == mainSession ? webApp : short(for: session.name)
    }

    private static var webApp: String {
        var lines: [[String: Any]] = []
        var n = 0
        func id() -> String { n += 1; return "demo-\(n)" }
        func user(_ text: String) { lines.append(["type": "user", "uuid": id(), "message": ["role": "user", "content": text]]) }
        func say(_ text: String) {
            lines.append(["type": "assistant", "uuid": id(), "message": ["role": "assistant", "model": "claude-opus-5-5", "id": id(),
                                                                       "content": [["type": "text", "text": text]]]])
        }
        func tool(_ name: String, _ input: [String: Any], result: String) {
            let tid = "toolu_" + id()
            lines.append(["type": "assistant", "uuid": id(), "message": ["role": "assistant", "model": "claude-opus-5-5", "id": id(),
                                                                       "content": [["type": "tool_use", "id": tid, "name": name, "input": input]]]])
            lines.append(["type": "user", "uuid": id(), "message": ["role": "user",
                                                                  "content": [["type": "tool_result", "tool_use_id": tid, "content": result, "is_error": false]]]])
        }

        user("Why does the billing page flash white before it loads?")
        say("Reading the billing page and its loader.")
        tool("Read", ["file_path": "/Users/you/Developer/web-app/src/billing/BillingPage.tsx"], result: "export function BillingPage() {\n  …\n}")
        tool("Grep", ["pattern": "Suspense", "path": "src"], result: "src/App.tsx:14\nsrc/billing/BillingPage.tsx:8")
        say("""
        The page renders an empty `<Suspense>` fallback with a white background while the invoices load. The rest of the app uses the shared skeleton, which takes the theme's background color.

        I'll swap the fallback for `<PageSkeleton />`, so the page keeps its background and shows the layout while it loads.
        """)
        tool("Edit", ["file_path": "/Users/you/Developer/web-app/src/billing/BillingPage.tsx",
                      "old_string": "<Suspense fallback={<div />}>",
                      "new_string": "<Suspense fallback={<PageSkeleton />}>"],
             result: "The file has been updated.")
        tool("Bash", ["command": "npm test -- billing", "description": "Run the billing tests"], result: "Tests: 8 passed, 8 total")
        say("Fixed. The billing page now shows the skeleton in the theme's background color, and all 8 billing tests pass.")
        user("The settings page needs a dark mode toggle. Follow the system setting by default.")
        say("I'll add a theme setting with three choices: System, Light and Dark. Reading the settings page first.")
        tool("Read", ["file_path": "/Users/you/Developer/web-app/src/settings/SettingsPage.tsx"], result: "export function SettingsPage() {\n  …\n}")
        tool("Grep", ["pattern": "prefers-color-scheme", "path": "src"], result: "src/theme/tokens.css:12")
        tool("Edit", ["file_path": "/Users/you/Developer/web-app/src/settings/ThemePicker.tsx",
                      "old_string": "export const themes = [\"light\", \"dark\"]",
                      "new_string": "export const themes = [\"system\", \"light\", \"dark\"]\nexport const defaultTheme = \"system\""],
             result: "The file has been updated.")
        tool("Bash", ["command": "npm test -- settings", "description": "Run the settings tests"], result: "Tests: 13 passed, 13 total")
        say("""
        The toggle is in. Settings › Appearance now has three choices:

        - **System** follows the operating system, and is the default.
        - **Light** and **Dark** override it, and the choice is saved per browser.

        The picker reads the system setting through a media query, so switching the system theme updates the page at once:

        ```ts
        const prefersDark = matchMedia("(prefers-color-scheme: dark)")
        prefersDark.addEventListener("change", applyTheme)
        ```

        All 13 settings tests pass. Shall I open a pull request?
        """)
        user("Yes, open the pull request.")
        tool("Bash", ["command": "gh pr create --fill", "description": "Open the pull request"], result: "https://github.com/you/web-app/pull/128")
        say("Opened [#128](https://github.com/you/web-app/pull/128): Dark mode toggle in Settings, following the system by default.")
        if DebugFlag.demoQuestions.isSet {
            user("Add the theme to the account settings too.")
            let checkpoint = "Where should the theme be saved? localStorage keeps it per browser. The account keeps it across devices but needs a migration."
            let scope = "Should the dark theme also cover the marketing pages?"
            tool("AskUserQuestion", ["questions": [
                ["question": checkpoint, "header": "Storage", "multiSelect": false, "options": [
                    ["label": "Account (Recommended)", "description": "Follows you across devices."],
                    ["label": "localStorage", "description": "No migration."]]],
                ["question": scope, "header": "Scope", "multiSelect": false, "options": [
                    ["label": "App only (Recommended)", "description": "Marketing keeps its light design."],
                    ["label": "Everywhere", "description": "One theme for every page."]]]]],
                 result: "Your questions have been answered: \"\(checkpoint)\"=\"Account (Recommended)\", \"\(scope)\"=\"Keep marketing light, but match the footer.\". You can now continue with these answers in mind.")
            say("Saving the theme on the account, with a migration for the new column.")
        }
        if let path = DebugFlag.demoReply.value, let text = try? String(contentsOfFile: path, encoding: .utf8) {
            user("How did the run go?")
            // As another session's report, the way it arrives, framing and all.
            lines.append(["type": "user", "uuid": id(), "isMeta": true, "message": ["role": "user", "content":
                "Another Claude session sent a message:\n<cross-session-message from=\"uds:/tmp/demo.sock\" from-name=\"gpu-kernels\">\n"
                + text + "\n</cross-session-message>"]])
        }
        // A minute apart, the last just now, so the unread line has times to go by.
        let start = Date.now.addingTimeInterval(-60 * Double(lines.count))
        for i in lines.indices {
            lines[i]["timestamp"] = start.addingTimeInterval(60 * Double(i)).ISO8601Format()
        }
        return lines.compactMap { try? JSONSerialization.data(withJSONObject: $0) }
            .compactMap { String(data: $0, encoding: .utf8) }.joined(separator: "\n")
    }

    /// With `SWARM_DEMO_UNREAD`, the main session opens unread from halfway down its messages.
    static var unreadFrom: Double? {
        guard DebugFlag.demoUnread.isSet else { return nil }
        let count = webApp.split(separator: "\n").count
        return Date.now.addingTimeInterval(-60 * Double(count) / 2).timeIntervalSince1970
    }

    private static func short(for name: String) -> String {
        let pairs: [(String, String)] = [
            ("Summarize what changed in the release branch.", "The release branch adds offline sync, fixes two crashes on launch, and updates the onboarding screens."),
        ]
        return pairs.enumerated().flatMap { i, pair -> [String] in
            [["type": "user", "uuid": "\(name)-u\(i)", "message": ["role": "user", "content": pair.0]],
             ["type": "assistant", "uuid": "\(name)-a\(i)", "message": ["role": "assistant", "model": "claude-opus-5-5", "id": "\(name)-m\(i)",
                                                                       "content": [["type": "text", "text": pair.1]]]]]
                .compactMap { try? JSONSerialization.data(withJSONObject: $0) }.compactMap { String(data: $0, encoding: .utf8) }
        }.joined(separator: "\n")
    }

    /// The screen a demo conversation reads, as its session's tail.
    static func screen(for session: TmuxSession) -> [String] { session.tail }

    // MARK: - Settings on the Mac

    #if os(macOS)
    private static var backup: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Swarm/settings-before-demo.plist")
    }

    /// Saves the real app's settings to a file, and puts them back when the demo quits.
    private static func saveSettings() {
        guard let id = Bundle.main.bundleIdentifier,
              let domain = UserDefaults.standard.persistentDomain(forName: id) else { return }
        try? FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: backup.path) {
            (domain as NSDictionary).write(to: backup, atomically: true)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { restoreSettings() }
        }
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated { restoreSettings() }
            exit(0)
        }
        source.resume()
        termination = source
    }

    private static var termination: DispatchSourceSignal?

    /// Puts the settings saved before a demo back; run at every launch outside demo mode too.
    static func restoreSettings() {
        guard let id = Bundle.main.bundleIdentifier,
              let saved = NSDictionary(contentsOf: backup) as? [String: Any] else { return }
        UserDefaults.standard.setPersistentDomain(saved, forName: id)
        UserDefaults.standard.synchronize()
        try? FileManager.default.removeItem(at: backup)
    }
    #endif
}
#endif

#if DEBUG
/// The demo's files: the web-app folder, read by the file browser and panes in demo mode.
enum DemoFiles {
    static let root = "/Users/you/Developer/web-app"

    private static let folders: [String: [String]] = [
        root: ["docs/", "src/", "tests/", "package.json", "README.md", "tsconfig.json"],
        root + "/docs": ["design.md", "release-notes.md", "walkthrough.mp4"],
        root + "/src": ["settings/", "theme/", "App.tsx", "main.tsx"],
        root + "/src/settings": ["SettingsPage.tsx", "ThemePicker.tsx"],
        root + "/src/theme": ["tokens.css"],
        root + "/tests": ["ThemePicker.test.tsx"],
    ]

    static func list(_ path: String) -> [RemoteEntry] {
        let folder = path.hasSuffix("/") ? String(path.dropLast()) : path
        return (folders[folder] ?? []).map { name in
            let dir = name.hasSuffix("/")
            let clean = dir ? String(name.dropLast()) : name
            return RemoteEntry(name: clean, path: folder + "/" + clean, isDirectory: dir,
                               size: UInt64(read(folder + "/" + clean)?.utf8.count ?? 2048),
                               modified: Date.now.addingTimeInterval(-Double(clean.count) * 900))
        }
    }

    /// A file's bytes written to `url`: the demo video from `SWARM_DEMO_VIDEO`, a local file
    /// path, and any other file's made-up text.
    static func download(_ path: String, to url: URL) throws {
        if FileKind(name: path) == .video {
            guard let source = DebugFlag.demoVideo.value else { throw CocoaError(.fileNoSuchFile) }
            try FileManager.default.copyItem(at: URL(fileURLWithPath: source), to: url)
        } else {
            try Data((read(path) ?? "").utf8).write(to: url)
        }
    }

    static func read(_ path: String) -> String? {
        switch (path as NSString).lastPathComponent {
        case "README.md": readme
        case "design.md": design
        case "package.json": #"{ "name": "web-app", "version": "2.4.0", "scripts": { "dev": "vite", "test": "vitest" } }"#
        case "ThemePicker.tsx": themePicker
        default: "// \((path as NSString).lastPathComponent)\n"
        }
    }

    private static let readme = """
    ---
    status: active
    owner: web team
    ---

    # Web app

    The customer dashboard: accounts, billing, and settings, in one React app.

    ## Getting started

    1. Install the dependencies.
    2. Start the dev server, which reloads on every save.

    ```sh
    npm install
    npm run dev
    ```

    ## Theme

    Settings › Appearance offers **System**, **Light**, and **Dark**. System follows the operating system and is the default.

    | Setting | Saved in | Default |
    | --- | --- | --- |
    | Theme | localStorage | System |
    | Language | account | English |

    > Run `npm test` before every pull request. The settings tests take 3s.
    """

    private static let design = """
    # Dark mode

    ## Goals

    - Follow the system setting by default.
    - Let people override it per browser.
    - Keep contrast at 4.5:1 or better for body text.

    ## Tokens

    Every color comes from `tokens.css`, with a light and a dark value for each token.
    """

    private static let themePicker = """
    import { useEffect, useState } from "react"

    export const themes = ["system", "light", "dark"] as const
    export const defaultTheme = "system"

    export function ThemePicker() {
      const [theme, setTheme] = useState(localStorage.theme ?? defaultTheme)
      useEffect(() => applyTheme(theme), [theme])
      return (
        <select value={theme} onChange={e => setTheme(e.target.value)}>
          {themes.map(t => <option key={t}>{t}</option>)}
        </select>
      )
    }
    """
}
#endif
