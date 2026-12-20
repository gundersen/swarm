import SwiftUI
import MarkdownUI
#if os(macOS)
import AppKit
#endif

/// One item of a view's right-click or long-press menu (or a submenu when `children` is non-empty).
struct MenuAction: Identifiable {
    let id = UUID()
    let title: String
    let symbol: String
    var destructive = false
    var children: [MenuAction] = []
    let action: () -> Void

    init(_ title: String, symbol: String, destructive: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.destructive = destructive
        self.action = action
    }

    init(_ title: String, symbol: String, children: [MenuAction]) {
        self.title = title
        self.symbol = symbol
        self.children = children
        self.action = {}
    }
}

extension View {
    /// A menu on right-click or long-press, built when it opens.
    ///
    /// On the Mac, selectable text takes a right-click for its own menu, whose Copy only copies a
    /// selection, so a message's menu never showed. There the menu is shown from the window's
    /// right-clicks instead, ahead of the text: the innermost menu under the pointer first, then
    /// the ones around it, under a Copy for the selected text when there is any.
    func menu(_ items: @escaping () -> [MenuAction]) -> some View {
        #if os(macOS)
        modifier(MenuRegionModifier(items: items, highlights: true))
        #else
        contextMenu {
            MenuActionList(items: items())
        }
        #endif
    }

    /// Same as `menu(_:)`, with a custom lifted preview on iPhone and iPad so transparent or
    /// tall messages frame cleanly in a bounded card instead of floating over the composer.
    @ViewBuilder
    func menu<Preview: View>(enabled: Bool = true,
                             _ items: @escaping () -> [MenuAction],
                             @ViewBuilder preview: () -> Preview) -> some View {
        if enabled {
            #if os(macOS)
            modifier(MenuRegionModifier(items: items, highlights: true))
            #else
            contextMenu {
                MenuActionList(items: items())
            } preview: {
                preview()
            }
            #endif
        } else {
            self
        }
    }

    /// A right-click menu on the Mac only, for a part of a view, such as a code block, whose
    /// long-press on iPhone and iPad belongs to the message around it.
    @ViewBuilder
    func macMenu(_ items: @escaping () -> [MenuAction]) -> some View {
        #if os(macOS)
        modifier(MenuRegionModifier(items: items, highlights: false))
        #else
        self
        #endif
    }
}

#if !os(macOS)
private struct MenuActionList: View {
    let items: [MenuAction]

    var body: some View {
        ForEach(items) { item in
            if item.children.isEmpty {
                if item.destructive {
                    // Explicit tint so ancestor tints (app accent or selectableTextTint) never recolor menu symbols.
                    Button(item.title, systemImage: item.symbol, role: .destructive, action: item.action)
                        .tint(Theme.destructive)
                } else {
                    Button(item.title, systemImage: item.symbol, action: item.action)
                        .tint(.primary)
                }
            } else {
                Menu(item.title, systemImage: item.symbol) {
                    MenuActionList(items: item.children)
                }
                .tint(.primary)
            }
        }
    }
}
#endif

/// Streamlined copy and share menu for a message: top-level Copy (rich text with plain-text
/// fallback), a compact Copy As submenu, and an optional Share submenu (Save to Files / Share Sheet).
enum MessageCopy {
    static func items(_ markdown: String,
                      copyAsImage: (() -> Void)? = nil,
                      shareAsImage: (() -> Void)? = nil,
                      shareAsMarkdown: (() -> Void)? = nil) -> [MenuAction] {
        var copyAs: [MenuAction] = [
            MenuAction("Plain Text", symbol: "doc.plaintext") { Pasteboard.string = plainText(markdown) },
            MenuAction("Markdown", symbol: "text.document") { Pasteboard.string = markdown },
        ]
        if let copyAsImage {
            copyAs.append(MenuAction("Image", symbol: "photo", action: copyAsImage))
        }
        var actions: [MenuAction] = [
            MenuAction("Copy", symbol: "doc.on.doc") { Pasteboard.setMarkdownRichText(markdown) },
            MenuAction("Copy As", symbol: "square.on.square", children: copyAs),
        ]
        var share: [MenuAction] = []
        if let shareAsImage {
            share.append(MenuAction("Image…", symbol: "photo", action: shareAsImage))
        }
        if let shareAsMarkdown {
            share.append(MenuAction("Markdown…", symbol: "text.document", action: shareAsMarkdown))
        }
        if share.count == 1, let single = share.first {
            actions.append(MenuAction("Share…", symbol: "square.and.arrow.up", action: single.action))
        } else if !share.isEmpty {
            actions.append(MenuAction("Share", symbol: "square.and.arrow.up", children: share))
        }
        return actions
    }

    /// One line of at most 50 characters, cut in the middle, where a path's least telling part is.
    static func shortened(_ text: String) -> String {
        let line = text.components(separatedBy: .newlines).first ?? text
        if line.count > 50 { return String(line.prefix(22)) + "…" + String(line.suffix(27)) }
        return line == text ? line : line + "…"
    }

