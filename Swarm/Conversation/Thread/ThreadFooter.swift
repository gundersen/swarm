import SwiftUI

/// The end of the thread: messages waiting to go, the card the agent waits on, and the status
/// badge. Several views, not one, so each takes its own place and spacing in the thread's stack.
struct ThreadFooter: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation
    @State private var sendNow: PendingMessage?

    var body: some View {
        let state = ThreadList.state(of: conversation)
        ForEach(conversation.pending) { message in
            QueuedMessageRow(message: message, conversation: conversation,
                             working: state == .working, sendNow: $sendNow)
                .transition(.asymmetric(insertion: ConversationView.arrival, removal: .identity))
        }
        if let signIn = conversation.signIn {
            SignInCard(signIn: signIn,
                       enterCode: { code in Task { await conversation.enterCode(code) } },
                       run: { command in Task { try? await conversation.send(command) } },
                       openTerminal: { withAnimation(Motion.gentle) { model.chosenModes[conversation.session.id] = .terminal } })
                .transition(ConversationView.arrival)
        } else if let prompt = conversation.prompt {
            PromptCard(prompt: prompt, busy: conversation.isAnswering,
                       choose: { option in Task { await conversation.choose(option) } },
                       cancel: { Task { await conversation.press("Escape") } },
                       back: { Task { await conversation.press("Left") } },
                       answer: { option, text in Task { await conversation.answer(text, in: option) } })
                .transition(ConversationView.arrival)
        } else if let waiting = conversation.waiting {
            NoticeCard(notice: "Another conversation needs you. \(waiting)") {
                withAnimation(Motion.gentle) { model.chosenModes[conversation.session.id] = .terminal }
            }
            .transition(ConversationView.arrival)
        } else if let notice = conversation.notice {
            NoticeCard(notice: notice) {
                withAnimation(Motion.gentle) { model.chosenModes[conversation.session.id] = .terminal }
            }
            .transition(ConversationView.arrival)
        } else {
            WaitingSlot(conversation: conversation)
        }
        // The badge is always laid out, shown or not: coming and going, it moved the whole thread
        // a line, and faded out over the reply that took its place. It leaves at once for that
        // reason. While the agent works, the row of what it does now takes its place.
        let active = state == .working || state == .needsYou
        Group {
            if state == .working {
                NowRow(conversation: conversation)
                    .padding(.top, ChatStyle.space(Space.xs))
            } else {
                StatusBadge(state: .needsYou, running: active)
                    .opacity(active ? 1 : 0)
                    .animation(active ? Motion.quick : nil, value: active)
                    .padding(.top, ChatStyle.space(Space.xxs))
                    .accessibilityHidden(!active)
            }
        }
            .background {
                if conversation.pending.contains(where: \.queued) {
                    Button("Send Now") { Task { await conversation.sendQueuedNow() } }
                        .keyboardShortcut("s", modifiers: .command)
                        .opacity(0)
                        .accessibilityHidden(true)
                    Button("Send Now") { Task { await conversation.sendQueuedNow() } }
                        .keyboardShortcut(.return, modifiers: [.command, .shift])
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            }
            .id("status")
    }
}

/// The agent's screen when it waits for something the conversation can't show. A view of its
/// own, since it reads the session list: each scan then redraws this, not every message.
struct WaitingSlot: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation

    /// Whether the agent waits on something only its terminal shows, so its screen is shown here.
    static func shows(_ conversation: Conversation, in model: AppModel) -> Bool {
        model.session(id: conversation.session.id)?.state == .needsYou && !conversation.screenTail.isEmpty
    }

    var body: some View {
        if Self.shows(conversation, in: model) {
            WaitingCard(agent: conversation.agent.shortName, lines: conversation.screenTail) {
                withAnimation(Motion.gentle) { model.chosenModes[conversation.session.id] = .terminal }
            }
            .transition(Motion.appear)
        }
    }
}
