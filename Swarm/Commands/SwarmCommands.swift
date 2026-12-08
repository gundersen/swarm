import SwiftUI

/// Keyboard navigation in the menu bar on Mac and iPad: next and previous session, and Command-1 to 9 for the first nine.
struct SwarmCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("Find in Conversation…") { model.findInConversation += 1 }
                .keyboardShortcut("f", modifiers: .command)
        }
        CommandMenu("Session") {
            Button("Command Panel…") { model.showCommands.toggle() }
                .keyboardShortcut("k", modifiers: .command)
            Button("Switch Terminal and Chat") {
                if let id = model.selectedID { model.toggleMode(for: id) }
            }
            .keyboardShortcut("t", modifiers: .command)
            .disabled(model.selectedID.flatMap(model.session(id:))?.hasConversation != true)
            Button("End Session…") { closeCommand() }
                .keyboardShortcut(severalWindows ? nil : KeyboardShortcut("w", modifiers: .command))
            Button("Reopen Closed Session") { model.reopenClosedSession() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(model.closedSessions.items.isEmpty)
            Button("Move to New Window") { if let id = model.selectedID { model.openInNewWindow(id) } }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(model.selectedID == nil || model.openWindowAction == nil)
            Divider()
            Button("Next Session") { model.selectSession(offset: 1) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Button("Previous Session") { model.selectSession(offset: -1) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Divider()
            let list = Array(model.visibleSessions.prefix(9))
            ForEach(Array(list.enumerated()), id: \.element.id) { n, s in
                Button(s.name) { model.selectSession(at: n) }
                    .keyboardShortcut(KeyEquivalent(Character("\(n + 1)")), modifiers: .command)
            }
        }
        #if os(macOS)
        // ⌘W ends the session in the last session window, and closes the window when there are more.
        CommandGroup(replacing: .saveItem) {
            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut(severalWindows ? KeyboardShortcut("w", modifiers: .command) : nil)
        }
        #endif
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { model.showShortcuts = true }
                .keyboardShortcut("/", modifiers: .command)
        }
    }

    /// More than one window shows sessions, so ⌘W closes the one in front instead of ending its session.
    private var severalWindows: Bool { model.windows.count > 1 }

    /// Ends the selected session, after asking, in the last session window; closes any other window.
    /// A shell outside tmux closes at once, like a Terminal tab.
    private func closeCommand() {
        if closedOtherWindow() { return }
        guard let id = model.selectedID else { return }
        if model.shell(id: id) != nil { model.closeShell(id); return }
        guard let s = model.session(id: id) else { return }
        model.confirmEnd = s
    }

    /// ⌘W in a window that isn't a session window, such as a file's, closes that window.
    private func closedOtherWindow() -> Bool {
        #if os(macOS)
        if let window = NSApp.keyWindow, !model.windows.contains(where: { $0.nsWindow === window }) {
            window.performClose(nil)
            return true
        }
        #endif
        return false
    }
}