    /// The text as it reads, without Markdown's marks.
    static func plainText(_ markdown: String) -> String {
        MarkdownContent(markdown).renderPlainText().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

#if os(macOS)
/// Whether the pointer is over a view, as SwiftUI's hover sees it: never for a view that's hidden,
/// see-through or behind another, which a menu region's bounds alone can't tell.
private final class Hovered { var isOn = false }

/// Whether the view's menu is open, for its highlight.
@MainActor @Observable private final class MenuOpen { var isOn = false }

private struct MenuRegionModifier: ViewModifier {
    let items: () -> [MenuAction]
    /// A soft ground behind the view while its menu is open, so you see what the menu is for.
    let highlights: Bool
    @State private var hovered = Hovered()
    @State private var open = MenuOpen()

    func body(content: Content) -> some View {
        content
            .background {
                if highlights {
                    RoundedRectangle.rounded(Radius.s)
                        .fill(Color.primary.opacity(open.isOn ? 0.06 : 0))
                        .padding(-Space.s)
                        .animation(Motion.quick, value: open.isOn)
                }
            }
            .background(MenuRegion(items: items, hovered: hovered, open: highlights ? open : nil))
            .onHover { hovered.isOn = $0 }
    }
}

/// Where a view's menu applies: its own bounds, out of hit testing so it never takes a click.
private struct MenuRegion: NSViewRepresentable {
    let items: () -> [MenuAction]
    let hovered: Hovered
    let open: MenuOpen?

    func makeNSView(context: Context) -> RegionView {
        let view = RegionView()
        view.items = items
        view.hovered = hovered
        view.open = open
        return view
    }

    func updateNSView(_ view: RegionView, context: Context) {
        view.items = items
        view.hovered = hovered
        view.open = open
    }

    final class RegionView: NSView {
        var items: () -> [MenuAction] = { [] }
        fileprivate var hovered = Hovered()
        fileprivate var open: MenuOpen?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { MenuRegions.remove(self) } else { MenuRegions.add(self) }
        }
    }
}

/// Every menu region on screen, and the one watch on right-clicks that shows them.
@MainActor private enum MenuRegions {
    private static var regions: [ObjectIdentifier: Weak] = [:]
    private static var monitor: Any?

    private struct Weak { weak var view: MenuRegion.RegionView? }

    static func add(_ view: MenuRegion.RegionView) {
        regions[ObjectIdentifier(view)] = Weak(view: view)
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { event in
            let rightClick = event.type == .rightMouseDown || event.modifierFlags.contains(.control)
            return rightClick && show(for: event) ? nil : event
        }
    }

    static func remove(_ view: MenuRegion.RegionView) {
        regions[ObjectIdentifier(view)] = nil
        regions = regions.filter { $0.value.view != nil }
    }

    /// Shows the menus under the click, innermost first: those whose view the pointer is over,
    /// not views kept behind another. False when none has an item, nor is there a selection to copy.
    private static func show(for event: NSEvent) -> Bool {
        let hits = regions.values.compactMap(\.view).filter { view in
            guard view.window === event.window, view.hovered.isOn, !view.isHiddenOrHasHiddenAncestor else { return false }
            return view.visibleRect.contains(view.convert(event.locationInWindow, from: nil))
        }
        .sorted { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
        guard let innermost = hits.first else { return false }
        let sections = hits.map { $0.items() }.filter { !$0.isEmpty }
        let copy = copySelection()
        guard copy != nil || !sections.isEmpty else { return false }
        let menu = NSMenu()
        menu.autoenablesItems = false
        if let copy {
            menu.addItem(copy)
            if !sections.isEmpty { menu.addItem(.separator()) }
        }
        for (i, section) in sections.enumerated() {
            if i > 0 { menu.addItem(.separator()) }
            for item in section { menu.addItem(MenuItem(item)) }
        }
        // The innermost view that highlights, such as the message around a table or code block.
        let lit = hits.first { $0.open != nil }?.open
        lit?.isOn = true
        // Next turn of the run loop, so the highlight draws before the menu takes over.
        DispatchQueue.main.async {
            NSMenu.popUpContextMenu(menu, with: event, for: innermost)
            lit?.isOn = false
        }
        return true
    }

    /// Copy for text selected in the window, as the text's own menu would have offered.
    private static func copySelection() -> NSMenuItem? {
        let item = NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        guard let target = NSApp.target(forAction: #selector(NSText.copy(_:)), to: nil, from: item) as AnyObject? else { return nil }
        if let text = target as? NSTextView, text.selectedRange().length == 0 { return nil }
        if let validating = target as? NSUserInterfaceValidations, !validating.validateUserInterfaceItem(item) { return nil }
        item.target = target
        return item
    }

    /// A menu item that runs a `MenuAction`, or opens a submenu when `children` is non-empty.
    private final class MenuItem: NSMenuItem {
        private let run: () -> Void

        init(_ item: MenuAction) {
            run = item.action
            super.init(title: item.title, action: item.children.isEmpty ? #selector(runAction) : nil, keyEquivalent: "")
            if item.children.isEmpty {
                target = self
            } else {
                let sub = NSMenu()
                sub.autoenablesItems = false
                for child in item.children { sub.addItem(MenuItem(child)) }
                submenu = sub
            }
            image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
        }

        required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        @objc private func runAction() { run() }
    }
}
#endif
