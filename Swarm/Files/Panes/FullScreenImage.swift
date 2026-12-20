import SwiftUI

/// An image filling the window on black; Esc or ✕ closes it.
struct FullScreenImage: View {
    let doc: RemoteDocument
    var onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Theme.backdrop.ignoresSafeArea()
            if let image = doc.image {
                ZoomableImage(image: image, inset: 0)
                    .ignoresSafeArea()
            }
            Button(action: onClose) {
                Image(systemName: "xmark").frame(width: 20, height: 20)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .keyboardShortcut(.cancelAction)
            .environment(\.colorScheme, .dark)
            .padding(Space.l)
            .accessibilityLabel("Close")
        }
        .onTapGesture(count: 1) {}
        .reloadsFromHost(doc)
    }
}
