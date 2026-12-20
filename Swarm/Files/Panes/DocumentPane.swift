import SwiftUI

/// The pane for an open file, chosen by its kind.
struct DocumentPane: View {
    let doc: RemoteDocument
    /// The first file in the stack, which shows Close instead of Back.
    var isRoot = true
    var onClose: () -> Void
    var onOpenLink: (String) -> Void

    var body: some View {
        switch doc.kind {
        case .image:
            ImagePane(doc: doc, isRoot: isRoot, onClose: onClose)
        case .video:
            VideoPane(doc: doc, isRoot: isRoot, onClose: onClose)
        case .model:
            ModelPane(doc: doc, isRoot: isRoot, onClose: onClose)
        case .scad:
            SCADPane(doc: doc, isRoot: isRoot, onClose: onClose, onOpenLink: onOpenLink)
        case .pdf:
            PDFPane(doc: doc, isRoot: isRoot, onClose: onClose)
        case .binary:
            FilePane(doc: doc, isRoot: isRoot, onClose: onClose)
        case .markdown, .text:
            TextPane(doc: doc, isRoot: isRoot, onClose: onClose, onOpenLink: onOpenLink)
        }
    }
}
