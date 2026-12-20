import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A file in its own window, opened from the files panel.
struct FileWindowTarget: Codable, Hashable {
    static let windowID = "file"
    let host: String
    let path: String
    /// Opens the window in full screen (Mac).
    var fullScreen = false
}

/// What a file pane offers beyond the panel: full screen, and its own window where the
/// platform has windows. Nil inside a file window or a full-screen file.
struct FileWindowActions {
    var fullScreen: () -> Void
    var newWindow: (() -> Void)?
}

extension EnvironmentValues {
    @Entry var fileWindowActions: FileWindowActions? = nil
    /// In a file's own window, where presenter mode is offered.
    @Entry var isFileWindow = false
    /// Brings a main session window forward (or opens one) from a standalone file window.
    @Entry var fileWindowOpenSessions: (@MainActor () -> Void)? = nil
}

/// Parent Folder, Full Screen, and Open in New Window, for a pane's menu.
struct FileWindowMenuItems: View {
    @Environment(\.fileWindowActions) private var actions
    @Environment(\.isFileWindow) private var isFileWindow
    @Environment(\.panelShowsClose) private var hasClose
    @Environment(\.openParentFolder) private var parentFolder
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        if let parentFolder {
            Button("Parent Folder", systemImage: "folder") {
                Haptics.tap()
                parentFolder.open()
            }
            Divider()
        }
        if let actions {
            Button("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right", action: actions.fullScreen)
            if let newWindow = actions.newWindow {
                Button("Open in New Window", systemImage: "macwindow.badge.plus", action: newWindow)
            }
            Divider()
        } else if isFileWindow, !hasClose {
            Button("New Window", systemImage: "macwindow.badge.plus") {
                openWindow(id: MainWindow.id)
            }
            #if os(iOS)
            Button("Close Window", systemImage: "xmark") {
                dismissWindow()
            }
            #endif
            Divider()
        }
    }
}

/// A menu with only those two and Download, for panes that have no menu of their own.
struct FileWindowMenu: View {
    var doc: RemoteDocument? = nil
    @Environment(\.fileWindowActions) private var actions
    @Environment(\.isFileWindow) private var isFileWindow
    @Environment(\.panelShowsClose) private var hasClose
    @Environment(\.openParentFolder) private var parentFolder
    @Environment(\.railSession) private var railSession

    var body: some View {
        if actions != nil || doc != nil || parentFolder != nil || (isFileWindow && !hasClose) || railSession != nil {
            Menu {
                FileWindowMenuItems()
                if let doc {
                    Button("Reload", systemImage: "arrow.clockwise") { Task { await doc.reload() } }
                        .keyboardShortcut("r", modifiers: .command)
                    DownloadButton(host: doc.host, path: doc.path)
                    #if os(iOS)
                    if doc.kind == .image { SaveToPhotosButton(host: doc.host, path: doc.path) }
                    #endif
                }
                #if os(iOS)
                if let railSession {
                    RailSessionOverflowSection(id: railSession)
                }
                #endif
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("More")
            .menuIndicator(.hidden)
        }
    }
}

/// One file with its own stack: links and parent folders open in the same window.
struct FileWindow: View {
    let host: Host
    let path: String
    /// Set for the full-screen cover on iOS; a window closes itself.
    var onClose: (() -> Void)?
    @State private var root: FileInspector.Page
    @State private var stack: [FileInspector.Page] = []
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    init(host: Host, path: String, onClose: (() -> Void)? = nil) {
        self.host = host
        self.path = path
        self.onClose = onClose
        _root = State(initialValue: .file(RemoteDocument.shared(host: host, path: path)))
    }

    private var startFolder: String { FilePanels.parentFolder(of: path) }

    private var windowTitle: String {
        switch stack.last ?? root {
        case .file(let doc):
            return doc.name
        case .folder(let dir):
            let name = (dir as NSString).lastPathComponent
            return name.isEmpty ? "/" : name
        }
    }

    var body: some View {
        Group {
            #if os(macOS)
            Group {
                if let top = stack.last {
                    pageView(top, isRoot: false).id(top)
                } else {
                    pageView(root, isRoot: true).id(root)
                }
            }
            .transition(.opacity)
            #else
            NavigationStack(path: $stack) {
                pageView(root, isRoot: true)
                    .navigationDestination(for: FileInspector.Page.self) { pageView($0, isRoot: false) }
            }
            #endif
        }
        .environment(\.panelShowsClose, onClose != nil)
        .environment(\.isFileWindow, true)
        #if os(iOS)
        .environment(\.fileWindowOpenSessions, onClose == nil ? openSessionsWindow : nil)
        .onAppear {
            QuickAction.openNewWindow = { [openWindow] in openWindow(id: MainWindow.id) }
            if QuickAction.pendingNewWindow {
                QuickAction.pendingNewWindow = false
                openWindow(id: MainWindow.id)
            }
        }
        #endif
        #if os(macOS)
        // The file's header leads the bar; the system's "File" title pushed it off center.
        .toolbar(removing: .title)
        .navigationTitle(windowTitle)
        #endif
        .canvasBackground()
    }

