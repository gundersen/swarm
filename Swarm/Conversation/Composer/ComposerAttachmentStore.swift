import Foundation

/// Each session's pending attachments, kept above the conversation view. Switching sessions
/// makes a new conversation view and composer, so images pasted or dropped there and not yet
/// sent were lost when the attachments lived in the composer. The draft text is kept per
/// session in `UserDefaults`; images are kept here, in memory only.
///
/// Sending takes the uploaded images out (`ComposerAttachments.takeUploaded`), and
/// `AppModel.discardState` drops a session's entry when the session ends or a new one takes its name.
@MainActor
final class ComposerAttachmentStore {
    static let shared = ComposerAttachmentStore()

    private var bySession: [String: ComposerAttachments] = [:]

    /// The session's attachments, the same object each time until `discard`.
    func attachments(for sessionID: String) -> ComposerAttachments {
        if let kept = bySession[sessionID] { return kept }
        let made = ComposerAttachments()
        bySession[sessionID] = made
        return made
    }

    /// Lets go of a session's attachments, sent or not.
    func discard(_ sessionID: String) {
        bySession[sessionID] = nil
    }

    /// Sessions with an entry, for checks.
    var sessionIDs: Set<String> { Set(bySession.keys) }
}
