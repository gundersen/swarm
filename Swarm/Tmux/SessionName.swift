import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The session's name. On the Mac, clicking the selected session's name edits it in place:
/// Return renames, Escape cancels.
struct SessionName: View {
    let session: TmuxSession
    let isSelected: Bool
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        #if os(macOS)
        if editing {
            TextField("Name", text: $draft)
                .textFieldStyle(.plain)
                .font(.body.weight(.semibold))
                .focusEffectDisabled()
                .focused($focused)
                .onSubmit(commit)
                .onExitCommand { editing = false }
                .onChange(of: focused) { _, now in if !now { editing = false } }
                .onAppear { focused = true }
        } else {
            label
                .onTapGesture {
                    if NSEvent.modifierFlags.contains(.command) {
                        model.openInNewWindow(session.id)
                    } else if isSelected {
                        draft = session.name
                        editing = true
                    } else {
                        window.selectedID = session.id
                    }
                }
        }
        #else
        label
        #endif
    }

    private var label: some View {
        Text(session.name)
            .font(.body.weight(.semibold))
            .lineLimit(1)
    }

    private func commit() {
        let name = draft.trimmingCharacters(in: .whitespaces)
        editing = false
        if !name.isEmpty, name != session.name { model.rename(session, to: name) }
    }
}
