import SwiftUI
import PhotosUI

/// The reply card: a growing text field over a row of controls.
/// Its model owns the draft so typing re-renders only this view, not the conversation.
struct Composer: View {
    @State private var model: ComposerModel
    @State private var photos: [PhotosPickerItem] = []
    @State private var showsImagePicker = false
    @State private var showsCamera = false
    @State private var showsExpandedEditor = false
    @AppStorage(DefaultsKey.checkPersonalData) private var checksPersonalData = true
    @AppStorage(DefaultsKey.sendWithReturn) private var sendWithReturn = false

    /// One row (attach, text, mic, send) for the strip between a half-folded Duo's crease and the keyboard.
    @Environment(\.composerSingleRow) private var compact

    private let control = ChatStyle.control

    /// The model comes from the conversation view, which also takes images dropped anywhere on it.
    init(model: ComposerModel) {
        _model = State(initialValue: model)
    }

    private var conversation: Conversation { model.conversation }

    /// The glass is the card's background, not a container: content inside glass is drawn vibrant,
    /// which washed typed text out on the Mac in light mode.
    var body: some View {
        let worthExpanding = ComposerDraft.worthExpanding(model.draft)
        VStack(alignment: .leading, spacing: Space.xs) {
            if let sendError = model.sendError {
                Text(sendError)
                    .font(ChatStyle.font(.footnote))
                    .foregroundStyle(Theme.attention)
                    .padding(.horizontal, Space.sm)
                    .padding(.top, Space.xs)
                    .transition(.opacity)
            }
            if !model.commands.matches.isEmpty {
                SlashCommandList(picker: model.commands) { cmd in
                    Haptics.selection()
                    model.complete(cmd)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            if !model.attachments.isEmpty {
                attachmentStrip
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            if compact {
                HStack(alignment: .bottom, spacing: Space.s) {
                    attachButton
                    field
                        .padding(.vertical, Space.s)
                        .frame(minHeight: control)
                    trailingControls
                }
            } else {
                field
                    .padding(.horizontal, Space.sm)
                    .padding(.top, Space.sm)
                    .padding(.bottom, Space.xs)
                HStack(spacing: Space.s) {
                    attachButton
                    Spacer(minLength: 0)
                    trailingControls
                }
                .frame(height: control)
            }
        }
        .padding(Space.s)
        .overlay(alignment: .topTrailing) {
            if worthExpanding {
                ComposerExpandButton {
                    Haptics.tap()
                    showsExpandedEditor = true
                }
            }
        }
        .animation(Motion.quick, value: worthExpanding)
        .animation(Motion.quick, value: model.personalData.found?.redactedText)
        .task(id: checksPersonalData ? model.draft : "") {
            await model.personalData.follow(model.draft, enabled: checksPersonalData)
        }
        .animation(Motion.quick, value: model.commands.matches)
        .onChange(of: conversation.slashCommands) { model.matchCommands() }
        .onAppear {
            model.restoreDraft()
            #if DEBUG
            debugDraft()
            #endif
        }
        .onChange(of: model.draft.hasPrefix("/")) { _, typing in
            if typing { conversation.refreshCommands() }
        }
        .onChange(of: conversation.replyWith?.id) { _, _ in
            guard let material = conversation.replyWith else { return }
            conversation.replyWith = nil
            model.take(material)
        }
        .onChange(of: model.draft, initial: true) { model.draftChanged() }
        // Saved once typing pauses, not on every key; at once when the field empties or goes.
        .task(id: model.draft) {
            if !model.draft.isEmpty {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
            }
            model.saveDraft()
        }
        .onDisappear { model.saveDraft() }
        .onChange(of: conversation.suggestion, initial: true) { model.suggestionChanged() }
        .onChange(of: conversation.working) { model.workingChanged() }
        .onChange(of: conversation.prompt) { model.promptChanged() }
        .background {
            Color.clear
                .glassEffect(.regular.interactive(), in: .rounded(ChatStyle.cardRadius))
        }
        .sheet(isPresented: $showsExpandedEditor) {
            ExpandedEditor(draft: $model.draft, placeholder: model.replyPrompt, canSend: model.canSend,
                           onPasteImage: { model.add($0) },
                           onSend: { send(); showsExpandedEditor = false },
                           attach: {
                               attachMenu { Label("Attach Image", systemImage: model.attachments.uploading ? "ellipsis" : "plus") }
                           },
                           attachments: { if !model.attachments.isEmpty { attachmentStrip } })
                .modifier(pickers(active: true))
                .leadingSheet()
        }
        .modifier(pickers(active: !showsExpandedEditor))
        .animation(Motion.quick, value: model.showsStop)
        .animation(Motion.quick, value: model.sendError)
        .animation(Motion.quick, value: model.attachments.items)
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            Task { for item in items { model.attach(await ComposerAttachments.image(from: item)) } }
        }
    }

    // MARK: - Parts

    /// Return makes a new line, or sends one of the agent's commands; the button or Command-Return sends.
    private var field: some View {
        #if os(macOS)
        ComposerTextView(text: $model.draft, focused: $model.focused, placeholder: model.placeholder,
                         font: .systemFont(ofSize: ChatStyle.draftSize),
                         onPasteImage: { image in model.add(image) },
                         onImageDrop: { model.receiveImages($0) },
                         onSubmit: { if model.canSend { send() } },
                         suggestion: model.suggestion,
                         completion: model.commands.highlighted.map { "/\($0.name) " },
                         onListKey: { model.commandKey($0, send: send) },
                         returnSends: model.returnSends,
                         sendWithReturn: sendWithReturn,
                         autoFocus: true,
                         marks: checksPersonalData ? model.personalData.marks(in: model.draft) : [],
                         markColor: model.personalData.markColor)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        #else
        ComposerTextView(text: $model.draft, focused: $model.focused, placeholder: model.placeholder,
                         font: .systemFont(ofSize: ChatStyle.draftSize),
                         onPasteImage: { image in model.add(image) },
                         onSubmit: { if model.canSend { send() } },
                         suggestion: model.suggestion,
                         completion: model.commands.highlighted.map { "/\($0.name) " },
                         onListKey: { model.commandKey($0, send: send) },
                         returnSends: model.returnSends,
                         sendWithReturn: sendWithReturn,
                         marks: checksPersonalData ? model.personalData.marks(in: model.draft) : [],
                         markColor: model.personalData.markColor)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        #endif
    }

    /// Personal data found, the microphone, then Send or Stop.
    @ViewBuilder private var trailingControls: some View {
        if checksPersonalData, let shown = model.personalData.shown(for: model.draft) {
            PersonalDataButton(found: shown.found, redacted: shown.redacted, size: control, nudge: model.nudge) {
                withAnimation(Motion.quick) { model.togglePersonalData() }
            }
        }
        DictationButton(text: $model.draft, voice: model.voice, size: control)
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .background(Theme.fill, in: Circle())
        if model.showsStop {
            ComposerStopButton(stop: model.interrupt)
        } else {
            ComposerSendButton(canSend: model.canSend, send: send)
        }
    }

    private var attachButton: some View {
        attachMenu {
            ComposerCircle {
                if model.attachments.uploading || model.receivingImages > 0 {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "plus").font(ChatStyle.font(19, weight: .regular))
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func attachMenu(@ViewBuilder label: @escaping () -> some View) -> some View {
        AttachMenu(uploading: model.attachments.uploading, showsImagePicker: $showsImagePicker, showsCamera: $showsCamera,
                   beforePicking: dismissKeyboard, label: label)
    }

    private var attachmentStrip: some View {
        AttachmentStrip(attachments: model.attachments) { item in
            #if os(iOS)
            model.markUp(item.image, replacing: item.id)
            #endif
        }
    }

    private func pickers(active: Bool) -> ComposerPickers {
        ComposerPickers(active: active, showsImagePicker: $showsImagePicker, showsCamera: $showsCamera, photos: $photos,
                        pickedFiles: { urls in for url in urls { model.attach(ComposerAttachments.image(at: url)) } },
                        tookPhoto: { photo in
                            model.add(photo)
                            model.focused = !showsExpandedEditor
                        })
    }

    private func send() { model.send(checking: checksPersonalData) }

    /// Dismisses the keyboard before a picker opens, since it covers the picker's Add button.
    private func dismissKeyboard() {
        model.focused = false
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }

    #if DEBUG
    /// SWARM_DRAFT: types a draft and focuses the field, or opens it in the expanded editor.
    private func debugDraft() {
        guard var text = DebugFlag.draft.value else { return }
        let expand = text.hasPrefix("expand:")
        if expand { text.removeFirst("expand:".count) }
        model.draft = text.replacingOccurrences(of: "\\n", with: "\n")
        Task {
            try? await Task.sleep(for: .seconds(1))
            if expand { showsExpandedEditor = true; return }
            model.focused = true
            guard DebugFlag.hideKeyboard.isSet else { return }
            try? await Task.sleep(for: .seconds(3))
            model.focused = false
        }
    }
    #endif
}

extension EnvironmentValues {
    /// Lays the composer out as one row, for a tight strip.
    @Entry var composerSingleRow = false
}
