import AppKit
import SwiftUI

/// Images dropped anywhere on a conversation go to its composer, the same way as a paste.
/// The composer's own field takes drops before this does; it hands promised images to
/// `ComposerModel.receiveImages` too.
struct ConversationImageDrop: ViewModifier {
    let model: ComposerModel
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .onDrop(of: MacImageDrop.types, delegate: Destination(model: model, targeted: $targeted))
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: Radius.s)
                        .stroke(Theme.accent, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
    }

    private struct Destination: DropDelegate {
        let model: ComposerModel
        @Binding var targeted: Bool
        // SwiftUI's DropInfo only offers item providers; the drag pasteboard keeps the file promises.
        func validateDrop(info: DropInfo) -> Bool { MacImageDrop.accepts(NSPasteboard(name: .drag)) }
        func dropEntered(info: DropInfo) { targeted = true }
        func dropExited(info: DropInfo) { targeted = false }
        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }
        func performDrop(info: DropInfo) -> Bool {
            targeted = false
            return model.receiveImages(NSPasteboard(name: .drag))
        }
    }
}

extension ComposerModel {
    /// Attaches the images in a drag, as a paste would. Send waits for promised ones to arrive.
    func receiveImages(_ pasteboard: NSPasteboard) -> Bool {
        MacImageDrop.receive(pasteboard, pending: { [weak self] in self?.receivingImages += $0 },
                             image: { [weak self] in self?.attach($0) },
                             failure: { [weak self] in self?.attach(nil) })
    }
}
