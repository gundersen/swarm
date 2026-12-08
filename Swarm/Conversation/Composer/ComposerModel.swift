import SwiftUI

/// The composer's draft and what it does with it: slash commands, Claude's suggestion,
/// attachments, the personal-data check, saving the draft and sending.
/// One per composer, so typing redraws only the composer, not the conversation.
@MainActor
@Observable
final class ComposerModel {
    let conversation: Conversation
    var draft = ""
    var focused = false
    /// The focus asked for is only a convenience, made when the session opened: it gives way to a
    /// field that already has the keyboard. A request you make, such as Quote in Reply, does not.
    var focusYields = false
    /// Kept per session in `ComposerAttachmentStore`, so they outlast this model when you switch sessions.
    let attachments: ComposerAttachments
    let personalData = PersonalDataChecker()
    let voice = VoiceInput()
    var sendError: String?
    var receivingImages = 0
    private(set) var hapticTrigger = 0
    /// Bumped when a send is held back for what the check found.
    private(set) var nudge = 0
    /// The slash commands that match what's typed, found once per change of the draft or the
    /// commands: the body read them five times a keystroke.
    private(set) var commands = SlashCommandPicker()
    /// The last suggestion, until you type, send or the agent starts.
    private var heldSuggestion: String?
    /// Set once the saved draft is read back, so the empty field before that doesn't erase it.
    private var draftRestored = false

    init(conversation: Conversation) {
        self.conversation = conversation
        attachments = ComposerAttachmentStore.shared.attachments(for: conversation.session.id)
    }

    /// Where the draft is kept per session, across switching and relaunching.
    private var draftKey: String { DefaultsKey.draft(sessionID: conversation.session.id) }
    private var sentKey: String { DefaultsKey.sentDraft(sessionID: conversation.session.id) }
    var isEmpty: Bool { ComposerDraft.isBlank(draft) }
    /// Claude Code's suggested next message, while nothing is typed.
    var suggestion: String? { isEmpty && attachments.uploadedPaths.isEmpty ? offered : nil }
    /// The suggestion on Claude Code's screen, or the last one until you type, send or the agent
    /// starts: Claude Code takes it off its screen, and it went from here as you tapped in.
    private var offered: String? { conversation.suggestion ?? heldSuggestion }
    var placeholder: String { voice.status ?? offered ?? replyPrompt }
    /// With a question open that takes its own answer, what's sent here answers it.
    var replyPrompt: String {
        conversation.prompt?.options.contains(where: \.isFreeText) == true
            ? "Answer \(conversation.agent.shortName) in your own words"
            : "Reply to \(conversation.agent.shortName)"
    }
    var canSend: Bool {
        receivingImages == 0 && !attachments.uploading && (!isEmpty || !attachments.uploadedPaths.isEmpty || suggestion != nil)
    }
    var showsStop: Bool { isEmpty && attachments.isEmpty && conversation.working }

    // MARK: - Draft

    func draftChanged() {
        if !draft.isEmpty { heldSuggestion = nil }
        matchCommands()
    }

    func suggestionChanged() {
        if let new = conversation.suggestion { heldSuggestion = new }
    }

    func workingChanged() {
        if conversation.working { heldSuggestion = nil }
    }

    func restoreDraft() {
        if draft.isEmpty, let saved = UserDefaults.standard.string(forKey: draftKey) {
            if ComposerDraft.isStale(saved, sent: UserDefaults.standard.string(forKey: sentKey)) {
                UserDefaults.standard.removeObject(forKey: draftKey)
            } else {
                draft = saved
            }
        }
        draftRestored = true
    }

    func saveDraft() {
        guard draftRestored else { return }
        if draft.isEmpty { UserDefaults.standard.removeObject(forKey: draftKey) }
        else { UserDefaults.standard.set(draft, forKey: draftKey) }
    }

    /// A quote or an image someone chose to reply with, from a message's menu.
    func take(_ material: ReplyMaterial) {
        switch material.kind {
        case .quote(let text):
            draft = ComposerDraft.quoting(text, into: draft)
            focusYields = false
            focused = true
        case .image(let data, let ext, let marksUp):
            let image = PastedImage(data: data, ext: ext, preview: PlatformImage(data: data))
            #if os(iOS)
            if marksUp {
                markUp(image)
                return
            }
            #endif
            add(image)
        }
    }

