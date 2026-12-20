import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

#if os(iOS)
typealias PlatformColor = UIColor
typealias PlatformFont = UIFont
typealias PlatformImage = UIImage
#else
typealias PlatformColor = NSColor
typealias PlatformFont = NSFont
typealias PlatformImage = NSImage
#endif

extension PlatformColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// A color that resolves to `light` or `dark` with the appearance.
    static func adaptive(light: UInt32, dark: UInt32) -> PlatformColor {
        #if os(iOS)
        UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) }
        #else
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        }
        #endif
    }
}

extension SwiftUI.Color {
    init(platformColor: PlatformColor) {
        #if os(iOS)
        self.init(uiColor: platformColor)
        #else
        self.init(nsColor: platformColor)
        #endif
    }
}

extension Image {
    init(platformImage: PlatformImage) {
        #if os(iOS)
        self.init(uiImage: platformImage)
        #else
        self.init(nsImage: platformImage)
        #endif
    }
}

enum Platform {
    /// Forces the app-wide appearance, so AppKit views that ask the app rather than their
    /// window follow it, and iOS windows get an override style and the accent.
    @MainActor static func setAppearance(_ scheme: ColorScheme?) {
        #if os(macOS)
        NSApp.appearance = scheme.map { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) } ?? nil
        #else
        let style: UIUserInterfaceStyle = switch scheme {
        case .dark: .dark
        case .light: .light
        default: .unspecified
        }
        // The accent on the windows too: menus UIKit draws, such as a context menu's, take
        // their icons' color from the window, not from SwiftUI's tint, and were system blue.
        let accent = Theme.platformColor(Theme.palette.accent)
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = style
                window.tintColor = accent
            }
        }
        #endif
    }

    /// Opens a web link in the system browser.
    @MainActor static func open(_ url: URL) {
        #if os(iOS)
        UIApplication.shared.open(url)
        #else
        NSWorkspace.shared.open(url)
        #endif
    }

    /// The settings page for the microphone permission.
    static var microphoneSettingsURL: URL? {
        #if os(iOS)
        URL(string: UIApplication.openSettingsURLString)
        #else
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        #endif
    }

    /// When the app leaves the foreground: into the background on iOS, behind another app on the Mac.
    static var leftForeground: Notification.Name {
        #if os(iOS)
        UIApplication.didEnterBackgroundNotification
        #else
        NSApplication.didResignActiveNotification
        #endif
    }

    /// The low-memory notification, nil on the Mac.
    static var memoryWarning: Notification.Name? {
        #if os(iOS)
        UIApplication.didReceiveMemoryWarningNotification
        #else
        nil
        #endif
    }
}

/// Subtle, calibrated haptic feedback: reusable Taptic Engine generators on iOS/iPadOS,
/// and gentle Force Touch trackpad detents on macOS for milestones and snaps.
@MainActor
enum Haptics {
    #if os(iOS)
    private static let selectionGen = UISelectionFeedbackGenerator()
    private static let lightGen = UIImpactFeedbackGenerator(style: .light)
    private static let softGen = UIImpactFeedbackGenerator(style: .soft)
    private static let mediumGen = UIImpactFeedbackGenerator(style: .medium)
    private static let rigidGen = UIImpactFeedbackGenerator(style: .rigid)
    private static let notifyGen = UINotificationFeedbackGenerator()
    #endif

    /// Ultra-light tap for secondary UI buttons and toolbar actions (iOS only).
    static func tap() {
        #if os(iOS)
        lightGen.impactOccurred(intensity: 0.45)
        #endif
    }

    /// Whisper-soft mechanical snap for expanding trays, drawers, and toggles.
    static func soft() {
        #if os(iOS)
        softGen.impactOccurred(intensity: 0.65)
        #else
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        #endif
    }

    /// Crisp detent tick for picking a tab, session, option, or copying.
    static func selection() {
        #if os(iOS)
        selectionGen.selectionChanged()
        #else
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        #endif
    }

    /// Affirmative light impact for sending a message, approving a prompt, or starting a session.
    static func confirm() {
        #if os(iOS)
        lightGen.impactOccurred(intensity: 0.8)
        #else
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
        #endif
    }

    /// Grounded halt when interrupting a running agent.
    static func stop() {
        #if os(iOS)
        rigidGen.impactOccurred(intensity: 0.65)
        #else
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
        #endif
    }

    /// Warm completion feedback when an agent finishes working or a copy/export/save succeeds.
    static func success() {
        #if os(iOS)
        notifyGen.notificationOccurred(.success)
        #else
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
        #endif
    }

    /// Gentle nudge when an agent needs your approval or input.
    static func attention() {
        #if os(iOS)
        mediumGen.impactOccurred(intensity: 0.65)
        #else
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
        #endif
    }

    static func warning() {
        #if os(iOS)
        notifyGen.notificationOccurred(.warning)
        #else
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
        #endif
    }

    static func error() {
        #if os(iOS)
        notifyGen.notificationOccurred(.error)
        #else
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
        #endif
    }
}

/// Decides whether a `working` transition (`true -> false`) represents a completed turn worth a
/// subtle completion haptic, ignoring brief scan flickers, manual stops, or incoming prompts.
struct CompletionHaptic: Equatable, Sendable {
    var startedAt: Date?
    var suppressedUntil: Date?

    mutating func update(working: Bool, hasPrompt: Bool, isActive: Bool, now: Date = .now) -> Bool {
        if working {
            if startedAt == nil { startedAt = now }
            return false
        }
        guard let started = startedAt else { return false }
        startedAt = nil
        if let suppressedUntil, now < suppressedUntil { return false }
        guard isActive, !hasPrompt else { return false }
        return now.timeIntervalSince(started) >= 1.5
    }

    mutating func suppress(for seconds: TimeInterval = 3, now: Date = .now) {
        suppressedUntil = now.addingTimeInterval(seconds)
        startedAt = nil
    }
}

#if os(iOS)
/// The width class right now, read from the window rather than from a view's environment, which
/// can be a step behind while a fold or a resize swaps the layout.
@MainActor enum LiveWidth {
    static var isRegular: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.traitCollection.horizontalSizeClass == .regular
    }
}
#endif

extension View {
    /// With files or a screen in the side panel, a sheet that doesn't fill the width (iPhone in
    /// landscape, iPad) moves to the leading edge so the panel stays in view (iOS 27).
    func leadingSheet() -> some View { modifier(LeadingSheet()) }
}

private struct LeadingSheet: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 27, *) {
            content.presentationPlacement(model.sessionWithPanel(window.selectedID) != nil ? .leading : .automatic)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension EnvironmentValues {
    /// Whether there's room for side-by-side columns; always true on the Mac.
    var isRegularWidth: Bool {
        #if os(iOS)
        horizontalSizeClass == .regular
        #else
        true
        #endif
    }
}
