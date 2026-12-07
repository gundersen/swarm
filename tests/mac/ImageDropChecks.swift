import AppKit
import UniformTypeIdentifiers

typealias PlatformImage = NSImage

final class ScreenshotReceiver: NSFilePromiseReceiver, @unchecked Sendable {
    let bytes: Data
    let fails: Bool
    init(_ bytes: Data, fails: Bool = false) { self.bytes = bytes; self.fails = fails; super.init() }
    required init?(pasteboardPropertyList: Any, ofType: NSPasteboard.PasteboardType) { return nil }
    override var fileNames: [String] { ["Screenshot.png"] }
    override func receivePromisedFiles(atDestination destination: URL, options: [AnyHashable: Any] = [:], operationQueue: OperationQueue, reader: @escaping (URL, (any Error)?) -> Void) {
        let url = destination.appendingPathComponent("Screenshot.png")
        nonisolated(unsafe) let callback = reader
        let bytes = bytes, fails = fails
        operationQueue.addOperation {
            if fails { callback(url, NSError(domain: "SyntheticDrop", code: 1)); return }
            do { try bytes.write(to: url); callback(url, nil) } catch { callback(url, error) }
        }
    }
}

@main
struct ImageDropChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png = bitmap.representation(using: .png, properties: [:])!
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var images: [PastedImage] = []
        var failures = 0
        var pending = 0
        func receive() -> Bool {
            MacImageDrop.receive(board, pending: { pending += $0 }, image: { images.append($0) }, failure: { failures += 1 })
        }
        board.setData(png, forType: .png)
        precondition(receive() && images.count == 1 && images[0].data == png)
        precondition(pending == 0 && failures == 0)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("screen shot.png")
        let second = directory.appendingPathComponent("second.png")
        let text = directory.appendingPathComponent("note.txt")
        try png.write(to: first); try png.write(to: second); try Data("note".utf8).write(to: text)
        board.clearContents(); board.writeObjects([first as NSURL, second as NSURL, text as NSURL])
        images = []
        precondition(receive() && images.count == 2 && failures == 0)
        // The source may disappear as soon as the drop finishes; attachments own their bytes.
        try FileManager.default.removeItem(at: first)
        precondition(images[0].data == png)

        board.clearContents(); board.writeObjects([text as NSURL])
        precondition(!receive())
        let rawImage = NSPasteboardItem()
        rawImage.setData(png, forType: .png)
        board.clearContents(); board.writeObjects([text as NSURL, rawImage])
        images = []
        precondition(receive() && images.count == 1 && failures == 0)
        board.clearContents(); board.setString("plain text", forType: .string)
        precondition(!receive())
        board.clearContents(); board.setData(Data("broken".utf8), forType: .png)
        precondition(MacImageDrop.image(data: Data("broken".utf8), ext: "png") == nil)
        let tiff = bitmap.tiffRepresentation!
        precondition(MacImageDrop.image(data: tiff, ext: "tiff")?.ext == "png")
        images = []
        MacImageDrop.receivePromises([ScreenshotReceiver(png)], pending: { pending += $0 }, image: { images.append($0) }, failure: { failures += 1 })
        precondition(pending == 1 && images.isEmpty)
        let deadline = Date.now.addingTimeInterval(3)
        while pending > 0 && Date.now < deadline { RunLoop.main.run(until: Date.now.addingTimeInterval(0.01)) }
        precondition(pending == 0 && images.count == 1 && images[0].data == png && failures == 0)
        MacImageDrop.receivePromises([ScreenshotReceiver(png, fails: true)], pending: { pending += $0 }, image: { images.append($0) }, failure: { failures += 1 })
        while pending > 0 && Date.now < deadline { RunLoop.main.run(until: Date.now.addingTimeInterval(0.01)) }
        precondition(pending == 0 && images.count == 1 && failures == 1)
        print("Asynchronous file promise checks passed: success and failure")
        print("Image drop checks passed: raw PNG, multiple files, owned bytes, non-images, malformed data, TIFF conversion")
    }
}
