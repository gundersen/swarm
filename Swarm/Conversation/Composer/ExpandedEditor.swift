import SwiftUI

/// The draft at full height for long messages, with its images, a button to fold it back, and Send.
struct ExpandedEditor<Attach: View, Attachments: View>: View {
    @Binding var draft: String
    let placeholder: String
    let canSend: Bool
    let onPasteImage: (PastedImage) -> Void
    let onSend: () -> Void
    @ViewBuilder let attach: () -> Attach
    @ViewBuilder let attachments: () -> Attachments
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DefaultsKey.sendWithReturn) private var sendWithReturn = false
    @State private var focused = true

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                attachments()
                ComposerTextView(text: $draft, focused: $focused, placeholder: placeholder,
                                 font: .systemFont(ofSize: ChatStyle.draftSize),
                                 fillsHeight: true, onPasteImage: onPasteImage,
                                 onSubmit: { if canSend { onSend(); dismiss() } },
                                 sendWithReturn: sendWithReturn)
                    .padding(.horizontal, Space.gutter)
                    .padding(.top, Space.m)
            }
            .canvasBackground()
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Collapse", systemImage: "arrow.down.right.and.arrow.up.left") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    attach()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", systemImage: "arrow.up", action: onSend)
                        .primaryAction()
                        .disabled(!canSend)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.large])
        #else
        .frame(minWidth: 560, minHeight: 420)
        #endif
    }
}
