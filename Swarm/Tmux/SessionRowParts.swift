import SwiftUI

/// The tag dot after a session's name, with a hairline so light colors stay visible on the cream background.
struct NameDot: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .overlay { Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5) }
            .frame(width: 8, height: 8)
    }
}

/// A small keycap hint, such as ⌘1 beside a row while ⌘ is held.
struct KeyHint: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, Space.s)
            .padding(.vertical, 2)
            .background {
                RoundedRectangle.rounded(5)
                    .fill(Theme.keyCap)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    .shadow(color: .black.opacity(0.08), radius: 0, y: 1)
            }
            .fixedSize()
            .accessibilityLabel("Command \(text.dropFirst())")
    }
}

struct MetaLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 12, weight: .regular)).imageScale(.medium)
            configuration.title
        }
    }
}

/// The selected row's background: a soft rounded card, shadowed only in light mode.
struct RowHighlight: View {
    var selected: Bool
    /// On a group's card: no shadow, so the shadow doesn't darken the card around the row.
    var flat = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        RoundedRectangle.rounded(Radius.m)
            .fill(selected ? Theme.sidebarSelected : Theme.sidebar.opacity(0))
            .overlay {
                RoundedRectangle.rounded(Radius.m)
                    .strokeBorder(Theme.hairline.opacity(selected ? 1 : 0), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(selected && scheme == .light && !flat ? 0.05 : 0), radius: 8, y: 2)
            .padding(.horizontal, Space.xs)
            .padding(.vertical, Space.xxs)
            .animation(Motion.quick, value: selected)
    }
}

extension View {
    /// A row of a `PickStack`: highlighted like `pickableRow`, drawn by the row itself.
    func pickStackRow(_ selected: Bool, action: @escaping () -> Void) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.xxs)
            .contentShape(Rectangle())
            .background(RowHighlight(selected: selected))
            .onTapGesture(perform: action)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, action)
    }

    /// A list row picked by clicking, highlighted like a session in the sidebar rather than
    /// with the system's tinted selection.
    /// A tap on the Mac, where a button in a list row kept one line's height and clipped the rest.
    @ViewBuilder func pickableRow(_ selected: Bool, action: @escaping () -> Void) -> some View {
        #if os(macOS)
        frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .listRowBackground(RowHighlight(selected: selected))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, action)
        #else
        Button(action: action) {
            frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .listRowBackground(RowHighlight(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
        #endif
    }
}

/// A row's press: a brief dim, no system tint.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

/// Selects a row: a button on touch, a tap gesture on the Mac.
struct RowInteraction: ViewModifier {
    /// A tmux session's or a shell's id.
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    #if os(iOS)
    @Environment(\.dismissOverlaySidebar) private var dismissOverlaySidebar
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        // ⌘-click opens the session in a window of its own.
        content
            .onTapGesture {
                if NSEvent.modifierFlags.contains(.command) { model.openInNewWindow(id) } else { window.selectedID = id }
            }
        #else
        Button {
            window.selectedID = id
            withAnimation(Motion.gentle) { window.isSessionDrawerOpen = false }
            dismissOverlaySidebar?()
        } label: {
            content
        }
        .buttonStyle(RowPressStyle())
        #endif
    }
}

extension EnvironmentValues {
    /// Dismisses a floating temporary sidebar overlay after selecting a row (including the current one).
    @Entry var dismissOverlaySidebar: (() -> Void)? = nil
}

extension View {
    /// What every row in the session list shares: selection on tap, no focus ring, the list's own
    /// selection only where `selects`, no separator, the row insets, and card-shaped previews.
    func sidebarRow<Background: View>(id: String, selects: Bool, compact: Bool,
                                      @ViewBuilder background: () -> Background) -> some View {
        let inset = compact ? Space.xxs : Space.xs
        return contentShape(Rectangle())
            .modifier(RowInteraction(id: id))
            .environment(\.backgroundProminence, .standard)
            .focusEffectDisabled()
            .selectionDisabled(!selects)
            .tag(id)
            .id(id)
            .listRowBackground(background())
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset))
            #if os(iOS)
            .contentShape(.contextMenuPreview, RoundedRectangle.rounded(Radius.m))
            .contentShape(.dragPreview, RoundedRectangle.rounded(Radius.m))
            #endif
    }

    /// A row's padding, and its pointer highlight on iPad.
    func sidebarRowPadding() -> some View {
        padding(.vertical, Space.m + Space.xxs)
            .padding(.horizontal, Space.l)
            #if os(iOS)
            .contentShape(.hoverEffect, RoundedRectangle.rounded(Radius.m))
            .hoverEffect(.highlight)
            #endif
    }

    /// The host and command line under a row's name.
    func metaLine() -> some View {
        labelStyle(MetaLabelStyle())
            .mono(11.5)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .padding(.top, Space.xxs)
    }
}

/// Whether the sidebar is on screen: off-screen rows pause their animations and age ticks.
extension EnvironmentValues {
    @Entry var sidebarVisible = true
}

/// One 30-second clock shared by every `AgeText` in the sidebar, replacing per-row timers.
@MainActor @Observable
final class SidebarClock {
    static let shared = SidebarClock()
    private(set) var now = Date.now
    @ObservationIgnored private var readers = 0
    @ObservationIgnored private var timer: Task<Void, Never>?

    func retain() {
        readers += 1
        guard timer == nil else { return }
        if Date.now.timeIntervalSince(now) >= 30 { now = .now }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self else { return }
                self.now = .now
            }
        }
    }

    func release() {
        readers = max(0, readers - 1)
        if readers == 0 {
            timer?.cancel()
            timer = nil
        }
    }
}

/// How long ago, as "now", "5m", "2h" or "3d", kept current by `SidebarClock`.
struct AgeText: View {
    let date: Date
    private var clock: SidebarClock { SidebarClock.shared }

    var body: some View {
        Text(SessionRow.age(date, now: clock.now))
            .font(.subheadline)
            .foregroundStyle(.tertiary)
            .monospacedDigit()
            .fixedSize()
    }
}

extension View {
    /// The row's primary, secondary and tertiary text in fixed colors for `scheme`. The Mac draws a
    /// dragged row's image again in light mode, whatever the window's, so the system's adaptive text
    /// colors came out black on the dark preview. A fixed color draws the same anywhere.
    func fixedInk(_ scheme: ColorScheme) -> some View {
        #if os(macOS)
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        func fixed(_ color: NSColor) -> Color { Color(Color(nsColor: color).resolve(in: environment)) }
        return foregroundStyle(fixed(.labelColor), fixed(.secondaryLabelColor), fixed(.tertiaryLabelColor))
        #else
        return self
        #endif
    }
}
