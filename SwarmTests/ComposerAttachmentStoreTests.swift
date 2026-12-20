import Foundation
import Testing
@testable import Swarm

/// A session's images not yet sent survive switching to another session and back, and go when
/// they're sent or the session ends.
@MainActor
struct ComposerAttachmentStoreTests {
    private let image = PastedImage(data: Data([0x89, 0x50, 0x4E, 0x47]), ext: "png", preview: nil)

    @Test func imagesSurviveSwitchingAwayAndBack() {
        let store = ComposerAttachmentStore()
        let a = store.attachments(for: "a")
        let item = a.insert(image)

        let b = store.attachments(for: "b")
        #expect(b.isEmpty)
        #expect(b !== a)

        let again = store.attachments(for: "a")
        #expect(again === a)
        #expect(again.items.map(\.id) == [item.id])
    }

    @Test func aNewComposerForTheSessionSharesItsImages() {
        let session = "swarm-test-\(UUID().uuidString)"
        let item = ComposerAttachmentStore.shared.attachments(for: session).insert(image)
        defer { ComposerAttachmentStore.shared.discard(session) }
        #expect(ComposerAttachmentStore.shared.attachments(for: session).items.map(\.id) == [item.id])
    }

    @Test func sendingTakesOnlyUploadedImages() {
        let store = ComposerAttachmentStore()
        let a = store.attachments(for: "a")
        _ = a.insert(image)
        // Nothing has uploaded, so nothing goes and the image stays for the next send.
        #expect(a.takeUploaded().isEmpty)
        #expect(store.attachments(for: "a").items.count == 1)
    }

    @Test func endingTheSessionDropsItsImages() {
        let store = ComposerAttachmentStore()
        let a = store.attachments(for: "a")
        _ = a.insert(image)
        store.discard("a")
        #expect(!store.sessionIDs.contains("a"))
        let fresh = store.attachments(for: "a")
        #expect(fresh.isEmpty)
        #expect(fresh !== a)
    }
}
