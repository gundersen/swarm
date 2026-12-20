import Foundation

/// Formats a single-line summary of background tasks and footer text.
enum BackgroundTasksButton {
    /// "2 in background · Run unit tests": the count, then the first running task's title or
    /// cleaned footer line without terminal bullets, clock prefixes or trailing "running".
    nonisolated static func summary(count: Int, footer: [String], runningTitles: [String] = []) -> String {
        let detail = ActivityStrip.detailText(footer: footer, runningTitles: runningTitles)
        let lead = count > 0 ? "\(count) in background" : nil
        return [lead, detail].compactMap { $0 }.joined(separator: " · ")
    }
}
