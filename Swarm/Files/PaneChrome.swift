import SwiftUI

extension EnvironmentValues {
    /// Whether the files panel draws its own close button: yes as a sheet, no as an
    /// inspector, which the session's files button closes.
    @Entry var panelShowsClose = true

    /// The panel's own Back on the Mac, whose inspector has no system Back. Nil at the
    /// first page and on iOS.
    @Entry var panelBack: (@MainActor () -> Void)? = nil

    /// Shows another file in place of the open one.
    @Entry var replacePanelFile: (@MainActor (String) -> Void)? = nil

    /// Navigates from an open file to its enclosing folder.
    @Entry var openParentFolder: ParentFolderAction? = nil

    /// Set false while editing text so ⌘↑ keeps moving the cursor to the top of the document.
    @Entry var parentFolderShortcutEnabled = true
}

/// Navigates from an open file to its enclosing folder.
struct ParentFolderAction {
    let path: String
    /// True when the pane's Back button already returns to this folder.
    var isBack = false
    let open: @MainActor () -> Void

    var folderName: String {
        let name = (path as NSString).lastPathComponent
        return name.isEmpty ? "/" : name
    }
}

extension View {
    /// A file pane's bar: title, subtitle, actions, and Close at the first page.
    func paneBar<Actions: View>(title: String, subtitle: String = "", isRoot: Bool, hasOwnMenu: Bool = false,
                                onClose: @escaping () -> Void,
                                @ViewBuilder actions: () -> Actions) -> some View {
        modifier(PaneBar(title: title, subtitle: subtitle, isRoot: isRoot, hasOwnMenu: hasOwnMenu, onClose: onClose, accessory: EmptyView(), actions: actions()))
    }

    /// With an accessory in a glass of its own before the actions, such as the git branch.
    func paneBar<Accessory: View, Actions: View>(title: String, subtitle: String = "", isRoot: Bool, hasOwnMenu: Bool = false,
                                                 onClose: @escaping () -> Void,
                                                 @ViewBuilder accessory: () -> Accessory,
                                                 @ViewBuilder actions: () -> Actions) -> some View {
        modifier(PaneBar(title: title, subtitle: subtitle, isRoot: isRoot, hasOwnMenu: hasOwnMenu, onClose: onClose, accessory: accessory(), actions: actions()))
    }
}

