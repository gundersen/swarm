import SwiftUI

struct ImagePane: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    let doc: RemoteDocument
    var isRoot = true
    var onClose: () -> Void

    var body: some View {
        Group {
            if let data = doc.data, let image = doc.image {
                ZoomableImage(image: image, shortcuts: window.fullImage == nil)
                    .contextMenu {
                        Button("Copy Image", systemImage: "doc.on.doc") {
                            Pasteboard.setImage(data, ext: (doc.name as NSString).pathExtension.lowercased())
                        }
                        .tint(.primary)
                        #if os(macOS)
                        Button("Open in Preview", systemImage: "arrow.up.forward.app") {
                            ImageFiles.openInPreview(data, name: doc.name)
                        }
                        #endif
                    }
                    .id(doc.id)
                    .transition(.opacity)
            } else if let error = doc.error {
                LoadFailedState(name: doc.name, host: doc.host, symbol: "photo.badge.exclamationmark", error: error) { await doc.load() }
                    .transition(.opacity)
            } else {
                Loading()
            }
        }
        .fillsCanvas()
        .siblingKeys(doc)
        .paneBar(title: doc.name, subtitle: doc.host.name, isRoot: isRoot, hasOwnMenu: true, onClose: onClose) { actions }
        .animation(Motion.gentle, value: doc.data != nil || doc.error != nil)
        .task(id: doc.id) { if doc.data == nil { await doc.load() } }
        .reloadsFromHost(doc)
    }

    /// Present from the start and enabled once the image loads, since adding toolbar
    /// items during the Mac's toolbar layout sent AppKit into a loop.
    @ViewBuilder private var actions: some View {
        let data = doc.data
        let image = doc.image
        Button { withAnimation(Motion.gentle) { window.fullImage = doc } } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
        }
        .disabled(image == nil)
        .help("Full Screen")
        .accessibilityLabel("Full Screen")
        #if os(macOS)
        Button { if let data { ImageFiles.openInPreview(data, name: doc.name) } } label: { Image(systemName: "arrow.up.forward.app") }
            .disabled(data == nil)
            .help("Open in Preview")
            .accessibilityLabel("Open in Preview")
        #endif
        FileWindowMenu(doc: doc)
    }
}

#if os(macOS)
import AppKit

enum ImageFiles {
    /// Writes the image to a temporary file and opens it in Preview.
    static func openInPreview(_ data: Data, name: String) {
        guard let url = TemporaryFiles.write(data, named: name, folder: "Preview"),
              let preview = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") else { return }
        NSWorkspace.shared.open([url], withApplicationAt: preview, configuration: NSWorkspace.OpenConfiguration())
    }
}
#endif
