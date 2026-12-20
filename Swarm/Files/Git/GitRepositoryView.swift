import SwiftUI

/// A page in a repository's navigation: a file's diff, a commit, or a history (of a path, or all of it).
enum GitRoute: Hashable {
    case diff(GitDiffSource)
    case commit(GitCommit)
    case history(path: String?)
}

/// A repository at a glance: its worktrees, what's uncommitted, what the branch adds
/// to main, and the recent history.
struct GitRepositoryView: View {
    let host: Host
    let status: GitFolderStatus
    /// Browses a folder in the files panel, closing the sheet.
    var onOpenFolder: (String) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var worktrees: [GitWorktree] = []
    @State private var changes: [GitFileChange] = []
    @State private var base: String?
    @State private var branchChanges: (fork: String, files: [GitFileChange])?
    @State private var commits: [GitCommit] = []
    @State private var loaded = false

    private var root: String { status.root }
    private static let recent = 10

    var body: some View {
        Form {
            #if os(iOS)
            Section { header }
            #endif
            if worktrees.count > 1 {
                Section("Worktrees") {
                    ForEach(worktrees) { worktreeRow($0) }
                }
            }
            Section("Changes") {
                if loaded && changes.isEmpty {
                    Text("No changes").foregroundStyle(.secondary)
                }
                ForEach(changes) { file in
                    NavigationLink(value: GitRoute.diff(.working(root: root, file: file))) { GitFileRow(file: file) }
                }
            }
            if let base, let branchChanges, !branchChanges.files.isEmpty {
                Section("Compared to \(base)") {
                    ForEach(branchChanges.files) { file in
                        NavigationLink(value: GitRoute.diff(.branch(root: root, fork: branchChanges.fork, file: file))) { GitFileRow(file: file) }
                    }
                }
            }
            Section("History") {
                ForEach(commits.prefix(Self.recent)) { commit in
                    NavigationLink(value: GitRoute.commit(commit)) { GitCommitRow(commit: commit) }
                }
                if commits.count > Self.recent {
                    NavigationLink(value: GitRoute.history(path: nil)) {
                        Label("All Commits", systemImage: "clock.arrow.circlepath")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .canvasBackground()
        .overlay { if !loaded { Loading() } }
        #if os(iOS)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        #else
        .navigationTitle(status.branch)
        .navigationSubtitle(PathText.homeAbbreviated(root) + (status.isWorktree ? " · worktree" : ""))
        #endif
        .navigationDestination(for: GitRoute.self) { route in
            switch route {
            case .diff(let source): GitDiffPage(host: host, source: source)
            case .commit(let commit): GitCommitView(host: host, root: root, commit: commit)
            case .history(let path): GitHistoryView(host: host, root: root, path: path)
            }
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private var header: some View {
        HStack(spacing: Space.m) {
            Image(systemName: "arrow.triangle.branch")
                .font(.title2)
                .foregroundStyle(status.repoDirty ? Theme.attention : .secondary)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.s) {
                    Text(status.branch).font(.title3.weight(.semibold)).lineLimit(1)
                    if status.ahead > 0 { Text("↑\(status.ahead)").foregroundStyle(.secondary) }
                    if status.behind > 0 { Text("↓\(status.behind)").foregroundStyle(.secondary) }
                }
                HStack(spacing: Space.xs) {
                    PathText(root).copiesOnTap(root)
                    if status.isWorktree { Text("· worktree").fixedSize() }
                }
                .mono(12).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, Space.xs)
    }

    private func worktreeRow(_ w: GitWorktree) -> some View {
        let sessions = model.sessions.sessions.filter { $0.host == host.name && ($0.path == w.path || $0.path.hasPrefix(w.path + "/")) }
        return Button {
            dismiss()
            onOpenFolder(w.path)
        } label: {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    HStack(spacing: Space.s) {
                        Text(w.branch.isEmpty ? "detached" : w.branch).mono(13)
                            .foregroundStyle(w.dirty ? Theme.attention : .primary)
                        if w.ahead > 0 { Text("↑\(w.ahead)").mono(12).foregroundStyle(.secondary) }
                        if w.behind > 0 { Text("↓\(w.behind)").mono(12).foregroundStyle(.secondary) }
                        if w.path == root { Text("here").font(.caption).foregroundStyle(.tertiary) }
                    }
                    PathText(w.path).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: Space.s)
                if !sessions.isEmpty {
                    Label(sessions.map(\.name).joined(separator: ", "), systemImage: "terminal")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Group {
                Button("Open Folder", systemImage: "folder") { dismiss(); onOpenFolder(w.path) }
                Button("New Session Here", systemImage: "plus") { newSession(in: w.path) }
                Button("Copy Path", systemImage: "doc.on.doc") { Pasteboard.string = w.path }
            }
            .tint(.primary)
        }
    }

    private func newSession(in folder: String) {
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            model.newSessionPreset = NewSessionPreset(host: host.name, folder: folder)
            model.showNewSession = true
        }
    }

    private func load() async {
        async let w = GitStatus.worktrees(of: root, on: host)
        async let c = GitStatus.changes(in: root, on: host)
        async let l = GitStatus.log(in: root, count: Self.recent + 1, on: host)
        async let b = GitStatus.baseBranch(in: root, on: host)
        (worktrees, changes, commits, base) = (await w, await c, await l, await b)
        if let base, base != status.branch, !base.hasSuffix("/" + status.branch) {
            branchChanges = await GitStatus.changes(since: base, in: root, on: host)
        } else {
            branchChanges = nil
        }
        loaded = true
    }
}

/// One commit: its whole message, who made it and when, and every file's diff below.
struct GitCommitView: View {
    let host: Host
    let root: String
    let commit: GitCommit
    @State private var detail: GitCommitDetail?
    @State private var patch: GitPatch?
    @AppStorage(DefaultsKey.gitSplit) private var split = false
    @AppStorage(DefaultsKey.gitWrap) private var wrap = PatchLayout.wrapsByDefault
    @State private var width: CGFloat = 0
    @State private var unused = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.xl) {
                header
                if let patch {
                    if patch.files.isEmpty {
                        Text("No changes").foregroundStyle(.secondary)
                    }
                    ForEach(patch.files) { file in
                        PatchFileSection(file: file, layout: layout)
                    }
                } else {
                    Loading().frame(maxWidth: .infinity).padding(.top, Space.xl)
                }
            }
            .padding(Space.l)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .canvasBackground()
        .navigationTitle(commit.shortHash)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #else
        .navigationSubtitle(commit.subject)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                PatchOptionsMenu(split: $split, wrap: $wrap, wholeFile: $unused, canSplit: canSplit, showsWholeFile: false)
            }
        }
        .task(id: commit.id) {
            async let d = GitStatus.detail(of: commit.id, in: root, on: host)
            async let p = GitStatus.patch(of: commit.id, in: root, on: host)
            (detail, patch) = (await d, await p)
        }
    }

