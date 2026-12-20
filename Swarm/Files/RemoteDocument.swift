import SwiftUI
import Observation

/// An open file: the text being edited, what's on disk, and whether they differ.
@MainActor
@Observable
final class RemoteDocument: Identifiable {
    let id = UUID()
    let host: Host
    let path: String
    var text: String = ""
    private(set) var savedText: String = ""
    /// The bytes of a non-text file.
    private(set) var data: Data?
    /// `data` decoded once, since views read it on every render.
    @ObservationIgnored private var decodedImage: PlatformImage??
    var image: PlatformImage? {
        if let decodedImage { return decodedImage }
        let image = data.flatMap(PlatformImage.init(data:))
        if data != nil { decodedImage = .some(image) }
        return image
    }
    private(set) var loading = true
    private(set) var saving = false
    var error: String?
    /// The file changed on the host since it was opened.
    var conflict = false
    private var diskModified: Date?
    /// The file's size on the host as last read or written: a write within the same second as
    /// the last keeps its modification time, but rarely its size.
    private var diskSize: UInt64?
    /// Counts the times the host's version came in, for views that build from it, such as a model.
    private(set) var version = 0
    /// A host version that clashed with unsaved edits, so it isn't merged again on every check.
    private var clashed: Date?

    var name: String { (path as NSString).lastPathComponent }
    var isDirty: Bool { text != savedText }
    let kind: FileKind
    var isMarkdown: Bool { kind == .markdown }

    var isHTML: Bool { ["html", "htm"].contains((name as NSString).pathExtension.lowercased()) }

    /// Shown rendered, with the source a toggle away.
    var rendersPreview: Bool { isMarkdown || isHTML }
    var isImage: Bool { kind == .image }
    var isPDF: Bool { kind == .pdf }
    var isModel: Bool { kind == .model }
    var isSCAD: Bool { kind == .scad }
    /// Neither text nor drawable: fetched as bytes to open in another app or share.
    var isBinary: Bool { kind == .binary }

    /// The open copy of a file, so every pane and window showing it shares its edits.
    static func shared(host: Host, path: String) -> RemoteDocument {
        let key = host.name + ":" + (path as NSString).standardizingPath
        if let doc = open[key]?.doc { return doc }
        open = open.filter { $0.value.doc != nil }
        let doc = RemoteDocument(host: host, path: path)
        open[key] = Weak(doc: doc)
        return doc
    }

    private struct Weak { weak var doc: RemoteDocument? }
    private static var open: [String: Weak] = [:]

    private init(host: Host, path: String) {
        self.host = host
        self.path = path
        kind = FileKind(name: (path as NSString).lastPathComponent)
    }

    /// Notes the file's state on the host without reading it, for a file a view reads in its
    /// own way, such as a 3MF unzipped on the host, so `refresh` can tell when it changes.
    func watch() async {
        guard let stamp = try? await RemoteFiles.stamp(path, on: host) else { return }
        diskModified = stamp.modified
        diskSize = stamp.size
        loading = false
    }

    /// Reloads the file from the host, bumping `version` even when its own bytes are unchanged
    /// so views that load linked resources (HTML pages, 3MF models, videos) refresh too.
    func reload() async {
        if kind == .video || (name as NSString).pathExtension.lowercased() == "3mf" {
            await watch()
            version += 1
            return
        }
        await load()
    }

    func load() async {
        loading = true
        defer { loading = false }
        do {
            if isImage || isPDF || isModel || isBinary {
                let bytes = try await RemoteFiles.readData(path, on: host)
                data = bytes
                diskModified = try? await RemoteFiles.modified(path, on: host)
                diskSize = UInt64(bytes.count)
                decodedImage = nil
                error = nil
                version += 1
                return
            }
            let (contents, mod) = try await RemoteFiles.read(path, on: host)
            text = contents
            savedText = contents
            diskModified = mod
            diskSize = UInt64(contents.utf8.count)
            error = nil
            conflict = false
            version += 1
        } catch {
            self.error = RemoteFiles.describe(error, path: path, host: host)
        }
    }

    /// Saves, unless the file changed on the host; then sets `conflict`, and `force`
    /// overwrites.
    func save(force: Bool = false) async {
        guard isDirty || force else { return }
        saving = true
        defer { saving = false }
        do {
            if !force, let known = diskModified,
               let current = try await RemoteFiles.modified(path, on: host),
               current.timeIntervalSince(known) > 0.5 {
                conflict = true
                return
            }
            let snapshot = text
            diskModified = try await RemoteFiles.write(snapshot, to: path, on: host)
            diskSize = UInt64(snapshot.utf8.count)
            savedText = snapshot
            conflict = false
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Picks up a change made on the host. Unsaved edits stay: the host's changes are merged
    /// in line by line, unless both changed the same lines; then saving asks which to keep.
    func refresh() async {
        guard !loading, !saving, let known = diskModified,
              let stamp = try? await RemoteFiles.stamp(path, on: host), let current = stamp.modified,
              stamp.differs(from: FileStamp(modified: known, size: diskSize)), current != clashed else { return }
        if kind != .markdown, kind != .text, kind != .scad {
            // Read by its view in its own way: noted, and the view reads it again.
            guard data != nil else {
                diskModified = current
                diskSize = stamp.size
                version += 1
                return
            }
            guard let new = try? await RemoteFiles.readData(path, on: host), diskModified == known else { return }
            data = new
            decodedImage = nil
            diskModified = current
            diskSize = UInt64(new.count)
            version += 1
            return
        }
        guard let (theirs, modified) = try? await RemoteFiles.read(path, on: host),
              !saving, diskModified == known else { return }
        diskSize = UInt64(theirs.utf8.count)
        guard theirs != savedText else {
            diskModified = modified
            return
        }
        guard let merged = TextMerge.merge(base: savedText, ours: text, theirs: theirs) else {
            clashed = current
            return
        }
        text = merged
        savedText = theirs
        diskModified = modified
        clashed = nil
        version += 1
    }
}

extension RemoteDocument: @MainActor Hashable {
    static func == (a: RemoteDocument, b: RemoteDocument) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension View {
    /// Checks the host for a newer version every 2s while the app is active. The task restarts
    /// on scene phase changes, which the loop can't observe.
    func reloadsFromHost(_ doc: RemoteDocument) -> some View {
        modifier(ReloadsFromHost(doc: doc))
    }
}

private struct ReloadsFromHost: ViewModifier {
    let doc: RemoteDocument
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .background {
                Button("Reload") { Task { await doc.reload() } }
                    .keyboardShortcut("r", modifiers: .command)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
            .task(id: "\(doc.id) \(scenePhase)") {
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    await doc.refresh()
                }
            }
    }
}
