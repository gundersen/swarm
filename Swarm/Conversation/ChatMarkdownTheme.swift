import SwiftUI
import MarkdownUI

extension MarkdownUI.Theme {
    /// Markdown for replies: the shared prose style a size under documents, with wide
    /// tables spreading past the reading column. Built once per text zoom.
    @MainActor static var chat: MarkdownUI.Theme {
        let factor = TextZoom.shared.factor
        if let theme = chatThemes[factor] { return theme }
        let theme = prose(body: ChatStyle.bodySize, headings: 0.55, wideTables: true)
        chatThemes[factor] = theme
        return theme
    }

    @MainActor private static var chatThemes: [CGFloat: MarkdownUI.Theme] = [:]
}

/// How far past each side of the reading column the window has room, for wide tables to spread into.
/// Held as a reference type so width changes only redraw `WideTable` instances, never `ThreadList` or text rows.
@MainActor @Observable
final class ThreadLayout {
    var overhang: CGFloat = 0
}

/// A table at its natural width: at the column's left edge when it fits, else centered in the
/// room beside the column, scrolling sideways past the window's margins.
struct WideTable<Content: View>: View {
    var menuContent: MarkdownContent? = nil
    var menuTextSize: CGFloat = 0
    @ViewBuilder var content: Content
    @Environment(ThreadLayout.self) private var layout: ThreadLayout?
    @State private var natural: CGFloat = 0
    @State private var column: CGFloat = 0

    var body: some View {
        let overhang = layout?.overhang ?? 0
        let full = column + overhang * 2
        let lead = natural <= column ? overhang : max((full - natural) / 2, 0)
        let trail = natural <= column ? overhang : lead
        let scroll = ScrollView(.horizontal, showsIndicators: false) {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { natural = $0 }
                .padding(.leading, lead + Space.s)
                .padding(.trailing, trail + Space.s)
                .padding(.vertical, Space.s)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)

        #if os(macOS)
        scroll
            .padding(.vertical, -Space.s)
            .padding(.horizontal, -(overhang + Space.s))
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { column = $0 }
        #else
        // On iOS/iPadOS, a contextMenu inside a ScrollView loses to the outer row's contextMenu;
        // placing it on a wrapper outside the ScrollView (before the negative overhang padding)
        // keeps table menus working across the full overhanging width.
        ZStack(alignment: .leading) { scroll }
            .contentShape(Rectangle())
            .modifier(OptionalTableMenu(content: menuContent, textSize: menuTextSize))
            .padding(.vertical, -Space.s)
            .padding(.horizontal, -(overhang + Space.s))
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { column = $0 }
        #endif
    }
}

#if !os(macOS)
private struct OptionalTableMenu: ViewModifier {
    let content: MarkdownContent?
    let textSize: CGFloat

    @ViewBuilder func body(content view: Content) -> some View {
        if let content {
            view.tableMenu(content, textSize: textSize)
        } else {
            view
        }
    }
}
#endif