    private var canSplit: Bool { width >= PatchLayout.splitWidth }
    private var layout: PatchLayout { PatchLayout(split: split && canSplit, wrap: wrap) }

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(commit.subject)
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled).selectableTextTint()
            if let body = detail?.body, !body.isEmpty {
                Text(body)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled).selectableTextTint()
            }
            HStack(spacing: Space.s) {
                Avatar(name: commit.author)
                VStack(alignment: .leading, spacing: 1) {
                    Text(commit.author).font(.subheadline.weight(.medium))
                    Text("\(commit.date, format: .dateTime.day().month().year().hour().minute()) · \(commit.date, format: .relative(presentation: .named))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: Space.s)
                Text(commit.shortHash).mono(12).foregroundStyle(.secondary)
                    .padding(.horizontal, Space.s).padding(.vertical, Space.xxs)
                    .background(.fill.tertiary, in: Capsule())
                    .copiesOnTap(commit.id)
                    .help("Copy the full hash")
            }
            HStack(spacing: Space.s) {
                ForEach(commit.refs, id: \.self) { RefChip(ref: $0) }
                if commit.isMerge { Text("Merge").font(.caption).foregroundStyle(.secondary) }
                Spacer(minLength: 0)
                if let patch, !patch.files.isEmpty {
                    Text(patch.files.count == 1 ? "1 file" : "\(patch.files.count) files").font(.caption).foregroundStyle(.secondary)
                    PatchStats(added: patch.files.reduce(0) { $0 + $1.added }, removed: patch.files.reduce(0) { $0 + $1.removed })
                }
            }
        }
        .padding(.bottom, Space.s)
    }
}

