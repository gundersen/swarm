import SwiftUI

/// An image fitted to its space, zoomed by pinch, double tap or the zoom buttons.
struct ZoomableImage: View {
    let image: PlatformImage
    var inset: CGFloat = Space.l
    /// Off while something else on screen owns the zoom shortcuts.
    var shortcuts = true
    @State private var zoom: CGFloat = 1
    private static let range: ClosedRange<CGFloat> = 0.25...8
    /// The zoom when a pinch began, which the pinch scales from.
    @State private var pinchStart: CGFloat?
    @GestureState private var pinching = false

    var body: some View {
        GeometryReader { geo in
            let fit = CGSize(width: max(geo.size.width - inset * 2, 1), height: max(geo.size.height - inset * 2, 1))
            ScrollView([.horizontal, .vertical]) {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: fit.width * zoom, height: fit.height * zoom)
                    .padding(inset)
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height)
            }
            .scrollDisabled(zoom <= 1)
            .scrollIndicators(zoom > 1 ? .automatic : .hidden)
            .defaultScrollAnchor(.center)
        }
        .gesture(MagnifyGesture()
            .updating($pinching) { _, active, _ in active = true }
            .onChanged { value in
                let start = pinchStart ?? zoom
                pinchStart = start
                zoom = (start * value.magnification).clamped(to: Self.range)
            }
            .onEnded { _ in pinchStart = nil })
        .onChange(of: pinching) { wasActive, active in
            if wasActive && !active { pinchStart = nil }
        }
        .onTapGesture(count: 2) { withAnimation(Motion.quick) { zoom = zoom > 1 ? 1 : 2.5 } }
        .overlay(alignment: .bottomTrailing) {
            ZoomControls(
                zoomOut: zoom > Self.range.lowerBound ? { set(zoom / 1.5) } : nil,
                fit: zoom != 1 ? { set(1) } : nil,
                zoomIn: zoom < Self.range.upperBound ? { set(zoom * 1.5) } : nil,
                shortcuts: shortcuts)
            .padding(Space.l)
        }
    }

    private func set(_ z: CGFloat) {
        withAnimation(Motion.quick) { zoom = z.clamped(to: Self.range) }
    }
}

/// A floating zoom bar with ⌘−, ⌘0 and ⌘= shortcuts; a hidden button also takes ⌘+,
/// since most layouts type ⌘+ as ⌘=. A nil action is disabled.
struct ZoomControls: View {
    var zoomOut: (() -> Void)?
    var fit: (() -> Void)?
    var zoomIn: (() -> Void)?
    var shortcuts = true

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 0) {
                button("Zoom Out", symbol: "minus.magnifyingglass", key: "-", action: zoomOut)
                button("Scale to Fit", symbol: "arrow.up.left.and.down.right.magnifyingglass", key: "0", action: fit)
                button("Zoom In", symbol: "plus.magnifyingglass", key: "=", action: zoomIn)
            }
            .padding(.horizontal, Space.xs)
            .glassEffect(.regular.interactive(), in: .capsule)
            .contentShape(.capsule)
            // Absorb taps on disabled buttons so double-tapping them doesn't zoom the image behind.
            .onTapGesture {}
        }
        .background {
            Button("Zoom In") { zoomIn?() }
                .keyboardShortcut(shortcuts ? KeyboardShortcut("+", modifiers: .command) : nil)
                .disabled(zoomIn == nil)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private func button(_ title: String, symbol: String, key: KeyEquivalent, action: (() -> Void)?) -> some View {
        Button {
            Haptics.tap()
            action?()
        } label: {
            Image(systemName: symbol)
                #if os(iOS)
                .font(.system(size: Size.iconFont, weight: .medium))
                #else
                .font(.system(size: Size.iconFont))
                #endif
                .frame(width: Size.iconButton, height: Size.iconButton)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(action == nil ? .tertiary : .primary)
        .disabled(action == nil)
        .keyboardShortcut(shortcuts ? KeyboardShortcut(key, modifiers: .command) : nil)
        .help(title)
        .accessibilityLabel(title)
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
