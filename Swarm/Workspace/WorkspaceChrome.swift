import SwiftUI
import PhotosUI

/// What a session's toolbar keeps between its buttons and the session: the photos it's attaching,
/// a new terminal being named, and whether the keyboard is up. Held by the model, since on the Duo
/// the buttons move to the side panel's bar while a panel is open, and both places share it.
@MainActor
@Observable
final class WorkspaceChrome {
    var photos: [PhotosPickerItem] = []
    var uploading = false
    var newTerminalName: String?
    var keyboardUp = false
}

extension EnvironmentValues {
    /// The session whose buttons the side panel's bar carries: on the Duo, the panel's bar is the rail.
    @Entry var railSession: String? = nil
}

extension AppModel {
    /// Whether the session's side panel, open at the window's trailing edge on the Duo, takes its
    /// buttons onto the rail. Files and pins only: the screen has a bar of its own.
    func panelHasRail(_ id: String, in window: WindowState, regular: Bool) -> Bool {
        #if os(iOS)
        regular && window.onRail && (files.isOpen(id) || pinsInPanel.contains(id)) && screenInPanel[id] == nil
        #else
        false
        #endif
    }
}

/// The session's buttons on a side panel's bar, when the panel is on the Duo's rail.
struct RailSessionToolbar: ToolbarContent {
    let id: String
    /// False when the side panel already provides the rail's single `•••` menu.
    var includeMenu = true
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        // With the keyboard up the rail has room for the panel's own buttons only: the session's
        // ••• beside the panel's made two.
        if let terminal = model.terminals.existing(id), !model.chrome(id).keyboardUp {
            let chrome = model.chrome(id)
            WorkspaceToolbar(id: id, terminal: terminal, isToolbarCrowded: chrome.keyboardUp, isMinimal: chrome.keyboardUp,
                             includeMenu: includeMenu,
                             transcriptBlocked: model.existingConversation(id: id, identity: model.sessions.identity(of: id))?.blocked == true,
                             photos: Bindable(chrome).photos, uploading: Bindable(chrome).uploading,
                             newTerminalName: Bindable(chrome).newTerminalName)
        }
    }
}

#if os(iOS)
/// Appends a Session submenu and Settings to a side panel's own `•••` menu on the Duo rail,
/// so the rail never shows two `•••` buttons at once.
struct RailSessionOverflowSection: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @Environment(\.canOpenMultipleWindows) private var supportsMultipleWindows
    @Environment(\.isRegularWidth) private var isRegularWidth

    var body: some View {
        if let terminal = model.terminals.existing(id) {
            let identity = model.sessions.identity(of: id)
            let hasConversation = identity?.hasConversation == true
            let chrome = model.chrome(id)
            Divider()
            Menu(identity?.name ?? terminal.sessionName, systemImage: "bubble.left") {
                Button("Screen", systemImage: "display") {
                    SessionScreen.show(terminal.host, for: id, model: model, regular: isRegularWidth)
                }
                Divider()
                if hasConversation {
                    Button("Find", systemImage: "magnifyingglass") { window.findInConversation += 1 }
                    Button("Select Messages", systemImage: "checkmark.circle") { window.selectInConversation += 1 }
                }
                if identity != nil {
                    Button("Session Info…", systemImage: "info.circle") { window.sessionInfo = id }
                }
                Button("New Terminal Here", systemImage: "apple.terminal") {
                    chrome.newTerminalName = WorkspaceToolbar.freeName("\(terminal.sessionName)-terminal", on: terminal.host, in: model)
                }
                if supportsMultipleWindows {
                    Divider()
                    Button("Move to New Window", systemImage: "macwindow.badge.plus") { model.openInNewWindow(id) }
                }
                if terminal.isShell {
                    Divider()
                    Button("Close Shell", systemImage: "xmark") { model.closeShell(id) }
                } else {
                    Button("Reconnect", systemImage: "arrow.clockwise") { terminal.reconnect() }
                    Divider()
                    Button("Close", systemImage: "rectangle.portrait.and.arrow.right") {
                        model.terminals.close(id)
                        window.selectedID = nil
                    }
                }
                if identity != nil {
                    Button("End Session", systemImage: "xmark", role: .destructive) {
                        if let session = model.session(id: id) { model.endSession(session) }
                    }
                    .tint(Theme.destructive)
                }
            }
            Button("Settings", systemImage: "gearshape") { model.showSettings = true }
        }
    }
}
#endif