    func togglePersonalData() {
        if let toggled = personalData.toggle(draft) { draft = toggled }
    }

    // MARK: - Slash commands

    func matchCommands() {
        commands.update(SlashCommand.matches(draft, in: conversation.slashCommands))
    }

    func complete(_ command: SlashCommand) {
        draft = "/\(command.name) "
        focusYields = false
        focused = true
    }

    /// The draft is one of the agent's commands, so Return sends it.
    var returnSends: Bool { ComposerDraft.returnSends(draft, commands: conversation.slashCommands.map(\.name)) }

    /// The arrow keys move through the commands, wrapping at the ends. Return sends a command
    /// typed in full, or completes the highlighted one for the next Return to send.
    func commandKey(_ key: ComposerListKey, send: () -> Void) -> Bool {
        if key == .pick, returnSends {
            if canSend { send() }
            return true
        }
        guard !commands.matches.isEmpty else { return false }
        if key == .pick {
            if let command = commands.highlighted { complete(command) }
        } else {
            commands.move(key)
        }
        return true
    }

    // MARK: - Attachments

    /// Shows the image at once and uploads it in the background.
    /// With `replacing`, it takes that attachment's place (the same image, marked up).
    func add(_ image: PastedImage, replacing old: ComposerAttachments.Item.ID? = nil) {
        let item = attachments.insert(image, replacing: old)
        sendError = nil
        Task {
            if await !attachments.upload(item, to: conversation.host) { sendError = "Couldn't upload the image." }
        }
    }

    /// A picked image file or photo into the attachments, or a word that it couldn't be read.
    func attach(_ image: PastedImage?) {
        guard let image else {
            sendError = "Couldn't read that image."
            return
        }
        add(image)
        focusYields = false
        focused = true
    }

    #if os(iOS)
    /// Opens the image in Markup, and attaches the marked-up copy in place of `old`, or as a new one.
    func markUp(_ image: PastedImage, replacing old: ComposerAttachments.Item.ID? = nil) {
        focused = false
        ImageMarkup.edit(image) { [weak self] in self?.add($0, replacing: old) }
    }
    #endif

    // MARK: - Sending

    func interrupt() {
        hapticTrigger += 1
        Task { await conversation.interrupt() }
    }

    /// Clears the field at once and sends behind it; the message shows in the conversation
    /// while it goes. A failed send puts the text and images back.
    /// With `checking`, checks the draft once more before it goes, unless it was just checked:
    /// a card number, account or ID not yet replaced holds the send back once, and sending again
    /// sends it as written. Names and other yellow finds don't hold it.
    func send(checking: Bool) {
        guard canSend else { return }
        voice.discard()
        guard !checking || personalData.cleared(draft) else {
            Task {
                switch await personalData.check(draft, current: { [weak self] in self?.draft ?? "" }) {
                case .send: sendNow()
                case .hold: nudge += 1
                case nil: break
                }
            }
            return
        }
        sendNow()
    }

    private func sendNow() {
        guard canSend else { return }
        let typed = isEmpty && attachments.uploadedPaths.isEmpty ? (suggestion ?? draft) : draft
        let sent = attachments.takeUploaded()
        let text = ComposerDraft.message(typed, paths: sent.compactMap(\.path))
        hapticTrigger += 1
        heldSuggestion = nil
        personalData.reset()
        draft = ""
        // Written to disk now: a relaunch right after sending brought the sent text back.
        UserDefaults.standard.removeObject(forKey: draftKey)
        UserDefaults.standard.set(typed, forKey: sentKey)
        UserDefaults.standard.synchronize()
        sendError = nil
        Task {
            do {
                try await conversation.send(text)
            } catch {
                draft = ComposerDraft.restoring(typed, into: draft)
                attachments.putBack(sent)
                sendError = "Couldn't send. Your message is back in the field."
            }
        }
    }
}
