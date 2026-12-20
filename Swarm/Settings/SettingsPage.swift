import SwiftUI

/// The pages of Settings, the same on every device: the Mac's sidebar and the list on
/// iPhone and iPad.
enum SettingsPage: String, CaseIterable, Identifiable, Hashable {
    case general, conversation, notifications, hosts, devices, terminal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .conversation: "Conversation"
        case .notifications: "Notifications"
        case .hosts: "Hosts"
        case .devices: "Devices"
        case .terminal: "Terminal"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .conversation: "bubble.left.and.bubble.right"
        case .notifications: "bell"
        case .hosts: "server.rack"
        case .devices: "key"
        case .terminal: "apple.terminal"
        }
    }
}

/// A page's monochrome SF Symbol and title.
struct SettingsPageLabel: View {
    let page: SettingsPage

    var body: some View {
        Label {
            Text(page.title)
        } icon: {
            Image(systemName: page.symbol)
                .symbolRenderingMode(.monochrome)
                #if os(iOS)
                .foregroundStyle(.secondary)
                #endif
        }
        .listItemTint(.monochrome)
    }
}
