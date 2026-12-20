import Foundation
import Observation
import UIKit
import UserNotifications
import os

/// Push notifications from your machines. The phone registers with Apple, then leaves its
/// token on each host, with what it wants to be told about, in ~/.local/state/swarm/push. The
/// host's swarm-push, run by Claude Code's hooks, sends from there with your APNs key.
@MainActor @Observable
final class Push {
    static let shared = Push()

    enum Status: Equatable {
        case starting, ready, failed(String)
    }

    private(set) var status: Status = .starting
    /// Whether iOS lets Swarm show notifications at all. Apple delivers pushes either way, but
    /// with notifications off the phone shows none, so Settings says so.
    private(set) var permission: UNAuthorizationStatus = .notDetermined

    func checkPermission() async {
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Asks iOS once; after that only its Settings can change the answer.
    func askPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        await checkPermission()
    }
    private(set) var token: String? = UserDefaults.standard.string(forKey: DefaultsKey.pushToken)

    func register() {
        UIApplication.shared.registerForRemoteNotifications()
    }

    func registered(_ data: Data) {
        let new = data.map { String(format: "%02x", $0) }.joined()
        if let old = token, old != new {
            let olds = (UserDefaults.standard.stringArray(forKey: DefaultsKey.pushOldTokens) ?? []) + [old]
            UserDefaults.standard.set(Array(olds.suffix(8)), forKey: DefaultsKey.pushOldTokens)
        }
        token = new
        UserDefaults.standard.set(new, forKey: DefaultsKey.pushToken)
        status = .ready
        Logger.push.info("registered with Apple (\(Self.environment, privacy: .public))")
    }

    func failed(_ error: Error) {
        status = .failed(error.localizedDescription)
        Logger.push.error("registration failed: \(String(describing: error), privacy: .public)")
    }

    /// What one host keeps for this phone: its token file, with this phone's settings and its
    /// rules for that host's sessions, or no file when notifications are off. Nil before Apple
    /// has given a token. The file is replaced whole, so a retry is safe.
    func hostCommand(host: String) -> RemoteCommand<Void>? {
        guard let token, token.allSatisfy(\.isHexDigit) else { return nil }
        let settings = NotifySettings.shared
        let dir = "\"\(HostPaths.state)/push\""
        let olds = (UserDefaults.standard.stringArray(forKey: DefaultsKey.pushOldTokens) ?? [])
            .filter { $0.allSatisfy(\.isHexDigit) }
        var lines = ["umask 077", "mkdir -p \(dir)"]
        lines += olds.map { "rm -f \(dir)/\($0)" }
        guard settings.enabled else {
            return RemoteCommand(.script((lines + ["rm -f \(dir)/\(token)"]).joined(separator: "\n")), retry: .idempotent)
        }
        func bit(_ on: Bool) -> String { on ? "1" : "0" }
        let fields = [
            "ENV=\(Self.environment)",
            "TOPIC=\(Bundle.main.bundleIdentifier ?? "")",
            "HOST=\(host)",
            "NEEDS=\(bit(settings.needsYou))",
            "DONE=\(settings.finished.rawValue)",
            "SOUND=\(bit(settings.sound))",
            "QUIET=\(bit(settings.quietWhileTyping))",
            "USAGE=\(settings.planUsage)",
            // A Live Activity showing: the host wakes the app to update it, at most every few minutes.
            "LIVE=\(bit(LiveStatus.shared.isShowing))",
        ] + settings.rules(onHost: host).map { "S\t\($0.rule.rawValue)\t\($0.key)" }
        lines.append("printf '%s\\n' \(fields.map(shellQuoted).joined(separator: " ")) > \(dir)/\(token).new")
        // The session on screen (`PushFocus`) stays when the settings change.
        lines.append("grep '^FOCUS=' \(dir)/\(token) >> \(dir)/\(token).new 2>/dev/null")
        lines.append("mv \(dir)/\(token).new \(dir)/\(token)")
        return RemoteCommand(.script(lines.joined(separator: "\n")), retry: .idempotent)
    }

