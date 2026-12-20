import SwiftUI

/// One folder on a host as a page in the files panel. Rows use plain buttons, since
/// a Mac list draws a gray card behind default ones.
struct FileBrowser: View {
    let host: Host
    let sessionID: String?
    let path: String
    let startPath: String
    var isRoot: Bool? = nil
    var onOpenFolder: (String) -> Void
    /// Goes to the enclosing folder: back a page when that's where you came from.
    var onUp: (String) -> Void
    var onOpen: (String) -> Void
    var onGo: (String) -> Void
    var onClose: () -> Void

    @State private var entries: [RemoteEntry] = []
    /// The folder's git changes; nil outside a repository.
    @State private var git: GitFolderStatus?
    /// The file or folder whose history shows, on iOS.
    @State private var historyOf: RemoteEntry?
    @State private var changes: RemoteEntry?
    @State private var showsRepository = false
    @State private var loading = false
    @State private var error: String?
    @State private var query = ""
    /// The search field shows only when chosen from the menu, so pull to refresh
    /// doesn't reveal it.
    @State private var filtering = false
    /// Files in folders below whose names match the search, by path.
    @State private var found: [String] = []
    /// Files here and below whose contents match, with the first matching line.
    @State private var contentHits: [RemoteFiles.ContentHit] = []
    @State private var searchingBelow = false
    /// Picked rows, by path: on the Mac with Command or Shift, on iOS after Select in a row's menu.
    @State private var selected: Set<String> = []
    #if os(macOS)
    @FocusState private var searchFocused: Bool
    /// Where a Shift range starts.
    @State private var anchor: String?
    #else
    /// Taps pick files instead of opening them, until Done.
    @State private var selecting = false
    @State private var sharing = false
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(DefaultsKey.filesShowHidden) private var showHidden = false
    @Environment(\.panelShowsClose) private var hasClose
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        List {
            if path != "/", query.isEmpty {
                Button { onUp(parent) } label: { upRow }
                    .buttonStyle(.plain)
                    .plainListRow()
            }
            ForEach(visible) { entry in
            Button {
                #if os(macOS)
                if select(entry) { return }
                #else
                if selecting { return toggle(entry) }
                #endif
                if entry.isDirectory { onOpenFolder(entry.path) }
                else if change(entry)?.kind == .deleted { showChanges(entry) }
                else { onOpen(entry.path) }
            } label: {
                row(entry)
                    #if os(macOS)
                    .background {
                        if selected.contains(entry.path) {
                            RoundedRectangle(cornerRadius: Radius.xs).fill(Color.accentColor.opacity(0.2))
                                .padding(.horizontal, -Space.s)
                        }
                    }
                    #else
                    .modifier(PickMark(shown: selecting, picked: selected.contains(entry.path), pickable: pickable(entry)))
                    #endif
            }
            .buttonStyle(.plain)
            .plainListRow()
            .contextMenu {
                #if os(macOS)
                if selected.count > 1, selected.contains(entry.path) {
                    selectionActions
                } else {
                    entryMenu(entry)
                }
                #else
                if !selecting {
                    Group {
                        if pickable(entry) {
                            Button("Select", systemImage: "checkmark.circle") { startSelecting(entry) }
                            DownloadButton(host: host, path: entry.path)
                            if entry.isMedia { SaveToPhotosButton(host: host, path: entry.path) }
                            Divider()
                        }
                        entryMenu(entry)
                    }
                    .tint(.primary)
                }
                #endif
            }
            }
            if searchesBelow {
                Section {
                    ForEach(below, id: \.self) { file in
                        Button { onOpen(file) } label: { foundRow(file) }
                            .buttonStyle(.plain)
                            .plainListRow()
                    }
                    if searchingBelow && below.isEmpty {
                        HStack { Spacer(); Loading(size: .small); Spacer() }
                            .plainListRow()
                    }
                } header: {
                    if !below.isEmpty || searchingBelow {
                        Text("In folders below").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                if !contentHits.isEmpty {
                    Section {
                        ForEach(contentHits, id: \.self) { hit in
                            Button { onOpen(hit.path) } label: { contentRow(hit) }
                                .buttonStyle(.plain)
                                .plainListRow()
                        }
                    } header: {
                        Text("In file contents").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .task(id: searchesBelow ? query + "\u{0}" + path : "") { await searchBelow() }
        .sheet(item: $changes) { entry in
            if let git, let source = diffSource(entry, git) {
                GitSheet { GitDiffPage(host: host, source: source) }
            }
        }
        .sheet(item: $historyOf) { entry in
            if let git, let path = relativePath(entry, git) {
                GitSheet {
                    GitHistoryView(host: host, root: git.root, path: path)
                        .navigationDestination(for: GitRoute.self) { route in
                            switch route {
                            case .diff(let source): GitDiffPage(host: host, source: source)
                            case .commit(let commit): GitCommitView(host: host, root: git.root, commit: commit)
                            case .history(let p): GitHistoryView(host: host, root: git.root, path: p)
                            }
                        }
                }
            }
        }
        .sheet(isPresented: $showsRepository) {
            if let git {
                GitSheet { GitRepositoryView(host: host, status: git, onOpenFolder: onGo) }
            }
        }
        #if os(macOS)
        .contextMenu { folderActions }
        #endif
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, Self.rowHeight)
        .scrollContentBackground(.hidden)
        .canvasBackground()
        .overlay { emptyOverlay }
        #if os(iOS)
        .modifier(FilterField(on: $filtering, query: $query))
        #endif
        #if os(iOS)
        .paneBar(title: selecting ? selectionTitle : title, isRoot: isRootPage, onClose: onClose) { EmptyView() }
        .safeAreaInset(edge: .top, spacing: 0) { pathBar }
        .toolbar { if selecting { selectionBar } }
        .onChange(of: path) { endSelecting() }
        #else
        // On the Mac the folder takes the panel's part of the window toolbar, as a file does.
        .paneBar(title: title, subtitle: PathText.homeAbbreviated(path), isRoot: isRootPage, onClose: onClose) {
            if let git, !git.branch.isEmpty {
                GitBranchLabel(status: git)
                    .contentShape(Rectangle())
                    .onTapGesture { showRepository() }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { showRepository() }
            }
        } actions: {
            menu
        }
        .background { upShortcuts }
        .background {
            Button("Search") { startSearch() }.keyboardShortcut("f", modifiers: .command)
                .opacity(0).accessibilityHidden(true)
        }
        .safeAreaInset(edge: .top, spacing: 0) { if filtering { macSearchField } }
        #endif
        .refreshable { await reload() }
        .task(id: path) { await load() }
        .task(id: "\(path) \(scenePhase)") { await follow() }
        #if os(macOS)
        .onChange(of: path) { selected = []; anchor = nil }
        .onExitCommand { selected = [] }
        #endif
        #if DEBUG
        .onAppear { if let q = DebugFlag.fileSearch.value { filtering = true; query = q } }
        #if os(iOS)
        .onChange(of: entries) {
            guard !selecting, let names = DebugFlag.fileSelect.value else { return }
            let picked = Set(names.split(separator: ",").map(String.init))
            selected = Set(entries.filter { picked.contains($0.name) }.map(\.path))
            selecting = true
        }
        #endif
        #endif
    }

    private func startSearch() {
        filtering = true
        #if os(macOS)
        searchFocused = true
        #endif
    }

    #if os(macOS)
    private var macSearchField: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onExitCommand { endSearch() }
            Button { endSearch() } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .foregroundStyle(.tertiary)
                .accessibilityLabel("Close Search")
        }
        .font(.system(size: 13))
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background(Theme.fill, in: Capsule())
        .padding(.horizontal, Space.m)
        .padding(.bottom, Space.s)
        .background(Theme.canvas)
        .onAppear { searchFocused = true }
    }

    private func endSearch() {
        query = ""
        filtering = false
    }
    #endif

    /// Two letters before the folders below are searched: one matches nearly everything.
    private var searchesBelow: Bool { query.trimmingCharacters(in: .whitespaces).count >= 2 }

    /// Matches below this folder, not the ones listed in it already.
    private var below: [String] {
        let base = path.hasSuffix("/") ? path : path + "/"
        return found.filter { $0.hasPrefix(base) && $0.dropFirst(base.count).contains("/") }
    }

    private func searchBelow() async {
        guard searchesBelow else { found = []; contentHits = []; searchingBelow = false; return }
        searchingBelow = true
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        let q = query.trimmingCharacters(in: .whitespaces)
        async let names = RemoteFiles.search(q, under: path, on: host)
        async let contents = RemoteFiles.searchContents(q, under: path, on: host)
        let paths = (try? await names) ?? []
        let hits = (try? await contents) ?? []
        guard !Task.isCancelled else { return }
        contentHits = hits.sorted { a, b in
            let ad = a.path.filter { $0 == "/" }.count, bd = b.path.filter { $0 == "/" }.count
            return ad != bd ? ad < bd : a.path.localizedStandardCompare(b.path) == .orderedAscending
        }
        // Names that start with the search first, then shallower paths.
        found = paths.sorted { a, b in
            let an = (a as NSString).lastPathComponent.lowercased().hasPrefix(q.lowercased())
            let bn = (b as NSString).lastPathComponent.lowercased().hasPrefix(q.lowercased())
            if an != bn { return an }
            let ad = a.filter { $0 == "/" }.count, bd = b.filter { $0 == "/" }.count
            if ad != bd { return ad < bd }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
        searchingBelow = false
    }

    /// A file whose contents match: its name and folder from here, and the line that matched.
    private func contentRow(_ hit: RemoteFiles.ContentHit) -> some View {
        let base = path.hasSuffix("/") ? path : path + "/"
        let relative = String(hit.path.dropFirst(base.count))
        let folder = (relative as NSString).deletingLastPathComponent
        let entry = RemoteEntry(name: (hit.path as NSString).lastPathComponent, path: hit.path, isDirectory: false, size: 0, modified: nil)
        return HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Image(systemName: icon(entry))
                .foregroundStyle(iconColor(entry))
                .frame(width: Size.rowIcon)
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.xs) {
                    Text(entry.name).mono(Self.nameSize).lineLimit(1)
                    if !folder.isEmpty {
                        Text(folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                }
                Text(highlighted(hit.text))
                    .mono(Self.nameSize - 3)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Space.xxs)
        .contentShape(Rectangle())
    }

    /// The line with the search in it marked.
    private func highlighted(_ line: String) -> AttributedString {
        var text = AttributedString(line)
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty, let range = text.range(of: q, options: .caseInsensitive) {
            text[range].foregroundColor = Theme.accent
        }
        return text
    }

    /// A match below: its name, and its folder from here.
    private func foundRow(_ file: String) -> some View {
        let base = path.hasSuffix("/") ? path : path + "/"
        let relative = String(file.dropFirst(base.count))
        let folder = (relative as NSString).deletingLastPathComponent
        let entry = RemoteEntry(name: (file as NSString).lastPathComponent, path: file, isDirectory: false, size: 0, modified: nil)
        return HStack(spacing: Space.m) {
            Image(systemName: icon(entry))
                .foregroundStyle(iconColor(entry))
                .frame(width: Size.rowIcon)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(entry.name).mono(Self.nameSize).lineLimit(1)
                Text(folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Space.xxs)
        .contentShape(Rectangle())
    }

    private var parent: String {
        let p = (path as NSString).deletingLastPathComponent
        return p.isEmpty ? "/" : p
    }

    /// The path, the branch and the menu; on the Mac, Close on the first page.
    private var pathBar: some View {
        HStack(spacing: Space.m) {
            #if os(macOS)
            if hasClose, isRootPage {
                Button(action: onClose) { Image(systemName: "xmark") }
                    .help("Close")
                    .accessibilityLabel("Close")
            }
            #endif
            PathText(path)
                .mono(12)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .copiesOnTap(path)
            if let git, !git.branch.isEmpty {
                GitBranchChip(status: git) { showRepository() }
            }
            #if os(iOS)
            if !selecting { menu }
            #endif
        }
        .background { upShortcuts }
        .buttonStyle(.borderless)
        .font(.system(size: 14))
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s)
        .background(Theme.canvas)
        #if os(macOS)
        .contentShape(Rectangle())
        .contextMenu { folderActions }
        #endif
    }

    /// ⌘↑ and ⌘[ go to the enclosing folder.
    @ViewBuilder private var upShortcuts: some View {
        if path != "/" {
            Group {
                Button("Enclosing Folder") { onUp(parent) }.keyboardShortcut(.upArrow, modifiers: .command)
                Button("Back") { onUp(parent) }.keyboardShortcut("[", modifiers: .command)
            }
            .opacity(0)
            .accessibilityHidden(true)
        }
    }

    private var isRootPage: Bool { isRoot ?? (path == startPath) }

    private var title: String {
        let name = (path as NSString).lastPathComponent
        return name.isEmpty ? "/" : name
    }

    private var emptyOverlay: some View {
        Group {
            if loading && entries.isEmpty {
                Loading()
            } else if let error {
                LoadFailedState(name: "this folder", host: host, symbol: "folder.badge.questionmark", error: error) { await load() }
            } else if !loading && visible.isEmpty && !query.isEmpty {
                if !searchingBelow && below.isEmpty && contentHits.isEmpty { EmptyState.search(query) }
            } else if !loading && visible.isEmpty {
                EmptyState("Empty folder", symbol: "folder")
            }
        }
        .transition(.opacity)
    }

    /// The folder's menu: a button on iOS, a right-click anywhere in the panel on the Mac.
    private var menu: some View {
        Menu {
            folderActions
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .fixedSize()
        .accessibilityLabel("Folder")
    }

    #if os(macOS)
    /// What a row offers: its file opened in the editor or shown in Finder, a folder opened in either.
    @ViewBuilder private func entryActions(_ e: RemoteEntry) -> some View {
        if let editor = CodeEditor.chosen, change(e)?.kind != .deleted {
            Button("Open in \(editor.title)", systemImage: "chevron.left.forwardslash.chevron.right") {
                editor.open(e.path, on: host, home: homePath, isDirectory: e.isDirectory)
            }
        }
        if LocalFolders.reachable(host), change(e)?.kind != .deleted {
            Button(e.isDirectory ? "Open in Finder" : "Show in Finder", systemImage: "folder") {
                guard let url = LocalFolders.local(e.path, on: host, home: homePath, isDirectory: e.isDirectory) else {
                    NSSound.beep()
                    return
                }
                if e.isDirectory { LocalFolders.openInFinder(url) } else { LocalFolders.reveal(url) }
            }
        }
        Button("Copy Path", systemImage: "doc.on.doc") { Pasteboard.string = e.path }
        if !e.isDirectory, change(e)?.kind != .deleted {
            DownloadButton(host: host, path: e.path)
        }
    }
    #endif

    /// A row's menu: its git changes and history, and on the Mac what it opens in.
    @ViewBuilder private func entryMenu(_ entry: RemoteEntry) -> some View {
        if change(entry) != nil {
            Button("Show Changes", systemImage: "plus.forwardslash.minus") { showChanges(entry) }
        }
        if let git, !git.root.isEmpty, change(entry)?.kind != .new {
            Button("History", systemImage: "clock.arrow.circlepath") { showHistory(entry) }
        }
        #if os(macOS)
        Divider()
        entryActions(entry)
        #endif
    }

    #if os(macOS)
    /// Command-click adds or removes a row, Shift-click selects from the last one picked;
    /// a plain click clears the selection and opens the row. True when the click selected.
    private func select(_ entry: RemoteEntry) -> Bool {
        let mods = NSEvent.modifierFlags.intersection([.command, .shift])
        if mods.contains(.command) {
            if selected.remove(entry.path) == nil { selected.insert(entry.path) }
            anchor = entry.path
            return true
        }
        if mods.contains(.shift) {
            let rows = visible.map(\.path)
            if let anchor, let a = rows.firstIndex(of: anchor), let b = rows.firstIndex(of: entry.path) {
                selected = Set(rows[min(a, b)...max(a, b)])
            } else {
                selected = [entry.path]
                anchor = entry.path
            }
            return true
        }
        selected = []
        anchor = entry.path
        return false
    }

    /// The menu for several selected rows: their files downloaded at once, their paths copied.
    @ViewBuilder private var selectionActions: some View {
        let rows = visible.filter { selected.contains($0.path) }
        let files = rows.filter(pickable).map(\.path)
        if !files.isEmpty {
            Button(files.count == 1 ? "Download" : "Download \(files.count) Files", systemImage: "arrow.down.circle") {
                Task { await FileDownload.start(files, on: host) }
            }
        }
        Button("Copy Paths", systemImage: "doc.on.doc") { Pasteboard.string = rows.map(\.path).joined(separator: "\n") }
    }
    #endif

    /// Files that can be downloaded: not folders, and not files removed since the last commit.
    private func pickable(_ e: RemoteEntry) -> Bool {
        !e.isDirectory && change(e)?.kind != .deleted
    }

    #if os(iOS)
    private var selectionTitle: String {
        let count = pickedFiles.count
        return count == 0 ? "Select Files" : "\(count) Selected"
    }

    /// The picked files still in the folder, in its order, which the share sheet keeps. Not just
    /// the visible ones: a search narrowed after picking would leave files out.
    private var pickedFiles: [String] {
        withRemoved.filter { selected.contains($0.path) && pickable($0) }.map(\.path)
    }

    private var pickableFiles: [String] { visible.filter(pickable).map(\.path) }

    private func startSelecting(_ entry: RemoteEntry) {
        withAnimation(Motion.quick) {
            selecting = true
            selected = [entry.path]
        }
    }

    private func endSelecting() {
        withAnimation(Motion.quick) {
            selecting = false
            selected = []
        }
    }

    private func toggle(_ entry: RemoteEntry) {
        guard pickable(entry) else { return }
        if selected.remove(entry.path) == nil { selected.insert(entry.path) }
    }

    /// Done at the top; Select All, Save to Photos and Share at the bottom. Share downloads the
    /// picked files and hands them to one share sheet, to save to Files or send on.
    @ToolbarContentBuilder private var selectionBar: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) {
            Button("Done") { endSelecting() }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            let all = pickableFiles
            if !all.isEmpty, Set(all).isSubset(of: selected) {
                Button("Deselect All") { selected = [] }
            } else {
                Button("Select All") { selected.formUnion(all) }
                    .disabled(all.isEmpty)
            }
            Spacer()
            if sharing {
                ProgressView()
            } else {
                let media = pickedMedia
                Button("Save to Photos", systemImage: "photo.badge.arrow.down") { send { await FileDownload.saveToPhotos(media, on: host) } }
                    .disabled(media.isEmpty)
                Button("Share", systemImage: "square.and.arrow.up") { send { await FileDownload.start(pickedFiles, on: host) } }
                    .disabled(pickedFiles.isEmpty)
            }
        }
    }

    /// The picked photos and videos, which Save to Photos takes; other files it leaves.
    private var pickedMedia: [String] {
        withRemoved.filter { selected.contains($0.path) && pickable($0) && $0.isMedia }.map(\.path)
    }

    /// Downloads for Share or Save to Photos, with a spinner in their place meanwhile.
    private func send(_ work: @escaping () async -> Void) {
        sharing = true
        Task {
            await work()
            sharing = false
        }
    }
    #endif

    @ViewBuilder private var folderActions: some View {
            Button("Search", systemImage: "magnifyingglass") { startSearch() }
            Button("Reload", systemImage: "arrow.clockwise") { Task { await reload() } }
                .keyboardShortcut("r", modifiers: .command)
            Toggle("Hidden Files", systemImage: "eye", isOn: $showHidden)
            Divider()
            if sessionID != nil {
                Button("Session Folder", systemImage: "terminal") { onGo(startPath) }
            }
            Button("Home", systemImage: "house") { onGo(homePath) }
            Button("Copy Path", systemImage: "doc.on.doc") { Pasteboard.string = path }
            #if os(macOS)
            let editor = CodeEditor.chosen
            if editor != nil || LocalFolders.reachable(host) { Divider() }
            if let editor {
                Button("Open in \(editor.title)", systemImage: "chevron.left.forwardslash.chevron.right") {
                    editor.open(path, on: host, home: homePath)
                }
            }
            if LocalFolders.reachable(host) {
                Button("Open in Finder", systemImage: "folder") { openInFinder() }
            }
            #endif
            if hasClose {
                Divider()
                Button("Close", systemImage: "xmark", action: onClose)
            }
    }

    /// The enclosing folder, as `..` at the top of the list.
    private var upRow: some View {
        HStack(spacing: Space.m) {
            Image(systemName: "arrow.turn.left.up")
                .foregroundStyle(.secondary)
                .frame(width: Size.rowIcon)
            Text("..").mono(Self.nameSize)
            Spacer(minLength: 0)
        }
        .padding(.vertical, Space.xxs)
        .contentShape(Rectangle())
        .accessibilityLabel("Enclosing Folder")
    }

    private func row(_ e: RemoteEntry) -> some View {
        let change = change(e)
        return HStack(spacing: Space.m) {
            Image(systemName: icon(e))
                .foregroundStyle(iconColor(e))
                .frame(width: Size.rowIcon)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(e.name).mono(Self.nameSize).lineLimit(1)
                    .strikethrough(change?.kind == .deleted)
                    .foregroundStyle(change?.color ?? .primary)
                if change?.kind == .deleted {
                    Text("Removed").font(.caption).foregroundStyle(.secondary)
                } else if !e.isDirectory, let m = e.modified {
                    Text("\(m, format: .relative(presentation: .named)) · \(ByteCountFormatter.string(fromByteCount: Int64(e.size), countStyle: .file))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if let change {
                GitBadge(change: change)
            } else if e.isDirectory, let summary = git?.folders[e.name] {
                GitFolderBadge(summary: summary)
            }
        }
        .padding(.vertical, Space.xxs)
        .contentShape(Rectangle())
    }

    private func icon(_ e: RemoteEntry) -> String {
        if e.isDirectory { return "folder.fill" }
        switch e.kind {
        case .markdown: return "doc.richtext.fill"
        case .image: return "photo"
        case .video: return "film"
        case .pdf: return "doc.richtext"
        case .model, .scad: return "cube"
        case .text: return "doc.text"
        case .binary: return "doc"
        }
    }

    private func iconColor(_ e: RemoteEntry) -> Color {
        e.isDirectory ? .secondary : (e.canOpen ? Theme.accent : Color.secondary.opacity(0.5))
    }

    private func change(_ e: RemoteEntry) -> GitChange? {
        e.isDirectory ? nil : git?.files[e.name]
    }

    /// The repository: a window of its own on the Mac, a sheet on iOS.
    private func showRepository(file: String? = nil) {
        #if os(macOS)
        openWindow(id: GitWindowTarget.windowID, value: GitWindowTarget(host: host.name, folder: path, session: sessionID, file: file))
        #else
        showsRepository = true
        #endif
    }

    /// The entry's commits: in the repository window on the Mac, a sheet on iOS.
    private func showHistory(_ entry: RemoteEntry) {
        #if os(macOS)
        openWindow(id: GitWindowTarget.windowID,
                   value: GitWindowTarget(host: host.name, folder: path, session: sessionID, history: entry.path + (entry.isDirectory ? "/" : "")))
        #else
        historyOf = entry
        #endif
    }

    /// The entry's path from the repository's root; a folder's ends in a slash.
    private func relativePath(_ e: RemoteEntry, _ git: GitFolderStatus) -> String? {
        guard e.path.hasPrefix(git.root + "/") else { return nil }
        return String(e.path.dropFirst(git.root.count + 1)) + (e.isDirectory ? "/" : "")
    }

    private func showChanges(_ entry: RemoteEntry) {
        #if os(macOS)
        showRepository(file: entry.name)
        #else
        changes = entry
        #endif
    }

    /// The entry's changes against the last commit, by its path from the repository's root.
    private func diffSource(_ e: RemoteEntry, _ git: GitFolderStatus) -> GitDiffSource? {
        guard let change = change(e), e.path.hasPrefix(git.root + "/") else { return nil }
        return .working(root: git.root, file: GitFileChange(path: String(e.path.dropFirst(git.root.count + 1)), change: change))
    }

    /// The folder's entries, with files removed since the last commit among them.
    private var withRemoved: [RemoteEntry] {
        guard let git else { return entries }
        let base = path.hasSuffix("/") ? path : path + "/"
        let present = Set(entries.map(\.name))
        let removed = git.deleted.filter { !present.contains($0) }
            .map { RemoteEntry(name: $0, path: base + $0, isDirectory: false, size: 0, modified: nil) }
        guard !removed.isEmpty else { return entries }
        return (entries + removed).sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    private var visible: [RemoteEntry] {
        withRemoved.filter { e in
            (showHidden || !e.isHidden)
                && (query.isEmpty || e.name.localizedCaseInsensitiveContains(query))
        }
    }

    /// Lists the folder again every few seconds while the app is in front, so files an agent
    /// adds, changes or removes show without pulling to refresh. Quiet: a failed check keeps the list.
    private func follow() async {
        guard scenePhase == .active else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, !loading, error == nil else { continue }
            let listed = path
            guard let new = try? await RemoteFiles.list(listed, on: host), listed == path, !Task.isCancelled else { continue }
            let status = await GitStatus.folder(listed, on: host)
            guard listed == path, !Task.isCancelled else { continue }
            if new != entries { withAnimation(Motion.quick) { entries = new } }
            if status != git { git = status }
        }
    }

    /// Lists the folder again on a new connection, for when the old one stopped answering.
    private func reload() async {
        await RemoteFiles.reconnect(host)
        await load()
    }

    private func load() async {
        loading = true
        defer { loading = false }
        async let status = GitStatus.folder(path, on: host)
        do {
            entries = try await RemoteFiles.list(path, on: host)
            error = nil
            git = await status
        } catch {
            entries = []
            self.error = error.localizedDescription
        }
    }

    #if os(macOS)
    /// Opens the folder on this Mac in Finder; beeps when it isn't under a home folder
    /// shared to this Mac.
    private func openInFinder() {
        guard let url = LocalFolders.local(path, on: host, home: homePath) else {
            NSSound.beep()
            return
        }
        LocalFolders.openInFinder(url)
    }
    #endif

    private var homePath: String {
        let parts = startPath.split(separator: "/")
        if parts.count >= 2, ["Users", "home"].contains(parts[0]) { return "/\(parts[0])/\(parts[1])" }
        return "/"
    }

    #if os(macOS)
    private static let nameSize: CGFloat = 13
    private static let rowHeight: CGFloat = 30
    #else
    private static let nameSize: CGFloat = 15
    private static let rowHeight: CGFloat = 52
    #endif
}

#if os(iOS)
/// A row while picking files: a check circle before it, and folders dimmed since only files are shared.
private struct PickMark: ViewModifier {
    let shown: Bool
    let picked: Bool
    let pickable: Bool

    func body(content: Content) -> some View {
        HStack(spacing: Space.m) {
            if shown {
                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(picked ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                    .opacity(pickable ? 1 : 0)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
            content.opacity(shown && !pickable ? 0.4 : 1)
        }
        .accessibilityAddTraits(shown && picked ? .isSelected : [])
    }
}

/// A search field present only while searching; Cancel clears and hides it.
private struct FilterField: ViewModifier {
    @Binding var on: Bool
    @Binding var query: String

    func body(content: Content) -> some View {
        if on {
            content
                .searchable(text: $query,
                            isPresented: Binding(get: { on }, set: { if !$0 { on = false; query = "" } }),
                            placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
        } else {
            content
        }
    }
}
#endif
