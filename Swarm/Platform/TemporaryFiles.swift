import Foundation
#if os(macOS)
import CoreServices
#endif

/// Host files written locally, each in its own temporary folder under its own name,
/// for another app to open or for sharing.
enum TemporaryFiles {
    /// Document extensions that may be handed to another app; never archives or programs,
    /// since a zip can unpack an app.
    static let openableExtensions: Set<String> = [
        "3mf", "gcode", "bgcode", "stl", "obj", "ply", "step", "stp",
        "pdf", "png", "jpg", "jpeg", "gif", "heic", "webp",
        "txt", "md", "csv", "json",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "key", "pages", "numbers",
    ]

    static func canOpen(_ name: String) -> Bool {
        openableExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// Writes `data` as `named` in a fresh folder under `folder`, quarantined so Gatekeeper
    /// checks it, after clearing that folder's day-old files. Only the last path component is used.
    static func write(_ data: Data, named: String, folder: String) -> URL? {
        guard let url = place(named: named, folder: folder), (try? data.write(to: url)) != nil else { return nil }
        #if os(macOS)
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineAgentNameKey as String: "Swarm",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
        ]
        var marked = url
        try? marked.setResourceValues(values)
        #endif
        return url
    }

    /// Where a file named `named` goes in a fresh folder under `folder`, for a file written
    /// another way, such as a video downloaded straight to disk. Clears the folder's day-old files.
    static func place(named: String, folder: String) -> URL? {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(folder, isDirectory: true)
        clean(root)
        var name = (named as NSString).lastPathComponent
        if name.isEmpty || name == "." || name == ".." || name == "/" { name = "file" }
        let dir = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return nil }
        return dir.appendingPathComponent(name)
    }

    /// Removes a file `place` gave, with its folder.
    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    private static func clean(_ root: URL) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date.now.addingTimeInterval(-86_400)
        for item in items {
            let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if modified < cutoff { try? fm.removeItem(at: item) }
        }
    }
}