/// A person's initial in a soft circle, colored from their name so each author keeps a color.
struct Avatar: View {
    let name: String
    var size: CGFloat = 28

    var body: some View {
        let tags = SessionTag.allCases
        let color = tags[name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) } % tags.count].color
        Text(name.first.map { String($0).uppercased() } ?? "?")
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.16), in: Circle())
    }
}

/// A branch or tag pointing at a commit: the current branch filled, others outlined.
struct RefChip: View {
    let ref: String

    var body: some View {
        let head = ref.hasPrefix("HEAD -> ")
        let name = head ? String(ref.dropFirst(8)) : ref
        let tag = name.hasPrefix("tag: ")
        Label(tag ? String(name.dropFirst(5)) : name, systemImage: tag ? "tag" : name.contains("/") ? "cloud" : "arrow.triangle.branch")
            .labelStyle(.titleAndIcon)
            .font(.caption.weight(head ? .semibold : .regular))
            .lineLimit(1)
            .padding(.horizontal, Space.s)
            .padding(.vertical, 2)
            .foregroundStyle(head ? AnyShapeStyle(Theme.onAccent) : AnyShapeStyle(.secondary))
            .background {
                if head { Capsule().fill(Theme.accent) } else { Capsule().strokeBorder(.separator) }
            }
    }
}

/// Every commit, or every commit touching a path, newest first, by day, searchable, a page at a time.
struct GitHistoryView: View {
    let host: Host
    let root: String
    /// A file or folder from the root; nil for the whole repository.
    var path: String?
    /// The selected commit, in a Mac window's middle column; nil to push pages instead.
    var selection: Binding<GitCommit?>? = nil
    @State private var commits: [GitCommit] = []
    @State private var query = ""
    @State private var loading = false
    @State private var reachedEnd = false

    private static let page = 100

    var body: some View {
        list
        .overlay {
            if !loading, commits.isEmpty {
                if query.isEmpty { EmptyState("No commits", symbol: "clock") } else { EmptyState.search(query) }
            }
        }
        .scrollContentBackground(.hidden)
        .canvasBackground()
        .searchable(text: $query, prompt: "Message, author or hash")
        .navigationTitle(path.map { ($0 as NSString).lastPathComponent } ?? "History")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #else
        .navigationSubtitle(path ?? PathText.homeAbbreviated(root))
        #endif
        .task(id: query) {
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            commits = []
            reachedEnd = false
            await more()
        }
        .refreshable { commits = []; reachedEnd = false; await more() }
    }

    /// On the Mac a stack, not a List: a List in the window's middle column kept every row at one line's height.
    @ViewBuilder private var list: some View {
        #if os(macOS)
        if let selection {
            PickStack {
                ForEach(days, id: \.day) { group in
                    PickStackHeader(group.title)
                    ForEach(group.commits) { commit in
                        GitCommitRow(commit: commit, showsRefs: true)
                            .pickStackRow(selection.wrappedValue == commit) { selection.wrappedValue = commit }
                            .onAppear { if commit.id == commits.last?.id { Task { await more() } } }
                    }
                }
                if loading { HStack { Spacer(); Loading(); Spacer() }.padding(Space.m) }
            }
        } else {
            List { rows(selecting: false) }
        }
        #else
        List { rows(selecting: selection != nil) }
        #endif
    }

    @ViewBuilder private func rows(selecting: Bool) -> some View {
        ForEach(days, id: \.day) { group in
            Section(group.title) {
                ForEach(group.commits) { commit in
                    Group {
                        if let selection {
                            GitCommitRow(commit: commit, showsRefs: true)
                                .pickableRow(selection.wrappedValue == commit) { selection.wrappedValue = commit }
                        } else {
                            NavigationLink(value: link(for: commit)) { GitCommitRow(commit: commit, showsRefs: true) }
                        }
                    }
                    .onAppear { if commit.id == commits.last?.id { Task { await more() } } }
                }
            }
        }
        if loading {
            HStack { Spacer(); Loading(); Spacer() }.listRowBackground(Color.clear)
        }
    }

