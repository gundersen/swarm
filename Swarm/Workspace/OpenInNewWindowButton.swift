import SwiftUI
#if os(iOS)
import UIKit
#endif

extension EnvironmentValues {
    /// True only when the device actually supports multiple scenes at runtime.
    var canOpenMultipleWindows: Bool {
        #if os(iOS)
        supportsMultipleWindows && UIApplication.shared.supportsMultipleScenes
        #else
        supportsMultipleWindows
        #endif
    }
}

/// Opens a session in a window of its own, from its row's menu. Shown where the device has
/// windows: the Mac, an iPad, or a Duo.
struct OpenInNewWindowButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.canOpenMultipleWindows) private var multipleWindows
    let id: String

    var body: some View {
        if multipleWindows {
            Button("Open in New Window", systemImage: "macwindow.badge.plus") { model.openInNewWindow(id) }
            Divider()
        }
    }
}
