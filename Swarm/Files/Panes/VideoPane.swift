import SwiftUI
import AVKit

/// A video, copied from the host to a temporary file and played from there: the player seeks in
/// a file, and a video's bytes held in memory, as an image's are, could run to gigabytes.
struct VideoPane: View {
    let doc: RemoteDocument
    var isRoot = true
    var onClose: () -> Void
    @State private var player: AVPlayer?
    @State private var file: URL?
    @State private var error: String?

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
                    .transition(.opacity)
            } else if let error {
                LoadFailedState(name: doc.name, host: doc.host, symbol: "film", error: error) { await load() }
                    .transition(.opacity)
            } else {
                Loading()
            }
        }
        .fillsCanvas()
        .paneBar(title: doc.name, subtitle: doc.host.name, isRoot: isRoot, hasOwnMenu: true, onClose: onClose) { actions }
        .animation(Motion.gentle, value: player != nil || error != nil)
        // Again when the file changes on the host.
        .task(id: "\(doc.id) \(doc.version)") { await load() }
        .reloadsFromHost(doc)
        // Paused, not removed: back from a linked file, the same player shows again. Copies go
        // when the video loads again, or with the folder's day-old files.
        .onDisappear { player?.pause() }
    }

    private func load() async {
        if doc.version == 0 { await doc.watch() }
        guard let url = TemporaryFiles.place(named: doc.name, folder: "Video") else { return }
        do {
            try await RemoteFiles.download(doc.path, on: doc.host, to: url)
            guard !Task.isCancelled else { return TemporaryFiles.remove(url) }
            player?.pause()
            if let file { TemporaryFiles.remove(file) }
            file = url
            player = AVPlayer(url: url)
            error = nil
        } catch is CancellationError {
            TemporaryFiles.remove(url)
        } catch {
            TemporaryFiles.remove(url)
            if player == nil { self.error = RemoteFiles.describe(error, path: doc.path, host: doc.host) }
        }
    }

    @ViewBuilder private var actions: some View {
        #if os(iOS)
        Button { Task { if let file { await PhotoLibrary.save([file]) } } } label: {
            Image(systemName: "photo.badge.arrow.down")
        }
        .disabled(file == nil)
        .accessibilityLabel("Save to Photos")
        #endif
        FileWindowMenu(doc: doc)
    }
}
