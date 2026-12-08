import AppKit
import SwiftUI

// Checks that a session's pending attachments survive switching to another session and back,
// and that sending or closing the session clears them. Build with the real store and model:
//   swiftc -swift-version 6 -parse-as-library tests/mac/ComposerAttachmentChecks.swift \
//     Swarm/Conversation/Composer/ComposerAttachmentStore.swift \
//     Swarm/Conversation/Composer/ComposerAttachments.swift \
//     Swarm/Attachments/PastedImage.swift Swarm/Platform/Pasteboard.swift

typealias PlatformImage = NSImage

// Stand-ins for the app types ComposerAttachments.swift names.
struct Host: Sendable { let name: String }
enum RemoteFiles {
    nonisolated(unsafe) static var fails = false
    static func upload(_ data: Data, ext: String, on host: Host) async throws -> String {
        if fails { throw CocoaError(.fileWriteUnknown) }
        return "/tmp/swarm-\(UUID().uuidString).\(ext)"
    }
}
enum RemoteImageLoader { static func remember(_ data: Data, at path: String, on host: Host) {} }
enum Space { static let s: CGFloat = 8; static let sm: CGFloat = 12 }
enum Radius { static let thumbnail: CGFloat = 8 }
enum ChatStyle {
    static func font(_ size: CGFloat, weight: Font.Weight) -> Font { .system(size: size, weight: weight) }
    static func size(_ value: CGFloat) -> CGFloat { value }
}
enum Theme { static let fill = Color.gray; static let backdrop = Color.black; static let onBackdrop = Color.white }
extension RoundedRectangle { static func rounded(_ radius: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: radius) } }
extension Image { init(platformImage: NSImage) { self.init(nsImage: platformImage) } }

@main struct ComposerAttachmentChecks {
    @MainActor static func main() async {
        func check(_ ok: Bool, _ what: String) {
            if !ok { print("FAILED: \(what)"); exit(1) }
        }
        let store = ComposerAttachmentStore()
        let host = Host(name: "mac")
        let image = PastedImage(data: Data([0x89, 0x50, 0x4E, 0x47]), ext: "png", preview: nil)

        // A screenshot pasted into session A, uploaded.
        let a = store.attachments(for: "a")
        let item = a.insert(image)
        check(await a.upload(item, to: host), "upload")
        check(a.uploadedPaths.count == 1, "uploaded path recorded")

        // Switch to B: its composer starts empty and doesn't see A's image.
        let b = store.attachments(for: "b")
        check(b.isEmpty, "another session starts empty")
        check(b !== a, "sessions have their own attachments")

        // Back to A: a new composer gets the same attachments, image and upload intact.
        let aAgain = store.attachments(for: "a")
        check(aAgain === a, "switching back returns the same attachments")
        check(aAgain.items.map(\.id) == [item.id] && aAgain.uploadedPaths.count == 1, "image survives the switch")

        // An upload still running when you switch away lands in the kept attachments.
        let slow = aAgain.insert(image)
        _ = store.attachments(for: "b")
        check(await a.upload(slow, to: host), "upload after switching away")
        check(store.attachments(for: "a").uploadedPaths.count == 2, "upload finished while away is kept")

        // Sending takes them out; the next composer for A starts empty.
        let sent = store.attachments(for: "a").takeUploaded()
        check(sent.count == 2, "send takes both images")
        check(store.attachments(for: "a").isEmpty, "sending clears the session's attachments")

        // A failed send puts them back, and they survive a switch too.
        store.attachments(for: "a").putBack(sent)
        _ = store.attachments(for: "b")
        check(store.attachments(for: "a").items.count == 2, "images put back after a failed send survive a switch")

        // Closing the session drops its entry; a new session by that name starts empty.
        store.discard("a")
        check(!store.sessionIDs.contains("a"), "closing drops the session's attachments")
        check(store.attachments(for: "a").isEmpty && store.attachments(for: "a") !== a, "a new session by the same name starts clean")

        // A failed upload stays, marked failed, and isn't sent.
        RemoteFiles.fails = true
        let c = store.attachments(for: "c")
        let bad = c.insert(image)
        check(await !c.upload(bad, to: host), "failed upload reports false")
        check(c.takeUploaded().isEmpty && c.items.first?.failed == true, "failed upload is kept and not sent")

        print("Composer attachment checks passed: survive a switch away and back, uploads finished while away, cleared on send, put back on a failed send, dropped on close")
    }
}
