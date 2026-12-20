import Foundation

/// What a file is by its extension: which pane shows it and how it's fetched. A 3MF
/// counts as a model, though it is also a zip.
enum FileKind {
    case markdown, text, image, video, pdf, model, scad, binary

    init(name: String) {
        let ext = (name as NSString).pathExtension.lowercased()
        if RemoteEntry.imageExtensions.contains(ext) { self = .image }
        else if RemoteEntry.videoExtensions.contains(ext) { self = .video }
        else if RemoteEntry.modelExtensions.contains(ext) { self = .model }
        else if ext == "scad" { self = .scad }
        else if ext == "pdf" { self = .pdf }
        else if RemoteEntry.binaryExtensions.contains(ext) { self = .binary }
        else if RemoteEntry.markdownExtensions.contains(ext) { self = .markdown }
        else { self = .text }
    }
}
