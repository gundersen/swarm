import AppKit
import UniformTypeIdentifiers

/// Images dropped on a conversation: image files from Finder, images from another app, and the
/// floating thumbnail after a screenshot, which only promises its file. A promised file arrives
/// later, so `receive` reports how many are still on their way.
@MainActor
enum MacImageDrop {
    static let promiseTypes = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    /// What the conversation's drop target registers for.
    static let types = [UTType.image.identifier, UTType.fileURL.identifier] + NSFilePromiseReceiver.readableDraggedTypes

    static func hasPromises(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil)
    }

    /// The drag holds at least one image: a promised one, an image file, or image data.
    static func accepts(_ pasteboard: NSPasteboard) -> Bool {
        if promises(on: pasteboard).contains(where: promisesImage) { return true }
        if fileURLs(on: pasteboard).contains(where: isImageFile) { return true }
        return Pasteboard.image(in: pasteboard) != nil
    }

    /// Reads the drag's images: those already there at once through `image`, promised ones as they
    /// arrive. `pending` is told +1 when a promise starts and -1 when it's done; `failure` once
    /// for each image that couldn't be read. Other files and text are left alone. False when the
    /// drag held no image.
    @discardableResult
    static func receive(_ pasteboard: NSPasteboard, pending: @escaping (Int) -> Void,
                        image: @escaping (PastedImage) -> Void, failure: @escaping () -> Void) -> Bool {
        guard accepts(pasteboard) else { return false }
        // Each item on its own board, so a promise item, whose types say nothing readable, doesn't
        // stop the image files beside it from being read.
        for item in pasteboard.pasteboardItems ?? [] {
            // A promise must be read from the original board: its link to the source app belongs to it.
            if item.types.contains(where: promiseTypes.contains) { continue }
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            board.writeObjects([copy])
            let urls = fileURLs(on: board)
            if urls.isEmpty {
                guard Pasteboard.image(in: board) != nil else { continue }
                if let decoded = ComposerDrop.read(board).images.first { image(decoded) } else { failure() }
            } else {
                for url in urls where isImageFile(url) {
                    if let decoded = decode(url) { image(decoded) } else { failure() }
                }
            }
        }
        receivePromises(promises(on: pasteboard).filter(promisesImage), pending: pending, image: image, failure: failure)
        return true
    }

    /// Asks each source to write its promised file into a folder of our own, then reads it.
    static func receivePromises(_ promises: [NSFilePromiseReceiver], pending: @escaping (Int) -> Void,
                                image: @escaping (PastedImage) -> Void, failure: @escaping () -> Void) {
        guard !promises.isEmpty else { return }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Swarm-Drop-\(UUID().uuidString)", isDirectory: true)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { failure(); return }
        for promise in promises {
            let receipt = Receipt(pending: pending)
            // Kept until done: the receiver must outlive the transfer.
            receipt.receiver = promise
            pending(1)
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: .main) { url, error in
                // AppKit calls this on the queue given, the main one.
                MainActor.assumeIsolated {
                    if error == nil, let decoded = decode(url) { image(decoded) } else { failure() }
                    try? FileManager.default.removeItem(at: url)
                    receipt.completed += 1
                    if receipt.completed >= receipt.expected { receipt.finish() }
                }
            }
            // Read after the call: the file names may only be known once receiving has begun.
            receipt.expected = max(promise.fileNames.count, 1)
        }
        // The folder stays, empty, in the temporary folder: removing it while another promised
        // file is still being written there would fail that transfer.
    }

    /// The file's image, read as the composer reads a dropped file, if its bytes are an image.
    static func decode(_ url: URL) -> PastedImage? {
        guard let image = ComposerDrop.image(at: url), image.preview != nil else { return nil }
        return image
    }

    private static func promises(on pasteboard: NSPasteboard) -> [NSFilePromiseReceiver] {
        pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver] ?? []
    }

    private static func promisesImage(_ promise: NSFilePromiseReceiver) -> Bool {
        promise.fileTypes.contains { UTType($0)?.conforms(to: .image) == true }
    }

    private static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    private static func isImageFile(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }

    private final class Receipt {
        var receiver: NSFilePromiseReceiver?
        var expected = 1
        var completed = 0
        private var finished = false
        private let pending: (Int) -> Void
        init(pending: @escaping (Int) -> Void) { self.pending = pending }

        func finish() {
            guard !finished else { return }
            finished = true
            pending(-1)
            receiver = nil
        }
    }
}
