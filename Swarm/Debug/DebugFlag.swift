import Foundation

#if DEBUG
/// Debug-only launch environment switches for tests, screenshots and reproducing problems.
enum DebugFlag: String, CaseIterable {
    case open = "SWARM_OPEN"
    case openFile = "SWARM_OPEN_FILE"
    case noRestore = "SWARM_NO_RESTORE"
    case newSession = "SWARM_NEW_SESSION"
    case screen = "SWARM_SCREEN"
    case screenPanel = "SWARM_SCREEN_PANEL"
    case files = "SWARM_FILES"
    case filesClose = "SWARM_FILES_CLOSE"
    case notice = "SWARM_NOTICE"
    case switchTo = "SWARM_SWITCH"
    case switchFile = "SWARM_SWITCH_FILE"
    case forceConversation = "SWARM_FORCE_CONVERSATION"
    case hideKeyboard = "SWARM_HIDE_KEYBOARD"
    /// Opens the conversation's mode, model and effort sheet.
    case agentSheet = "SWARM_AGENT_SHEET"
    /// Opens Settings, on the page named (general, notifications, hosts, devices, terminal) if given.
    case settings = "SWARM_SETTINGS"
    /// Plays out sending this message in the demo conversation, as a live session would.
    case demoSend = "SWARM_DEMO_SEND"
    /// With demo send: queues this message while the reply's step runs.
    case demoQueue = "SWARM_DEMO_QUEUE"
    /// With demo: messages arrive in the open session after a few seconds, none of them sent from here.
    case demoArrive = "SWARM_DEMO_ARRIVE"
    /// Opens the open session's info sheet.
    case sessionInfo = "SWARM_SESSION_INFO"
    case sidebarHidden = "SWARM_SIDEBAR_HIDDEN"
    case listOpen = "SWARM_LIST_OPEN"
    case toggleSidebar = "SWARM_TOGGLE_SIDEBAR"
    case listScroll = "SWARM_LIST_SCROLL"
    case scrollTop = "SWARM_SCROLL_TOP"
    /// Pulls in earlier messages once the conversation loads, as pull to refresh does.
    case loadEarlier = "SWARM_LOAD_EARLIER"
    /// Opens text files scrolled to the middle, to see what sits under a pane's bar.
    case fileMiddle = "SWARM_FILE_MIDDLE"
    /// "text": types it into the composer and focuses it; "expand:text" opens the expanded editor. With hide keyboard, unfocuses it after.
    case draft = "SWARM_DRAFT"
    /// "text": opens the files panel's search with it.
    case fileSearch = "SWARM_FILE_SEARCH"
    /// "a.md,b.png": on iOS, picks those files in the files panel, as Select in a row's menu does.
    case fileSelect = "SWARM_FILE_SELECT"
    /// Opens text files in the editor.
    case fileEdit = "SWARM_FILE_EDIT"
    /// Made-up sessions and a conversation for screenshots, with no SSH (see DemoMode).
    case demo = "SWARM_DEMO"
    /// With demo: a local video file that the demo's walkthrough.mp4 plays.
    case demoVideo = "SWARM_DEMO_VIDEO"
    /// With demo: Claude's suggested next message, shown in the empty composer.
    case demoSuggestion = "SWARM_DEMO_SUGGESTION"
    /// With demo: the chat ends with answered questions and a question card open.
    case demoQuestions = "SWARM_DEMO_QUESTIONS"
    /// With demo: a report from another session, read from this file, ends the chat, to see how it renders.
    case demoReply = "SWARM_DEMO_REPLY"
    /// The demo's main session opens with the unread line halfway down.
    case demoUnread = "SWARM_DEMO_UNREAD"
    /// Turns an iPad to landscape at launch, for screenshots.
    case landscape = "SWARM_LANDSCAPE"
    case showLoader = "SWARM_SHOW_LOADER"
    case allUnread = "SWARM_ALL_UNREAD"
    case screenPort = "SWARM_SCREEN_PORT"
    case screenInput = "SWARM_SCREEN_INPUT"
    case printScan = "SWARM_PRINT_SCAN"
    case offscreen = "SWARM_OFFSCREEN"
    case width = "SWARM_W"
    case height = "SWARM_H"
    /// With SWARM_OFFSCREEN, the window's left edge; on screen for a screenshot of the app in focus.
    case x = "SWARM_X"
    case activate = "SWARM_ACTIVATE"
    /// Logs each change of the key window's first responder for two minutes.
    case traceFocus = "SWARM_TRACE_FOCUS"
    /// "x,y[,delay]": clicks that window point (from the top left) after the delay, 12s by default.
    case click = "SWARM_CLICK"
    /// "text": clicks the first link whose accessibility label contains the text.
    case clickLink = "SWARM_CLICK_LINK"
    case clickDelay = "SWARM_CLICK_DELAY"

    var value: String? { ProcessInfo.processInfo.environment[rawValue] }
    var isSet: Bool { value != nil }

    /// Any SWARM_ variable is set, so a test or script launched the app.
    static var anySet: Bool {
        ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("SWARM_") }
    }
}
#endif