    /// Sets the session this phone shows, `socket/name`, in its file on the session's host, dated by
    /// the host's clock; nil clears it. Nil when the host has no file for this phone to change.
    func focusCommand(key: String?) -> RemoteCommand<Void>? {
        guard let token, token.allSatisfy(\.isHexDigit), NotifySettings.shared.enabled else { return nil }
        let file = "\"\(HostPaths.state)/push/\(token)\""
        var script = "[ -f \(file) ] || exit 0\numask 077\ngrep -v '^FOCUS=' \(file) > \(file).focus\n"
        if let key {
            let clean = key.components(separatedBy: .newlines).joined(separator: " ")
            script += "printf 'FOCUS=%s %s\\n' \"$(date +%s)\" \(shellQuoted(clean)) >> \(file).focus\n"
        }
        script += "mv \(file).focus \(file)\n"
        return RemoteCommand(.script(script), timeout: RemoteTimeout.short, retry: .idempotent)
    }

    /// Which of Apple's two push services the token belongs to. A build from Xcode is signed
    /// for development and gets the sandbox; TestFlight and the App Store get production.
    static let environment: String = {
        #if targetEnvironment(simulator)
        return "sandbox"
        #else
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return "production" }
        // The profile is a signed plist; its text is readable as is.
        let text = String(decoding: data, as: UTF8.self)
        guard let key = text.range(of: "<key>aps-environment</key>"),
              let value = text[key.upperBound...].firstMatch(of: #/<string>(\w+)</string>/#) else { return "production" }
        return value.1 == "development" ? "sandbox" : "production"
        #endif
    }()
}

/// Hands Apple's answer to registering for push to `Push`, and a push that wakes the app to the model.
final class PushDelegate: NSObject, UIApplicationDelegate {
    /// Reads the sessions again, which updates the Live Activity. Set at launch.
    @MainActor static var onWake: (@MainActor @Sendable () async -> Void)?

    /// A push with content-available, from a host's hook: in the background, the sessions are read
    /// again so the Live Activity shows the newest message. iOS allows about 30 seconds.
    @MainActor
    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        guard application.applicationState != .active, let wake = Self.onWake else { return .noData }
        Logger.push.info("woken by a push")
        do {
            try await Deadline.run(within: .seconds(25)) { await wake() }
            return .newData
        } catch {
            return .failed
        }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        MainActor.assumeIsolated { Push.shared.registered(deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        MainActor.assumeIsolated { Push.shared.failed(error) }
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = QuickActionSceneDelegate.self
        return config
    }
}

/// Home Screen quick actions (long-press on the Swarm app icon).
enum QuickAction {
    static let newWindow = "com.desertant.swarm.new-window"
    /// Set on cold launch into a non-main scene (such as a restored file window) so it opens a main window.
    @MainActor static var pendingNewWindow = false
    /// Wired from SwiftUI's `openWindow` to spawn a fresh `MainWindow` scene.
    @MainActor static var openNewWindow: (@MainActor () -> Void)?

    @MainActor static func triggerNewWindow() {
        if let openNewWindow {
            pendingNewWindow = false
            openNewWindow()
        } else {
            pendingNewWindow = true
            UIApplication.shared.requestSceneSessionActivation(nil, userActivity: nil, options: nil)
        }
    }
}

/// Receives Home Screen quick actions in multi-scene mode.
final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard connectionOptions.shortcutItem?.type == QuickAction.newWindow else { return }
        QuickAction.pendingNewWindow = true
    }

    func windowScene(_ windowScene: UIWindowScene,
                     performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        guard shortcutItem.type == QuickAction.newWindow else {
            completionHandler(false)
            return
        }
        QuickAction.triggerNewWindow()
        completionHandler(true)
    }
}
