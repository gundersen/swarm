import SwiftUI

/// Every keyboard shortcut in one sheet, grouped.
struct ShortcutsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DefaultsKey.sendWithReturn) private var sendWithReturn = false

    private struct Item: Identifiable {
        let keys: String
        let what: String
        var id: String { keys + what }
    }

    private var groups: [(String, [Item])] {
        var writing = [
            Item(keys: sendWithReturn ? "↩" : "⌘↩", what: "Send"),
        ]
        if sendWithReturn {
            writing.append(Item(keys: "⇧↩", what: "New line"))
        }
        writing += [
            Item(keys: "⌘S", what: "Send the oldest queued message now"),
            Item(keys: "⇥", what: "Use the agent's suggested reply"),
            Item(keys: "esc", what: "Stop the agent"),
        ]
        return [
            ("Sessions", [
                Item(keys: "⌘1 – ⌘9", what: "Open a session (hold ⌘ to see which)"),
                Item(keys: "⌥⌘↓", what: "Next session"),
                Item(keys: "⌥⌘↑", what: "Previous session"),
                Item(keys: "⌘N", what: "New session"),
                Item(keys: "⇧⌘L", what: "Show or hide the session list"),
            ]),
            ("In a session", [
                Item(keys: "⌘K", what: "Command panel: every action and session"),
                Item(keys: "⌘T", what: "Switch between chat and terminal"),
                Item(keys: "⌘W", what: "End the session, or close the pane when split"),
                Item(keys: "⇧⌘T", what: "Reopen the session ended last"),
                Item(keys: "⌘O", what: "Files"),
                Item(keys: "⇧⌘S", what: "The host's screen"),
            ]),
            ("Panes", [
                Item(keys: "⌘D", what: "Split right"),
                Item(keys: "⇧⌘D", what: "Split down"),
                Item(keys: "⌥⌘→", what: "Next pane"),
                Item(keys: "⌥⌘←", what: "Previous pane"),
            ]),
            ("Writing to the agent", writing),
            ("Files", [
                Item(keys: "⌘E", what: "Edit"),
                Item(keys: "⌘S", what: "Save"),
                Item(keys: "⌘R", what: "Reload"),
                Item(keys: "⌘↑", what: "Up a folder"),
            ]),
            ("Swarm", [
                Item(keys: "⌘,", what: "Settings"),
                Item(keys: "⌘/", what: "Keyboard shortcuts"),
            ]),
        ]
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(groups, id: \.0) { title, items in
                    Section(title) {
                        ForEach(items) { item in
                            HStack {
                                Text(item.what)
                                Spacer(minLength: Space.l)
                                KeyHint(text: item.keys)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Keyboard Shortcuts")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    ConfirmButton("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 520)
        #endif
    }
}