    #if os(iOS)
    /// Brings an existing session window forward, or opens a fresh one if all session windows were closed.
    private func openSessionsWindow() {
        Haptics.tap()
        if let existingScene = model.windows.compactMap(\.uiScene).first {
            UIApplication.shared.requestSceneSessionActivation(existingScene.session, userActivity: nil, options: nil)
        } else {
            openWindow(id: MainWindow.id)
        }
    }
    #endif

    @ViewBuilder private func pageView(_ page: FileInspector.Page, isRoot: Bool) -> some View {
        switch page {
        case .file(let doc): pane(doc, isRoot: isRoot)
        case .folder(let dir): browser(dir, isRoot: isRoot)
        }
    }

    private func pane(_ doc: RemoteDocument, isRoot: Bool) -> some View {
        DocumentPane(doc: doc, isRoot: isRoot,
                     onClose: { onClose?() ?? dismissWindow() },
                     onOpenLink: { follow($0, from: doc) })
            #if os(macOS)
            .environment(\.panelBack, isRoot ? nil : back)
            #endif
            .environment(\.replacePanelFile, { swap(to: $0) })
            .environment(\.openParentFolder, ParentFolderAction(
                path: FilePanels.parentFolder(of: doc.path),
                isBack: backLeadsToParent(of: doc),
                open: { openParentFolder(of: doc) }
            ))
            .environment(\.fileWindowActions, nil)
    }

    private func browser(_ dir: String, isRoot: Bool) -> some View {
        FileBrowser(host: host, sessionID: nil, path: dir, startPath: startFolder, isRoot: isRoot,
                    onOpenFolder: { p in withAnimation(Motion.gentle) { stack.append(.folder(p)) } },
                    onUp: { up(to: $0) },
                    onOpen: { p in withAnimation(Motion.gentle) { stack.append(.file(RemoteDocument.shared(host: host, path: p))) } },
                    onGo: { p in withAnimation(Motion.gentle) { stack = [.folder(p)] } },
                    onClose: { onClose?() ?? dismissWindow() })
            #if os(macOS)
            .environment(\.panelBack, isRoot ? nil : back)
            #endif
    }

    private func backLeadsToParent(of doc: RemoteDocument) -> Bool {
        guard !stack.isEmpty else { return false }
        let below = stack.dropLast().last ?? root
        return below == .folder(FilePanels.parentFolder(of: doc.path))
    }

    private func openParentFolder(of doc: RemoteDocument) {
        let parent = FilePanels.parentFolder(of: doc.path)
        withAnimation(Motion.gentle) {
            if backLeadsToParent(of: doc) {
                stack.removeLast()
            } else {
                stack.append(.folder(parent))
            }
        }
    }

    private func up(to parent: String) {
        withAnimation(Motion.gentle) {
            if !stack.isEmpty, (stack.dropLast().last ?? root) == .folder(parent) {
                stack.removeLast()
            } else if case .folder = stack.last {
                stack[stack.count - 1] = .folder(parent)
            } else {
                stack.append(.folder(parent))
            }
        }
    }

    private func swap(to targetPath: String) {
        let replacement = RemoteDocument.shared(host: host, path: targetPath)
        if stack.isEmpty {
            root = .file(replacement)
        } else {
            stack[stack.count - 1] = .file(replacement)
        }
    }

    #if os(macOS)
    private func back() {
        withAnimation(Motion.gentle) {
            if !stack.isEmpty { stack.removeLast() }
        }
    }
    #endif

    private func follow(_ link: String, from doc: RemoteDocument) {
        let clean = link.components(separatedBy: "#").first ?? link
        guard !clean.isEmpty else { return }
        let dir = (doc.path as NSString).deletingLastPathComponent
        let target = clean.hasPrefix("/") ? clean : (dir as NSString).appendingPathComponent(clean)
        stack.append(.file(RemoteDocument.shared(host: host, path: (target as NSString).standardizingPath)))
    }
}

#if os(macOS)
/// Puts the window it's in into full screen once, when it first appears.
struct EnterFullScreen: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window, !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}
#endif

/// The scene for file windows, on the Mac and iPad.
struct FileWindowScene: Scene {
    let model: AppModel

    var body: some Scene {
        WindowGroup("File", id: FileWindowTarget.windowID, for: FileWindowTarget.self) { $target in
            Group {
                if let target, let host = model.hosts.host(named: target.host) {
                    FileWindow(host: host, path: target.path)
                        #if os(macOS)
                        .background { if target.fullScreen { EnterFullScreen() } }
                        .frame(minWidth: 480, minHeight: 360)
                        #endif
                } else {
                    FileWindowUnavailable()
                }
            }
            .environment(model)
            .tint(Theme.accent)
            .appAppearance()
        }
        #if os(macOS)
        .defaultSize(width: 900, height: 1000)
        #endif
    }
}

private struct FileWindowUnavailable: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        EmptyState("File unavailable", symbol: "doc.questionmark") {
            EmptyStateButton(title: "Open Sessions", symbol: "sidebar.leading") {
                openWindow(id: MainWindow.id)
            }
        }
        .canvasBackground()
    }
}
