import AppKit
import SwiftUI

struct ConversationImageDrop: ViewModifier {
    let model: ComposerModel
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .onDrop(of: MacImageDrop.types, delegate: Destination(model: model, targeted: $targeted))
            .environment(\.imageDropHandler, receive)
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: Radius.s)
                        .stroke(Theme.accent, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
    }

    private func receive(_ pasteboard: NSPasteboard) -> Bool { model.receiveImages(pasteboard) }

    private struct Destination: DropDelegate {
        let model: ComposerModel
        @Binding var targeted: Bool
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
    func receiveImages(_ pasteboard: NSPasteboard) -> Bool {
        MacImageDrop.receive(pasteboard, pending: { self.receivingImages += $0 }, image: { self.attach($0) }, failure: { self.attach(nil) })
    }
}
