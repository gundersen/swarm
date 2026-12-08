import SwiftUI

/// A file or folder that didn't load: the error, and Try Again when possible, which opens a new
/// connection to the host's files first, in case the old one stopped answering.
struct LoadFailedState: View {
    let name: String
    let host: Host
    let symbol: String
    let error: String
    /// "open", or "render" for a model made on the host.
    var verb = "open"
    var retry: (() async -> Void)?

    init(name: String, host: Host, symbol: String, error: String, verb: String = "open", retry: (() async -> Void)? = nil) {
        self.name = name
        self.host = host
        self.symbol = symbol
        self.error = error
        self.verb = verb
        self.retry = retry
    }

    var body: some View {
        EmptyState("Can't \(verb) \(name)", symbol: symbol, message: error) {
            if let retry {
                EmptyStateSecondaryButton(title: "Try Again", symbol: "arrow.clockwise") {
                    Task {
                        await RemoteFiles.reconnect(host)
                        await retry()
                    }
                }
            }
        }
    }
}
