import SwiftUI

/// The selected session's files panel: a navigation stack rooted at the session's
/// folder, or at the first file when a link opened one directly.
struct FileInspector: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.canOpenMultipleWindows) private var canOpenMultipleWindows
    @Environment(\.isRegularWidth) private var isRegularWidth
    #if os(iOS)
    @State private var fullScreen: RemoteDocument?
    #endif

    enum Page: Hashable {
        case folder(String)
        case file(RemoteDocument)

        nonisolated static func == (a: Page, b: Page) -> Bool {
            switch (a, b) {
            case (.folder(let x), .folder(let y)): x == y
            case (.file(let x), .file(let y)): x === y
            default: false
            }
        }

        nonisolated func hash(into hasher: inout Hasher) {
            switch self {
            case .folder(let p): hasher.combine(p)
            case .file(let d): hasher.combine(ObjectIdentifier(d))
            }
        }
    }

    var body: some View {
        Group {
            #if os(macOS)
            macBody
            #else
            stackBody
            #endif
        }
        #if os(iOS)
        .fullScreenCover(item: $fullScreen) { doc in
            FileWindow(host: doc.host, path: doc.path) { fullScreen = nil }
                .environment(model)
        }
        #endif
        .overlay(alignment: .top) {
            if let notice = model.files.panelNotice[id] {
                PanelNotice(text: notice)
                    .padding(.top, Space.xxl + Space.l)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(3))
                        withAnimation(Motion.gentle) { model.files.panelNotice[id] = nil }
                    }
            }
        }
        .animation(Motion.gentle, value: model.files.panelNotice[id])
        .tapDismissesComposerKeyboard()
        #if os(macOS)
        .onGeometryChange(for: Int.self) { Int($0.size.width.rounded()) } action: { PanelWidth.note($0, for: id) }
        #endif
    }

    #if os(macOS)
    /// Only the top page, each with its own Back button, instead of a navigation stack. A stack in the
    /// inspector keeps re-adding its items to the window toolbar on focus changes until AppKit crashes.
    @ViewBuilder private var macBody: some View {
        let docs = model.files.docStacks[id] ?? []
        let folders = model.files.folderStacks[id] ?? []
        Group {
            if let start = model.files.browserRoots[id], let host = host {
                if let doc = docs.last {
                    pane(doc, isRoot: false).id(ObjectIdentifier(doc))
                } else {
                    let path = folders.last ?? start
                    browser(path, start: start, host: host, isRoot: folders.isEmpty).id(path)
                }
            } else if let doc = docs.last {
                pane(doc, isRoot: docs.count == 1).id(ObjectIdentifier(doc))
            }
        }
        .transition(.opacity)
    }
    #endif

    @ViewBuilder private var stackBody: some View {
        let docs = model.files.docStacks[id] ?? []
        if let start = model.files.browserRoots[id], let host = host {
            let folders = model.files.folderStacks[id] ?? []
            NavigationStack(path: Binding(
                get: { folders.map(Page.folder) + docs.map(Page.file) },
                set: { pages in
                    model.files.folderStacks[id] = pages.compactMap { if case .folder(let p) = $0 { p } else { nil } }
                    model.files.docStacks[id] = pages.compactMap { if case .file(let d) = $0 { d } else { nil } }
                })) {
                browser(start, start: start, host: host, isRoot: true)
                    .navigationDestination(for: Page.self) { page in
                        switch page {
                        case .folder(let path): browser(path, start: start, host: host, isRoot: false)
                        case .file(let doc): pane(doc, isRoot: false)
                        }
                    }
            }
        } else if let root = docs.first {
            NavigationStack(path: Binding(
                get: { Array(docs.dropFirst()) },
                set: { model.files.docStacks[id] = [root] + $0 })) {
                pane(root, isRoot: true)
                    .navigationDestination(for: RemoteDocument.self) { pane($0, isRoot: false) }
            }
        }
    }

    private var host: Host? {
        model.hosts.host(named: TmuxSession.host(ofID: id))
    }

    private func browser(_ path: String, start: String, host: Host, isRoot: Bool) -> some View {
        FileBrowser(host: host, sessionID: id, path: path, startPath: start, isRoot: isRoot,
                    onOpenFolder: { p in withAnimation(Motion.gentle) { model.files.folderStacks[id, default: []].append(p) } },
                    onUp: { parent in withAnimation(Motion.gentle) { up(to: parent, start: start) } },
                    onOpen: { model.files.open(file: $0, for: id, host: host) },
                    onGo: { model.files.go(to: $0, for: id) },
                    onClose: { model.files.closeFilesPanel(for: id) })
            #if os(macOS)
            .environment(\.panelBack, isRoot ? nil : back)
            #endif
    }

    private func pane(_ doc: RemoteDocument, isRoot: Bool) -> some View {
        DocumentPane(doc: doc, isRoot: isRoot,
                     onClose: { model.files.closeFilesPanel(for: id) },
                     onOpenLink: { model.files.follow(link: $0, from: doc, for: id) })
            #if os(macOS)
            .environment(\.panelBack, !isRoot || model.files.browserRoots[id] != nil ? back : nil)
            #endif
            .environment(\.replacePanelFile, { path in swap(to: path) })
            .environment(\.openParentFolder, ParentFolderAction(
                path: FilePanels.parentFolder(of: doc.path),
                isBack: model.files.backLeadsToParent(of: doc.path, for: id),
                open: { model.files.openParentFolder(of: doc.path, for: id) }
            ))
            .environment(\.fileWindowActions, windowActions(doc))
    }

    private func windowActions(_ doc: RemoteDocument) -> FileWindowActions {
        let target = FileWindowTarget(host: doc.host.name, path: doc.path)
        #if os(macOS)
        return FileWindowActions(
            fullScreen: { openWindow(id: FileWindowTarget.windowID, value: FileWindowTarget(host: doc.host.name, path: doc.path, fullScreen: true)) },
            newWindow: { openWindow(id: FileWindowTarget.windowID, value: target) })
        #else
        return FileWindowActions(
            fullScreen: { fullScreen = doc },
            newWindow: canOpenMultipleWindows ? { openFileInNewWindow(target) } : nil)
        #endif
    }

    #if os(iOS)
    /// Opens the file in a new scene using the root window's `openWindow` action so it works even
    /// when `FileInspector` is presented inside a compact sheet (such as folded Duo or Split View).
    private func openFileInNewWindow(_ target: FileWindowTarget) {
        let open = model.openFileWindowAction ?? { [openWindow] t in openWindow(id: FileWindowTarget.windowID, value: t) }
        if !isRegularWidth {
            model.files.closeFilesPanel(for: id)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                open(target)
            }
        } else {
            open(target)
        }
    }
    #endif

    /// Replaces the top file, so stepping through a folder doesn't stack up pages.
    private func swap(to path: String) {
        guard var docs = model.files.docStacks[id], let top = docs.last else { return }
        docs[docs.count - 1] = RemoteDocument.shared(host: top.host, path: path)
        model.files.docStacks[id] = docs
    }

    /// Goes to the enclosing folder: pops the page when it's the one below, so going up
    /// after going down doesn't pile up pages, else swaps the top folder for its parent.
    private func up(to parent: String, start: String) {
        var folders = model.files.folderStacks[id] ?? []
        if folders.isEmpty {
            folders = [parent]
        } else if (folders.dropLast().last ?? start) == parent {
            folders.removeLast()
        } else {
            folders[folders.count - 1] = parent
        }
        model.files.folderStacks[id] = folders.isEmpty ? nil : folders
    }

    /// Pops the top file, or with none open, the top folder.
    private func back() {
        withAnimation(Motion.gentle) {
            if var docs = model.files.docStacks[id], !docs.isEmpty {
                docs.removeLast()
                model.files.docStacks[id] = docs
            } else if var folders = model.files.folderStacks[id], !folders.isEmpty {
                folders.removeLast()
                model.files.folderStacks[id] = folders
            }
        }
    }
}

