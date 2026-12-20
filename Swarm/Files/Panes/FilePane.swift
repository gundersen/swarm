import SwiftUI
#if os(macOS)
import AppKit
#endif

/// A file the panel can't draw: opened in its app on the Mac (documents only), shared
/// on iPhone and iPad.
struct FilePane: View {
    let doc: RemoteDocument
    var isRoot = true
    var onClose: () -> Void
    @State private var file: URL?

    var body: some View {
        Group {
            if let error = doc.error {
                LoadFailedState(name: doc.name, host: doc.host, symbol: "doc.questionmark", error: error) { await doc.load() }
            } else if let data = doc.data, let file {
                EmptyState(doc.name, symbol: "doc",
                           message: ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)) {
                    #if os(macOS)
                    if TemporaryFiles.canOpen(doc.name) {
                        EmptyStateButton(title: "Open", symbol: "arrow.up.forward.app") { NSWorkspace.shared.open(file) }
                    }
                    #else
                    ShareLink(item: file) { Label("Share", systemImage: "square.and.arrow.up") }
                        .primaryAction()
                    #endif
                }
            } else {
                Loading()
            }
        }
        .fillsCanvas()
        .paneBar(title: doc.name, subtitle: doc.host.name, isRoot: isRoot, hasOwnMenu: true, onClose: onClose) { FileWindowMenu(doc: doc) }
        .task(id: "\(doc.id) \(doc.version)") {
            if doc.data == nil { await doc.load() }
            guard let data = doc.data else { return }
            file = TemporaryFiles.write(data, named: doc.name, folder: "Files")
        }
        .reloadsFromHost(doc)
    }
}
