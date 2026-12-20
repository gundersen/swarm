import os

/// The app's log categories, under its own subsystem, for Console.
extension Logger {
    static let scan = Logger(subsystem: AppConfig.appID, category: "scan")
    static let ssh = Logger(subsystem: AppConfig.appID, category: "ssh")
    static let screen = Logger(subsystem: AppConfig.appID, category: "screen")
    static let live = Logger(subsystem: AppConfig.appID, category: "live")
    static let push = Logger(subsystem: AppConfig.appID, category: "push")
    /// What makes a conversation read again from the start, or its view draw anew.
    static let conversation = Logger(subsystem: AppConfig.appID, category: "conversation")
    /// Files opened in a session's panel from a link or `swarm open`.
    static let files = Logger(subsystem: AppConfig.appID, category: "files")
    /// Sessions dragged onto panes and groups.
    static let drag = Logger(subsystem: AppConfig.appID, category: "drag")
}
