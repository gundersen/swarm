import SwiftUI
import Observation
#if os(iOS)
import UIKit
#endif

/// What one window shows: its session, whether its sidebar shows, and what's open over it. Each
/// window has its own, so two windows show two sessions. A view in a window reads its window's
/// from the environment; the model's properties of the same names act on the window in front,
/// which is where commands, notifications and other devices' opens land.
@MainActor
@Observable
final class WindowState {
    @ObservationIgnored weak var model: AppModel?
    #if os(macOS)
    /// The window itself, to tell session windows from the app's others.
    @ObservationIgnored weak var nsWindow: NSWindow?
    #else
    /// The window's scene, so standalone file windows can bring an existing session window forward.
    @ObservationIgnored weak var uiScene: UIWindowScene?
    #endif

    /// The session on screen. A session shows in one window at a time, since its terminal can
    /// only be in one: picking one another window shows brings that window forward instead.
    var selectedID: String? {
        didSet {
            guard selectedID != oldValue else { return }
            if let id = selectedID, let model, model.windows.contains(where: { $0 !== self && $0.selectedID == id }) {
                selectedID = oldValue
                model.bringForward(id)
                return
            }
            if let selectedID { UserDefaults.standard.set(selectedID, forKey: DefaultsKey.lastSession) }
            model?.selectionChanged(in: self)
        }
    }
    var columns: NavigationSplitViewVisibility
    /// The session list is slid out over the session at phone width.
    var isSessionDrawerOpen = false
    var showNewSession = false
    /// Where the next New Session starts, when opened from a folder.
    var newSessionPreset: NewSessionPreset?
    /// Bumped to open the find bar in this window's conversation.
    var findInConversation = 0
    /// Bumped to enter multi-select mode in this window's conversation.
    var selectInConversation = 0
    /// The session whose info sheet shows: its name, tag, group and notifications.
    var sessionInfo: String?
    var showShortcuts = false
    var showCommands = false
    #if os(iOS)
    /// The window's trailing edge is the Duo's rail, where the trailing column's toolbar stands.
    var onRail = false
    /// The side panel is open but stepped aside for the sidebar, in a window too narrow for both.
    var panelAside = false
    #endif
    /// The session ⌘W asks to end.
    var confirmEnd: TmuxSession?
    var fullImage: RemoteDocument?
    /// The layout before going to the background, restored on return: the app switcher's
    /// snapshots redraw the window at other sizes and the split view keeps its sidebar hidden after.
    @ObservationIgnored private var beforeLeaving: (columns: NavigationSplitViewVisibility, isSessionDrawerOpen: Bool)?

    /// A window opened for one session starts with the session alone, its sidebar tucked away.
    init(session: String?) {
        selectedID = session
        columns = session == nil ? .all : .detailOnly
    }

    func leavingForeground() {
        if beforeLeaving == nil { beforeLeaving = (columns, isSessionDrawerOpen) }
    }

    /// Restores the layout twice, since the split view resettles its own a moment after returning.
    func backInForeground() {
        guard let saved = beforeLeaving else { return }
        beforeLeaving = nil
        restore(saved)
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            restore(saved)
        }
    }

    private func restore(_ saved: (columns: NavigationSplitViewVisibility, isSessionDrawerOpen: Bool)) {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            if columns != saved.columns { columns = saved.columns }
            if isSessionDrawerOpen != saved.isSessionDrawerOpen { isSessionDrawerOpen = saved.isSessionDrawerOpen }
        }
    }
}
