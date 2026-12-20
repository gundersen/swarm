import SwiftUI

@main
struct SwarmMacApp: App {
    @State private var model: AppModel

    init() {
        #if DEBUG
        if !DemoMode.isOn { DemoMode.restoreSettings() }
        #endif
        _model = State(initialValue: AppModel())
        TableRowMenuHighlight.disable()
        TitleBarDoubleClick.install()
        // Overlay scrollbars everywhere, whatever the system setting: no track painted
        // over the canvas, the knob only while scrolling.
        UserDefaults.standard.set("WhenScrolling", forKey: "AppleShowScrollBars")
    }

    var body: some Scene {
        WindowGroup(id: MainWindow.id, for: String.self) { $session in
            MainWindow(session: $session)
                .environment(model)
                .tint(Theme.accent)
                .frame(minWidth: 900, minHeight: 600)
                .appAppearance()
        }
        .defaultSize(width: 1480, height: 960)
        WindowGroup("Screen", id: "screen", for: String.self) { $name in
            if let name, let host = model.hosts.host(named: name) {
                ScreenView(host: host, presentation: .window)
                    .environment(model)
                    .frame(minWidth: 480, minHeight: 300)
                    .appAppearance()
            }
        }
        .defaultSize(width: 1280, height: 800)
        WindowGroup("Repository", id: GitWindowTarget.windowID, for: GitWindowTarget.self) { $target in
            if let target, let host = model.hosts.host(named: target.host) {
                GitWindow(host: host, target: target)
                    .environment(model)
                    .tint(Theme.accent)
                    .appAppearance()
            }
        }
        .defaultSize(width: 760, height: 760)
        FileWindowScene(model: model)
        Window("Pinned", id: "pinned") {
            PinnedView()
                .environment(model)
                .tint(Theme.accent)
                .frame(minWidth: 420, minHeight: 400)
                .appAppearance()
        }
        .defaultSize(width: 720, height: 640)
        Settings {
            SettingsWindow()
                .environment(model)
                .tint(Theme.accent)
                .appAppearance()
        }
        .windowResizability(.contentMinSize)
        .commands {
            SwarmCommands(model: model)
            AppearanceCommands(model: model)
            TextZoomCommands()
            PersonalDataCommands()
            CommandGroup(after: .windowList) {
                Button("Pinned") { model.showPinned = true }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .newItem) {
                Button("New Session…") { model.showNewSession = true }
                    .keyboardShortcut("n", modifiers: .command)
                NewWindowButton()
            }
        }
    }
}

/// Turns off the blue ring NSTableView draws around a right-clicked row, which clashes with
/// the row's own card. No public API turns the ring off, so `disable()` swizzles the private setup method into a no-op.
enum TableRowMenuHighlight {
    static func disable() {
        let sel = NSSelectorFromString("_setupContextMenuHighlightingForRow:column:")
        guard let method = class_getInstanceMethod(NSTableView.self, sel) else { return }
        let none: @convention(block) (NSTableView, Int, Int) -> Void = { _, _, _ in }
        method_setImplementation(method, imp_implementationWithBlock(none))
    }
}
