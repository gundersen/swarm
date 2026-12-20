import SwiftUI
import PDFKit

/// A PDF in PDFKit's view.
struct PDFPane: View {
    let doc: RemoteDocument
    var isRoot = true
    var onClose: () -> Void
    /// Decoded once per file, since a new PDFDocument would reset scroll and zoom.
    @State private var pdf: PDFDocument?

    var body: some View {
        Group {
            if let pdf {
                PDFKitView(document: pdf).transition(.opacity)
            } else if let error = doc.error {
                LoadFailedState(name: doc.name, host: doc.host, symbol: "doc.questionmark", error: error) { await load() }
            } else {
                Loading()
            }
        }
        .animation(Motion.gentle, value: pdf != nil)
        .fillsCanvas()
        .siblingKeys(doc)
        .paneBar(title: doc.name, subtitle: doc.host.name, isRoot: isRoot, hasOwnMenu: true, onClose: onClose) { FileWindowMenu(doc: doc) }
        .task(id: doc.id) {
            pdf = nil
            if doc.data == nil { await doc.load() }
            pdf = doc.data.flatMap(PDFDocument.init(data:))
        }
        .reloadsFromHost(doc)
        .onChange(of: doc.data) { _, new in pdf = new.flatMap(PDFDocument.init(data:)) }
    }

    private func load() async {
        await doc.load()
        pdf = doc.data.flatMap(PDFDocument.init(data:))
    }
}

#if os(iOS)
private struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.backgroundColor = .clear
        view.document = document
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}
#else
private struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.backgroundColor = .clear
        view.document = document
        return view
    }
    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}
#endif