/// On the Mac the bar is part of the panel, not the window toolbar: in the toolbar, AppKit
/// rebuilt the items on every focus change and the app hung.
struct PaneBar<Accessory: View, Actions: View>: ViewModifier {
    @Environment(\.panelShowsClose) private var hasClose
    @Environment(\.railSession) private var railSession
    @Environment(\.panelBack) private var panelBack
    @Environment(\.fileWindowOpenSessions) private var fileWindowOpenSessions
    @Environment(\.openParentFolder) private var openParentFolder
    @Environment(\.parentFolderShortcutEnabled) private var parentFolderShortcutEnabled
    let title: String
    let subtitle: String
    let isRoot: Bool
    var hasOwnMenu = false
    let onClose: () -> Void
    let accessory: Accessory
    let actions: Actions
    #if os(macOS)
    @State private var scrolledUnder = false
    private static var headerMinWidth: CGFloat { 140 }
    private static var headerIdealWidth: CGFloat { 280 }
    private static var headerMaxWidth: CGFloat { 480 }
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        // The header goes in the panel's section of the window toolbar, beside the session's buttons.
        content
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    // A bounded width, so a long path, such as a file outside the session's folder,
                    // truncates instead of sending every button of the panel into the toolbar's overflow.
                    PanelHeader(title: title, subtitle: subtitle, back: panelBack,
                                onClose: isRoot && hasClose && panelBack == nil ? onClose : nil) { EmptyView() }
                        .frame(minWidth: Self.headerMinWidth, idealWidth: Self.headerIdealWidth, maxWidth: Self.headerMaxWidth, alignment: .leading)
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarSpacer(.flexible)
                if Accessory.self != EmptyView.self {
                    ToolbarItem(placement: .automatic) { accessory }
                        .sharedBackgroundVisibility(.hidden)
                    ToolbarSpacer(.fixed)
                }
                if Actions.self != EmptyView.self || (openParentFolder != nil && openParentFolder?.isBack == false) {
                    ToolbarItemGroup(placement: .automatic) {
                        if let parent = openParentFolder, !parent.isBack {
                            ParentFolderButton(parent: parent)
                        }
                        actions
                    }
                }
            }
            .background { parentShortcut }
        #else
        content
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .modifier(ParentTitleMenu(parent: openParentFolder))
            #endif
            .toolbar {
                if isRoot, hasClose, panelBack == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(action: onClose) { Image(systemName: "xmark") }
                            .keyboardShortcut(.cancelAction)
                            .help("Close")
                            .accessibilityLabel("Close")
                    }
                } else if isRoot, let openSessions = fileWindowOpenSessions, panelBack == nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: openSessions) { Image(systemName: "sidebar.leading") }
                            .help("Sessions")
                            .accessibilityLabel("Sessions")
                    }
                }
                if Accessory.self != EmptyView.self {
                    ToolbarItem(placement: .primaryAction) { accessory }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if let back = panelBack { PanelBackButton(back: back) }
                    if let parent = openParentFolder, !parent.isBack {
                        ParentFolderButton(parent: parent)
                    }
                    actions
                }
                #if os(iOS)
                if let railSession {
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                    RailSessionToolbar(id: railSession, includeMenu: !hasOwnMenu)
                }
                #endif
            }
            .background { parentShortcut }
        #endif
    }

    /// ⌘↑ opens the file's enclosing folder, matching FileBrowser's shortcut.
    @ViewBuilder private var parentShortcut: some View {
        if let parent = openParentFolder, parentFolderShortcutEnabled {
            Button("Parent Folder") {
                Haptics.tap()
                parent.open()
            }
            .keyboardShortcut(.upArrow, modifiers: .command)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// One-tap button to jump to the open file's enclosing folder when Back doesn't already go there.
struct ParentFolderButton: View {
    let parent: ParentFolderAction

    var body: some View {
        Button {
            Haptics.tap()
            parent.open()
        } label: {
            Image(systemName: "arrow.turn.left.up")
        }
        .help("Open \(parent.folderName)")
        .accessibilityLabel("Parent Folder, \(parent.folderName)")
    }
}

#if os(iOS)
/// Attaches a native title menu on iOS only when a file has a parent folder to open,
/// so folder browsers keep a plain title without an empty chevron.
private struct ParentTitleMenu: ViewModifier {
    let parent: ParentFolderAction?

    func body(content: Content) -> some View {
        if let parent {
            content.toolbarTitleMenu {
                Section(PathText.homeAbbreviated(parent.path)) {
                    Button("Open \(parent.folderName)", systemImage: "folder") {
                        Haptics.tap()
                        parent.open()
                    }
                    Button("Copy Folder Path", systemImage: "doc.on.doc") {
                        Haptics.selection()
                        Pasteboard.string = parent.path
                    }
                }
            }
        } else {
            content
        }
    }
}
#endif

/// The panel's Back button.
struct PanelBackButton: View {
    let back: () -> Void
    var body: some View {
        Button(action: back) { Image(systemName: "chevron.left").frame(width: 20, height: 20) }
            .help("Back")
            .accessibilityLabel("Back")
            .keyboardShortcut("[", modifiers: .command)
    }
}

#if os(macOS)
/// A panel page's own bar on the Mac: Back or Close, title, and actions in one glass
/// group. Buttons use plain glass, since the app's tint made Back a black disc.
struct PanelHeader<Actions: View>: View {
    let title: String
    var subtitle: String = ""
    var back: (() -> Void)?
    var onClose: (() -> Void)?
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: Space.m) {
            if let back {
                Button(action: back) { icon("chevron.left") }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .help("Back")
                    .accessibilityLabel("Back")
                    .keyboardShortcut("[", modifiers: .command)
            } else if let onClose {
                Button(action: onClose) { icon("xmark") }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .keyboardShortcut(.cancelAction)
                    .help("Close")
                    .accessibilityLabel("Close")
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if Actions.self != EmptyView.self {
                HStack(spacing: 0) { actions }
                    .buttonStyle(PanelIconStyle())
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .padding(.horizontal, Space.xs)
                    .glassEffect(.regular.interactive(), in: .capsule)
            }
        }
        .foregroundStyle(.primary)
        .tint(.primary)
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: Size.iconFont, weight: .regular))
            .frame(width: Size.iconButton, height: Size.iconButton)
            .contentShape(.circle)
    }
}

/// An icon button in a panel header, sized like toolbar buttons.
struct PanelIconStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: Size.iconFont, weight: .regular))
            .labelStyle(.iconOnly)
            .frame(width: Size.iconButton, height: Size.iconButton)
            .contentShape(.rect)
            .foregroundStyle(enabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}
#endif
