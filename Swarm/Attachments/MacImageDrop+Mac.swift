import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension EnvironmentValues {
    @Entry var imageDropHandler: ((NSPasteboard) -> Bool)? = nil
}

/// Receives the file before reading its bytes: the screenshot thumbnail may only promise a file.
@MainActor
enum MacImageDrop {
    static let promiseTypes = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    static let types = [UTType.image.identifier, UTType.fileURL.identifier] + NSFilePromiseReceiver.readableDraggedTypes

    static func hasPromises(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil)
    }

    static func accepts(_ pasteboard: NSPasteboard) -> Bool {
        if let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
           promises.contains(where: { $0.fileTypes.contains { UTType($0)?.conforms(to: .image) == true } }) { return true }
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if urls.contains(where: { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }) { return true }
        return pasteboard.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    static func image(at url: URL) -> PastedImage? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return image(data: data, ext: url.pathExtension)
    }

    static func image(data: Data, ext: String) -> PastedImage? {
        guard let preview = NSImage(data: data), let bitmap = NSBitmapImageRep(data: data) else { return nil }
        let type = UTType(filenameExtension: ext)
        if let type, [.png, .jpeg, .gif, .webP, .heic].contains(where: type.conforms(to:)) {
            return PastedImage(data: data, ext: type.preferredFilenameExtension ?? ext, preview: preview)
        }
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return nil }
        return PastedImage(data: png, ext: "png", preview: preview)
    }

    @discardableResult
    static func receive(_ pasteboard: NSPasteboard, pending: @escaping (Int) -> Void,
                        image: @escaping (PastedImage) -> Void, failure: @escaping () -> Void) -> Bool {
        guard accepts(pasteboard) else { return false }
        // Read each item separately so a promised image doesn't hide unrelated image files.
        for item in pasteboard.pasteboardItems ?? [] {
            // Promise receivers must read the original board: their source connection belongs to it.
            if item.types.contains(where: promiseTypes.contains) { continue }
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            board.writeObjects([copy])
            let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            if !urls.isEmpty {
                for url in urls where UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
                    if let decoded = Self.image(at: url) { image(decoded) } else { failure() }
                }
            } else if board.canReadObject(forClasses: [NSImage.self], options: nil) {
                if let bytes = Pasteboard.image(in: board), let decoded = Self.image(data: bytes.data, ext: bytes.ext) {
                    image(decoded)
                } else { failure() }
            }
        }
        let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver] ?? []
        receivePromises(promises, pending: pending, image: image, failure: failure)
        return true
    }

    static func receivePromises(_ promises: [NSFilePromiseReceiver], pending: @escaping (Int) -> Void,
                                image: @escaping (PastedImage) -> Void, failure: @escaping () -> Void) {
        guard !promises.isEmpty else { return }
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("Swarm-Drop-\(UUID().uuidString)", isDirectory: true)
        do { try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true) }
        catch { failure(); return }
        for promise in promises {
            let receipt = Receipt(pending: pending, image: image, failure: failure)
            receipt.receiver = promise
            pending(1)
            promise.receivePromisedFiles(atDestination: destination, options: [:], operationQueue: .main) { url, error in
                // AppKit calls this on the supplied main queue, within coordinated file access.
                MainActor.assumeIsolated {
                    if error != nil { receipt.failure() }
                    else {
                        if let decoded = Self.image(at: url) { receipt.image(decoded) } else { receipt.failure() }
                        try? FileManager.default.removeItem(at: url)
                    }
                    receipt.completed += 1
                    if receipt.completed >= receipt.expected, !receipt.finished {
                        receipt.finished = true
                        receipt.pending(-1)
                        receipt.receiver = nil
                    }
                }
            }
            receipt.expected = max(promise.fileNames.count, 1)
        }
        // Empty receipt directories stay in the system temporary folder; removing one while
        // another promised file is being written would make that transfer fail.
    }

    private final class Receipt {
        var receiver: NSFilePromiseReceiver?
        var expected = 1
        var completed = 0
        var finished = false
        let pending: (Int) -> Void
        let image: (PastedImage) -> Void
        let failure: () -> Void
        init(pending: @escaping (Int) -> Void, image: @escaping (PastedImage) -> Void, failure: @escaping () -> Void) {
            self.pending = pending; self.image = image; self.failure = failure
        }
    }
}

