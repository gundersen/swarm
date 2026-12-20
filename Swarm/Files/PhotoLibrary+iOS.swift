#if os(iOS)
import Photos
import SwiftUI

/// Saves photos and videos to the Photos library, with add-only access: Swarm never reads it.
@MainActor
enum PhotoLibrary {
    /// Adds the files at once, a success tap when they're in. Without access, opens Swarm's
    /// settings, since iOS asks only the first time.
    static func save(_ files: [URL]) async {
        guard !files.isEmpty else { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            Haptics.error()
            if status == .denied || status == .restricted, let settings = URL(string: UIApplication.openSettingsURLString) {
                await UIApplication.shared.open(settings)
            }
            return
        }
        let items = files.map { Item(url: $0, isVideo: FileKind(name: $0.lastPathComponent) == .video) }
        do {
            try await Self.write(items)
            Haptics.success()
        } catch {
            // Photos turns down formats it doesn't take, such as some BMPs.
            Haptics.error()
        }
    }

    private struct Item: Sendable {
        let url: URL
        let isVideo: Bool
    }

    /// Runs outside `@MainActor`: PhotoKit runs `performChanges`'s block on its own background
    /// queue, so a `@MainActor`-isolated closure traps in Swift 6 (`_dispatch_assert_queue_fail`).
    private nonisolated static func write(_ items: [Item]) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            for item in items {
                PHAssetCreationRequest.forAsset().addResource(with: item.isVideo ? .video : .photo, fileURL: item.url, options: nil)
            }
        }
    }
}

/// Save to Photos, in a photo's or video's menu.
struct SaveToPhotosButton: View {
    let host: Host
    let path: String

    var body: some View {
        Button("Save to Photos", systemImage: "photo.badge.arrow.down") {
            Task { await FileDownload.saveToPhotos([path], on: host) }
        }
    }
}
#endif
