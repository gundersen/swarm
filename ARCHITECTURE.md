# Swarm architecture

A native iPhone, iPad and Mac client for tmux sessions and the coding agents in them, on your machines over SSH. SwiftUI and Observation, no other app framework. Setup is in [README.md](README.md).

## Folders

Everything lives in `Swarm/`.

| Folder | Owns |
|---|---|
| `App/` | the iOS entry, `AppModel` (stores, open terminals, the windows; `+Lifecycle`), `MainWindow` and `WindowState` (each window's session, sidebar and sheets; the model's properties of the same names act on the window in front), the root layout |
| `Model/` | `Host` and `HostStore`, `Preferences`, `Machine`, `AgentState`, `AppConfig` (the build's `.env` values) |
| `SSH/` | `ConnectionPool` (a registry of `HostConnection`s that runs `RemoteCommand`s and opens `RemoteStream`s), `RemoteCommand` (one command with its timeout, retry rule and parser), `HostConnection` (one actor per host: the client, its SFTP channel, keepalive, reconnect backoff, a status, and a new connection when the host refuses channels, since sshd counts a closed channel until its command ends), `ChannelBudget` (commands queue for a channel under sshd's per-connection limit), `Shell` (`shellQuoted`, `homebrewPATH`, `tmuxWithTimeout`), `DeviceKey` (this device's Secure Enclave key, `AccessLine`), `DeviceAccess` (devices with access, requests through iCloud Drive), `KeyStore` (the old shared key, until removed), `SyncedKeychain`, `PortForward` |
| `Tmux/` | `TmuxSession`, `TmuxCommand` (every tmux command), `HostScan` (the scan script and its parser), `HostMonitor` (one per host: its scan stream, polls and command watch), `ScanFrames` (cuts the stream into scans), `SessionStore` (takes in what the monitors find), `SessionOrdering` (the order, a pure function), `SessionCache`, `SessionRestore` (starts a machine's sessions again after it restarts), `HostProvisioner` (once per connection: the host kit, push tokens, machine detection), `AgentRequest` (what agents ask of other hosts, checked), `Marks` and `SessionMarks` (read, hidden, tags, one saved value), `StateLog` (marks shared across devices), `Sidebar` (the list's rows, worked out once per change), the session list |
| `Agents/` | `AgentPlugin` and `Agents.all`, `TranscriptSource` (the hooks a plugin gives the shared code); `Conversation` (the views' copy: wires the parts below and sets a property only when it changed); `TranscriptReader` (an actor: finds the transcript, reads its window, follows it, pages back, owns the parser and the thread), `TranscriptThread` (a value: items, blocks, tasks, title, built off the main actor and sent as copies), `TranscriptStream` (one host command following the transcript and the pane's screen, and its frames), `TranscriptFile` (whole-line byte-range reads), `TranscriptImage` (stand-ins for images left on the host, checked against the file as they're fetched); `ScreenReader` and `ScreenState` (the pane read through the plugin off the main actor); `AgentInput` (messages, answers, choices and modes through `PaneInput`, one at a time) with `PendingMessages` (sent, not yet in the transcript); `AgentExtrasReader` (usage, account and slash commands, each on its own clock); `ChatItems`, `AgentScreen`, `AgentExtras`, `AgentInstalls` |
| `Agents/<Name>/` | one agent: spotting it, its scan, screen, transcript parser, keys, extras and its own words, such as a review's submit row or an API key warning (`Claude/`, `Codex/`, `Pi/`) |
| `Conversation/` | the conversation UI: `ConversationView` and `UsageLine`; `ChatBlock` and `ChatBlocks` (items grouped into rows, regrouped from the first changed item); `MessageBody` with `MessageSegment`, `InlineMarkdown`, `FileLinks` and `ImageStrip`; `MarkdownDepth` (long paragraphs cut before MarkdownUI draws them, since it joins a paragraph's pieces into one `Text` that SwiftUI resolves by recursion); the thread (list, footer, overlays, find) in `Thread/`, with `NowRow` under it while the agent works (what it does now, from `TurnActivity`, and a quiet card when nothing comes for a while); `StepsRow` says what finished steps did, in `StepWords`' tenses, the composer and its text field in `Composer/`, rows and cards in `Rows/` |
| `Workspace/` | one session's screen (conversation or terminal), its toolbar, `FilePanels` and `FileInspector`, `NewSessionView` |
| `Files/` | remote files over SFTP (`RemoteFiles`, `RemoteEntry`, `RemoteDocument`, `FileKind`) and searches and lookups as `RemoteCommand`s, the browser, `PaneChrome`; one pane per file kind in `Panes/`; git status, diffs and worktrees in `Git/`, read-only |
| `Terminal/` | `TerminalSession` (SwiftTerm over SSH) and its host view; a terminal shown again resizes by a row and back, since tmux sizes a session for the device that resized or typed last |
| `Screen/` | a host's screen over VNC (`ScreenSession`, `ScreenRegistry`, the canvas), and `ClipboardSync`, which shares the clipboard both ways over SSH with `swarm clipboard` while the screen is live |
| `Settings/` | hosts, the SSH key, appearance |
| `Status/` | alerts, push registration and notification settings, the Live Activity, background refresh |
| `Commands/` | menu commands, the ⌘K panel, the shortcuts sheet |
| `Attachments/` | images going to an agent: fitting, pasting, the camera, markup |
| `Pins/` | pinned messages, as Markdown files in iCloud Drive |
| `Voice/` | on-device dictation with Voz |
| `DesignSystem/` | tokens (`Space`, `Radius`, `Size`, `Motion`), `Theme`, `Loading`, `EmptyState`, `StatusIndicator`, `floatingChrome()` |
| `Platform/` | UIKit and AppKit differences behind one name, `Log`, `DefaultsKey`, `TemporaryFiles` |
| `Mac/` | the Mac's entry, its Settings and Git windows, `LocalFolders` |
| `Shared/` | what the app shares with the Live Activity widget |
| `Debug/` | debug builds only: `DebugFlag` (the `SWARM_*` launch variables), `DebugLaunch` |

## Targets

`Swarm` (iPhone, iPad), `SwarmWidgets` (the Live Activity) and `SwarmMac` build from the same folder. `X+iOS.swift` is iOS-only and `X+Mac.swift` Mac-only, side by side with the same name and interface. `project.yml` excludes them by those patterns, and `Mac/` from iOS. Everything else is shared.

## Data flow

- **Sessions.** Each host has a `HostMonitor`. It follows a loop on the host that runs `HostScan`'s scan about every 1.5 seconds and sends it, framed, only when it changed, with a heartbeat every 15 seconds. When the stream fails or goes quiet, the monitor polls the same scan every few seconds and tries the stream again later. Either way it hands numbered scans to `SessionStore`, which keeps the newest and merges it. One scan returns the sessions, their panes, each agent's live runs and the state log's new bytes. The host caches each transcript's title and last reply by size, so an idle agent costs a `stat`. The parser and the state log run off the main actor, and `SessionStore` publishes `Sidebar` only when it changed.
- **Selection.** `AppModel` holds the selected session. `WorkspaceView` shows its conversation when the agent's plugin has a `TranscriptSource`, and its terminal otherwise.
- **Conversation.** `TranscriptReader` finds the transcript with the plugin's locate script, reads its last window with `TranscriptFile`, then follows it and the pane's screen over one `TranscriptStream`, polling when the stream is down. It parses new bytes into its `TranscriptThread`, which regroups only the `ChatBlocks` they touch, and sends the conversation a copy with each change, in order. `Conversation` takes each copy and each screen `ScreenReader` reads, and `AgentInput` sends through the pane and settles `PendingMessages` as messages arrive. Earlier history and the first window come with images left out, as `swarm-ref:offset:length` stand-ins `TranscriptImage` fetches when a row shows. A fetch reads the field around the bytes as well; when they're no longer an image's (the file was rewritten, as Claude does when it compacts), the reader reads its window again, so the references are fresh.
- **Agent commands.** The `swarm` command, which `Tmux/HostKit` installs on each host, appends a line to `~/.cache/swarm/commands` for what an agent asks of the app, such as `swarm open <path>`. Each host's `HostMonitor` follows that file over a live SSH stream, so a command lands at once, and `AppModel+AgentCommands` runs it. A command for another host (`swarm read studio/api`, `swarm list --all`, `swarm hosts`) is a `request` line with an id: `AgentRequest` checks every field, the device that claims it first (a `mkdir` on the asking host) runs `swarm` on the target host with each value quoted, and writes the reply to `~/.cache/swarm/replies/<id>`, where the command waits for it. Marks that sync between devices go through `StateLog` instead, read on each scan.
- **Host tools.** `swarm` and `swarm-push` are Swift in `host/SwarmTools` (a `SwarmHost` library and two executables, with `swift test`). `scripts/build.sh` builds them universal into `Resources/HostTools`, gzipped with their SHA-256, and `HostKit` uploads them over SFTP to a Mac whose copies differ, checking each runs first. Other hosts get `swarm-command.sh` and `swarm-push.pl`, which do the same.
- **Notifications.** `Alerts` shows the app's own notifications from each scan; `NotifySettings` decides, per device and per session, what's worth one. Pushes come from the hosts, not a server: `Push` registers the phone and `SessionStore` writes its token and settings to `~/.local/state/swarm/push/<token>` on each host, and `PushFocus` adds the session on screen, so the host skips pushes for it. Claude Code's hooks run `swarm-push` (`Tmux/HostKit`, installed by the app; `scripts/install-host.sh` adds the hooks), which applies the phone's settings and sends to Apple with the APNs key in `~/.config/swarm/apns`, or through the host its config names as `RELAY`.
- **Files.** `FilePanels` keeps each session's open folders and files. `FileInspector` shows them, and the panes load through `RemoteFiles` (SFTP for contents, `RemoteCommand`s for searches and lookups) and `GitStatus`.

## Rules

- **Every remote command is a `RemoteCommand` that declares its timeout and retry.** It carries its parser too, which runs off the main actor. `.idempotent` is only for reads; anything that types into a pane, writes a file or changes state is `.unsent`, so it never runs twice. Long-running output is a `RemoteStream`.
- **A slow command closes only its channel.** A connection is dropped only when the keepalive or a fresh check says it's gone, since every scan, terminal and file view on that host shares it.
- **Work out per change, not per body.** Grouping, unread, search text and sidebar rows are computed when their data changes and read by views, never recomputed in `body`.

- **Views never talk to SSH.** Stores are `@Observable @MainActor` classes owned by `AppModel`. Views read them and call methods. A view that needs a host goes through a store or a helper (`RemoteFiles`, `AgentInstalls`), never a raw command.
- **All tmux commands come from `TmuxCommand`.** They run on `tmuxWithTimeout`. Only plain resizes from the terminal, never `refresh-client`, never a server restart: tmux hosts every agent on the machine.
- **Shell values go through `shellQuoted`.** Every name, path and target, every time.
- **Agents are plugins.** Nothing outside `Agents/<Name>/` knows a particular agent: an agent's labels, formats and copy come through an `AgentPlugin` or `TranscriptSource` hook. Adding one is a folder and a line in `Agents.all`.
- **Platform files use `+iOS` and `+Mac`.** Keep `#if` small: a modifier or two, not a second view.
- **The Mac file panel stays out of the window toolbar.**
- **Design values live in `DesignSystem/`.** No magic numbers for spacing, no ad-hoc colors. Every navigation screen calls `.floatingChrome()`.
- **Light and dark.** `.appAppearance()` at the root of every scene. The terminal follows `Theme.terminalPalette`.