/// A short glass note at the top of the panel saying what just failed.
struct PanelNotice: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "questionmark.folder")
            .font(.callout.weight(.medium))
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.s)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, Space.l)
            .allowsHitTesting(false)
            .accessibilityAddTraits(.isStaticText)
    }
}

/// The side panel's last width per session, in UserDefaults and deliberately unobserved:
/// an observed width re-lays the window during a drag and squeezes the panel.
@MainActor
enum PanelWidth {
    private static let key = DefaultsKey.panelWidths
    private static let lastKey = DefaultsKey.panelWidth
    private static var pending: Task<Void, Never>?

    static func saved(for id: String?) -> CGFloat {
        let d = UserDefaults.standard
        if let id, let w = (d.dictionary(forKey: key) as? [String: Double])?[id] { return CGFloat(w) }
        return CGFloat(d.object(forKey: lastKey) as? Double ?? Double(ColumnLayout.panelIdealWidth))
    }

    /// Saves a width once the drag stops; widths under `panelSavedMinWidth` come from a squeezed column and aren't saved.
    static func note(_ width: Int, for id: String) {
        pending?.cancel()
        guard width > ColumnLayout.panelSavedMinWidth else { return }
        pending = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            let d = UserDefaults.standard
            var all = d.dictionary(forKey: key) as? [String: Double] ?? [:]
            all[id] = Double(width)
            d.set(all, forKey: key)
            d.set(Double(width), forKey: lastKey)
        }
    }
}
