import Foundation

struct RemoteEntry: Identifiable, Hashable {
    var id: String { path }
    var name: String
    var path: String
    var isDirectory: Bool
    var size: UInt64
    var modified: Date?

    var kind: FileKind { FileKind(name: name) }

    var isMarkdown: Bool { kind == .markdown }

    var isImage: Bool { kind == .image }

    static let markdownExtensions: Set<String> = ["md", "markdown", "mdx", "mdown"]

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "webp", "tiff", "bmp"]

    /// Videos the system player plays. MKV, AVI and WebM it can't, so those stay files to share.
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    /// A photo or video, which can go to the Photos library.
    var isMedia: Bool { kind == .image || kind == .video }

    /// Files that aren't text, listed but not opened. Includes slicer projects and
    /// printer files.
    static let binaryExtensions: Set<String> = [
        "zip", "gz", "tgz", "bz2", "xz", "zst", "7z", "rar", "tar", "dmg", "pkg", "iso",
        "mkv", "avi", "webm", "mp3", "m4a", "wav", "aac", "flac", "ogg", "opus", "caf",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "key", "pages", "numbers",
        "o", "a", "so", "dylib", "bin", "exe", "dll", "class", "jar", "wasm", "pyc",
        "pt", "pth", "ckpt", "safetensors", "onnx", "gguf", "npy", "npz", "pkl", "h5", "mlmodel", "mlpackage", "tflite",
        "ttf", "otf", "woff", "woff2", "ico", "icns", "psd", "sketch", "fig",
        "sqlite", "sqlite3", "db", "parquet", "arrow", "feather",
        "3mf", "gcode", "bgcode",
    ]

    var isModel: Bool { kind == .model }

    static let modelExtensions: Set<String> = ["stl", "obj", "ply", "usdz", "usd", "3mf"]

    /// An OpenSCAD design, which becomes a model once the host renders it.
    var isSCAD: Bool { kind == .scad }

    var canOpen: Bool {
        !isDirectory && kind != .binary
    }

    var isPDF: Bool { kind == .pdf }

    var isHidden: Bool { name.hasPrefix(".") }
}

/// A file's modification time and size on the host.
struct FileStamp: Equatable {
    var modified: Date?
    var size: UInt64?

    /// Changed: modified later, or the same second at another size, since SFTP counts
    /// modification times in whole seconds.
    func differs(from known: FileStamp) -> Bool {
        if let now = modified, let then = known.modified, now.timeIntervalSince(then) > 0.5 { return true }
        if let now = size, let then = known.size, now != then { return true }
        return false
    }
}
