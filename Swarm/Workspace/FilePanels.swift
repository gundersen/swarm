import SwiftUI
import Observation
import os

/// Each session's files panel: its open folders and files, and a note when a link led nowhere.
@MainActor
@Observable
final class FilePanels {
    /// Each session's open files as a navigation stack; the first file is the root.
    var docStacks: [String: [RemoteDocument]] = [:] { didSet { save() } }
    /// The start folder of each session whose panel opens on the browser.
    var browserRoots: [String: String] = [:] { didSet { save() } }
    /// Folders opened past the start one; they precede any file in the stack.
    var folderStacks: [String: [String]] = [:] { didSet { save() } }
    /// A short note at the top of a session's panel; `FileInspector` clears it after 3s.
    var panelNotice: [String: String] = [:]

    /// Opens the panel on a folder in the browser, in place of the files open over it.
    func browseFiles(for id: String, from path: String) {
        withAnimation(Motion.gentle) {
            docStacks[id] = nil
            browserRoots[id] = path
            folderStacks[id] = nil
        }
    }

    /// Shows a folder in a session's panel, in place of whatever it showed.
    func go(to folder: String, for id: String) {
        withAnimation(Motion.gentle) {
            docStacks[id] = nil
            if browserRoots[id] == nil {
                browserRoots[id] = folder
                folderStacks[id] = nil
            } else {
                folderStacks[id] = folder == browserRoots[id] ? nil : [folder]
            }
        }
    }

    /// The enclosing folder of a file path on the host.
    nonisolated static func parentFolder(of path: String) -> String {
        let clean = (path as NSString).standardizingPath
        let dir = (clean as NSString).deletingLastPathComponent
        return dir.isEmpty ? "/" : dir
    }

    /// True when popping the current file already lands on `path`'s enclosing folder.
    func backLeadsToParent(of path: String, for id: String) -> Bool {
        guard let docs = docStacks[id], docs.count == 1,
              let start = browserRoots[id] else { return false }
        let currentFolder = folderStacks[id]?.last ?? start
        return currentFolder == Self.parentFolder(of: path)
    }

    /// Navigates `id`'s files panel to the enclosing folder of `path`, keeping the browsing
    /// trail intact when that folder is already at the top of the folder stack.
    func openParentFolder(of path: String, for id: String) {
        let parent = Self.parentFolder(of: path)
        withAnimation(Motion.gentle) {
            docStacks[id] = nil
            guard let start = browserRoots[id] else {
                browserRoots[id] = parent
                folderStacks[id] = nil
                return
            }
            if start == parent {
                folderStacks[id] = nil
            } else if folderStacks[id]?.last == parent {
                // Keep existing folderStacks so Back still walks up the browsing trail.
            } else {
                folderStacks[id] = [parent]
            }
        }
    }

    var topDocuments: [String: RemoteDocument] { docStacks.compactMapValues(\.last) }

    func isOpen(_ id: String) -> Bool {
        topDocuments[id] != nil || browserRoots[id] != nil
    }

    func open(file path: String, for terminalID: String, host: Host) {
        if let doc = topDocuments[terminalID], doc.path == path, doc.host == host { return }
        withAnimation(Motion.gentle) {
            docStacks[terminalID, default: []].append(RemoteDocument.shared(host: host, path: path))
        }
    }

    /// Opens a file as if browsed to: its folder in the browser and the file over it, so the
    /// panel has its usual pages and Back leads to the folder.
    func reveal(file path: String, for id: String, host: Host) {
        withAnimation(Motion.gentle) {
            browserRoots[id] = (path as NSString).deletingLastPathComponent
            folderStacks[id] = nil
            docStacks[id] = [RemoteDocument.shared(host: host, path: path)]
        }
    }

    /// Follows a relative link in a markdown file to another file on the same host. `link` is a
    /// decoded path with no fragment, so a `#` in it is part of a file name.
    func follow(link clean: String, from doc: RemoteDocument, for terminalID: String) {
        guard !clean.isEmpty else { return }
        let dir = (doc.path as NSString).deletingLastPathComponent
        let target = clean.hasPrefix("/") ? clean : (dir as NSString).appendingPathComponent(clean)
        open(file: (target as NSString).standardizingPath, for: terminalID, host: doc.host)
    }

    /// Opens a path from an agent's message, resolving relative paths against `folders` in turn.
    /// A missing path shows a notice and the nearest existing folder. With `reveal`, a file opens
    /// over its folder in place of what the panel showed.
    func openLink(_ path: String, from folders: [String], for session: TmuxSession, host: Host, reveal: Bool = false) async {
        let fallback = path.hasPrefix("/") || path.hasPrefix("~")
            ? path : ((folders.first ?? session.path) as NSString).appendingPathComponent(path)
        let found = await RemoteFiles.resolve(path, from: folders, on: host)
        let outcome = found.map { $0.isDirectory ? "a folder" : "a file" } ?? "not found"
        Logger.files.notice("open in \(session.id, privacy: .public): \(outcome, privacy: .public)")
        if let found, found.isDirectory {
            browseFiles(for: session.id, from: found.path)
        } else if let found, reveal {
            self.reveal(file: found.path, for: session.id, host: host)
        } else if let found {
            open(file: found.path, for: session.id, host: host)
        } else {
            let dir = await RemoteFiles.nearestFolder(of: fallback, on: host) ?? folders.first ?? session.path
            browseFiles(for: session.id, from: dir)
            panelNotice[session.id] = "Couldn't find \((path as NSString).lastPathComponent)"
        }
    }

    // MARK: - Kept across launches

    /// One session's panel as saved: its folders and files by path.
    private struct Saved: Codable {
        var root: String?
        var folders: [String]?
        var files: [String]?
    }

    private var restoring = false

    /// Reopens each session's panel as the Mac app left it. Files are opened on the host
    /// their session runs on, found by `host`.
    func restore(host: (String) -> Host?) {
        #if os(macOS)
        guard let data = UserDefaults.standard.data(forKey: DefaultsKey.filePanels),
              let saved = try? JSONDecoder().decode([String: Saved].self, from: data) else { return }
        restoring = true
        defer { restoring = false }
        for (id, panel) in saved {
            if let root = panel.root { browserRoots[id] = root }
            if let folders = panel.folders, !folders.isEmpty { folderStacks[id] = folders }
            if let files = panel.files, !files.isEmpty, let h = host(TmuxSession.host(ofID: id)) {
                docStacks[id] = files.map { RemoteDocument.shared(host: h, path: $0) }
            }
        }
        #endif
    }

    private func save() {
        #if os(macOS)
        guard !restoring else { return }
        let ids = Set(browserRoots.keys).union(folderStacks.keys).union(docStacks.keys)
        var saved: [String: Saved] = [:]
        for id in ids {
            let panel = Saved(root: browserRoots[id], folders: folderStacks[id], files: docStacks[id]?.map(\.path))
            if panel.root != nil || panel.files?.isEmpty == false { saved[id] = panel }
        }
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: DefaultsKey.filePanels) }
        #endif
    }

    func closeFilesPanel(for terminalID: String) {
        withAnimation(Motion.gentle) {
            docStacks[terminalID] = nil
            browserRoots[terminalID] = nil
            folderStacks[terminalID] = nil
        }
    }

    /// Drops everything kept for a session that's gone.
    func discardState(for id: String) {
        closeFilesPanel(for: id)
        panelNotice[id] = nil
    }
}
