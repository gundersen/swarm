import Foundation

/// Every UserDefaults key the app uses. Changing a string loses what was saved under it.
enum DefaultsKey {
    static let lastSession = "session.last"
    static let textZoom = "text.zoom"
    static let codeEditor = "mac.codeEditor"
    static let deviceKeyCreated = "deviceKey.created"
    static let gitSplit = "git.split"
    static let gitWrap = "git.wrap"
    static let filePanels = "files.panels"
    static func draft(sessionID: String) -> String { "draft.\(sessionID)" }
    /// The last message sent from the composer, so a stale copy of its draft isn't restored.
    static func sentDraft(sessionID: String) -> String { "draft.sent.\(sessionID)" }
    /// Every session's marks, the list order and the session opened last, as one `SavedMarks`.
    static let sessionsMarks = "sessions.marks"
    // The marks before they were one value, read once by `SavedMarks.legacy`. Kept one release
    // so a downgrade still finds them; remove these with that reader.
    static let sessionsOrder = "sessions.order"
    static let sessionsPlaced = "sessions.placed"
    static let sessionsOrderAt = "sessions.orderAt"
    static let sessionsSeen = "sessions.seen"
    static let sessionsSeenScreen = "sessions.seenScreen"
    static let sessionsScreenMarks = "sessions.screenMarks"
    static let sessionsHidden = "sessions.hidden"
    static let sessionsHiddenAt = "sessions.hiddenAt"
    static let sessionsTags = "sessions.tags"
    static let sessionsTagsAt = "sessions.tagsAt"
    static let sessionsIcons = "sessions.icons"
    static let sessionsIconsAt = "sessions.iconsAt"
    static let sessionsGroups = "sessions.groups"
    static let sessionsGroupsAt = "sessions.groupsAt"
    static let sessionsBorn = "sessions.born"
    static let sessionsOpen = "sessions.open"
    static let sessionsOpenAt = "sessions.openAt"
    static let sessionsOpenHere = "sessions.openHere"
    static let sessionsCollapsedGroups = "sessions.collapsedGroups"
    /// Whether this device follows the session opened on another.
    static let followOpenSession = "pref.followOpenSession"
    /// Whether sideways swiping navigates between sessions on iPhone and iPad (off by default).
    static let swipeBetweenSessions = "pref.swipeBetweenSessions"

    static let newSessionAgent = "newSession.agent"
    static func newSessionRecentFolders(host: String) -> String { "newSession.recentFolders.\(host)" }
    static let newSessionInstalledAgents = "newSession.installedAgents"
    static func newSessionModel(host: String, agent: String) -> String { "newSession.model.\(agent).\(host)" }

    static let hosts = "hosts"
    static let defaultHost = "hosts.default"
    /// Default hosts already seen, so a new default joins once and a removed one stays removed.
    static let seenDefaultHosts = "hosts.seenDefaults"
    static let hostMachines = "hosts.machines"
    static func hostKey(host: String) -> String { "hostkey." + host }

    static let appearance = "appearance"
    static let terminalAppearance = "appearance.terminal"
    static let terminalSessionAppearances = "appearance.terminal.sessions"
    static let refreshInterval = "pref.refresh"
    static let showKeyBar = "pref.keyBar"
    /// Unused; removed on launch.
    static let legacyFontSize = "pref.fontSize"

    /// Return sends in the composer (Shift-Return inserts a new line); off keeps Command-Return to send.
    static let sendWithReturn = "conversation.sendWithReturn"
    /// Scroll to the bottom when a new message arrives, even when scrolled up.
    static let scrollToLatest = "conversation.scrollToLatest"

    /// Scan drafts for personal data before they go to an agent.
    static let checkPersonalData = "privacy.checkPersonalData"

    static let filesShowHidden = "files.showHidden"
    static func fileWrap(ext: String) -> String { "files.wrap." + ext }
    static let panelWidths = "panel.widths"
    static let panelWidth = "panel.width"
    /// The sessions sidebar's width on iPhone and iPad, as last dragged.
    static let sidebarWidth = "sidebar.width"

    static let screenCursorMode = "screen.cursorMode"
    static let screenSecureKeys = "screen.secureKeys"
    static func screenUser(host: String) -> String { "screen.user.\(host)" }

    static let liveActivity = "live.activity"

    static let notifyEnabled = "notify.enabled"
    static let notifyNeedsYou = "notify.needsYou"
    static let notifyFinished = "notify.finished"
    static let notifySound = "notify.sound"
    static let notifyQuietWhileTyping = "notify.quietWhileTyping"
    static let notifyLive = "notify.live"
    static let notifyPlanUsage = "notify.planUsage"
    static let notifySessions = "notify.sessions"
    /// This phone's push token, and the ones it had before, to take off the hosts.
    static let pushToken = "push.token"
    static let pushOldTokens = "push.oldTokens"
}