    /// A file's history opens each commit's change to that file; otherwise the whole commit.
    func link(for commit: GitCommit) -> GitRoute {
        guard let path, !isFolder else { return .commit(commit) }
        return .diff(.commit(root: root, hash: commit.id, file: GitFileChange(path: path, change: GitChange(kind: .modified))))
    }

    private var isFolder: Bool { path?.hasSuffix("/") == true }

    private func more() async {
        guard !loading, !reachedEnd else { return }
        loading = true
        let found = await GitStatus.log(in: root, skip: commits.count, count: Self.page,
                                        path: path.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }, query: query, on: host)
        commits += found.filter { c in !commits.contains { $0.id == c.id } }
        reachedEnd = found.count < Self.page
        loading = false
    }

    private struct Day { let day: Date; let title: String; var commits: [GitCommit] }

    private var days: [Day] {
        let cal = Calendar.current
        var out: [Day] = []
        for c in commits {
            let day = cal.startOfDay(for: c.date)
            if out.last?.day == day { out[out.count - 1].commits.append(c); continue }
            let title = cal.isDateInToday(day) ? "Today" : cal.isDateInYesterday(day) ? "Yesterday"
                : day.formatted(.dateTime.weekday(.wide).day().month(.wide).year(cal.isDate(day, equalTo: .now, toGranularity: .year) ? .omitted : .defaultDigits))
            out.append(Day(day: day, title: title, commits: [c]))
        }
        return out
    }
}

struct GitFileRow: View {
    let file: GitFileChange

    var body: some View {
        HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(file.name).mono(13).lineLimit(1)
                    .strikethrough(file.change.kind == .deleted)
                    .foregroundStyle(file.change.color)
                if !file.folder.isEmpty {
                    PathText(file.folder).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            GitBadge(change: file.change)
        }
    }
}

struct GitCommitRow: View {
    let commit: GitCommit
    var showsRefs = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(commit.subject).lineLimit(3)
                Text("\(commit.author) · \(commit.date, format: .relative(presentation: .named))")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1)
                // Branches and tags on a row of their own, wrapping, so none gets cut to "…".
                if showsRefs, !commit.refs.isEmpty {
                    WrappingRow(spacing: Space.xs) {
                        ForEach(commit.refs.prefix(4), id: \.self) { RefChip(ref: $0).fixedSize() }
                    }
                    .padding(.top, Space.xxs)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text(commit.shortHash).mono(11).foregroundStyle(.tertiary)
        }
        .padding(.vertical, Space.s)
        .padding(.horizontal, Space.xs)
    }
}

/// The branch beside a folder's path: orange while anything is uncommitted, with
/// commits ahead of and behind its upstream, and a mark in a linked worktree. Opens the repository.
struct GitBranchChip: View {
    let status: GitFolderStatus
    var action: () -> Void

    var body: some View {
        Button(action: action) { GitBranchLabel(status: status, mono: true) }
            .buttonStyle(.borderless)
            .fixedSize()
            .help(status.isWorktree ? "\(status.branch), worktree" : status.branch)
            .accessibilityLabel(status.isWorktree ? "Worktree on \(status.branch)" : "Branch \(status.branch)")
    }
}

/// The branch as text: a mark, its name, and commits ahead of and behind its upstream.
/// Orange while anything is uncommitted. Plain in a window toolbar, where a button got glass.
struct GitBranchLabel: View {
    let status: GitFolderStatus
    var mono = false

    var body: some View {
        let label = HStack(spacing: Space.xs) {
            Image(systemName: status.isWorktree ? "square.on.square" : "arrow.triangle.branch")
                .imageScale(.small)
            Text(status.branch).lineLimit(1)
            if status.ahead > 0 { Text("↑\(status.ahead)") }
            if status.behind > 0 { Text("↓\(status.behind)") }
        }
        Group {
            if mono { label.mono(12) } else { label.font(.system(size: 12)) }
        }
        .foregroundStyle(status.repoDirty ? AnyShapeStyle(Theme.attention) : AnyShapeStyle(.secondary))
        .fixedSize()
        .help(status.isWorktree ? "\(status.branch), worktree" : status.branch)
    }
}
