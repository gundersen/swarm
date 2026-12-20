import SwiftUI

@main
struct SwarmApp: App {
    @State private var model: AppModel
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var pushDelegate

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        // A push from a machine wakes the app in the background to bring the Live Activity up to date.
        PushDelegate.onWake = { await model.backgroundRefresh() }
    }

    var body: some Scene {
        WindowGroup(id: MainWindow.id, for: String.self) { $session in
            MainWindow(session: $session)
                .environment(model)
                .tint(Theme.accent)
                .appAppearance()
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                NewWindowButton()
            }
            SwarmCommands(model: model)
            PersonalDataCommands()
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.id)) { await model.backgroundRefresh() }
        FileWindowScene(model: model)
    }
}
