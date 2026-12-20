import SwiftUI

/// Spacing, radii and motion, shared by every screen. Change a value here, not in views.
enum Space {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    /// Between s and m: a bubble's or a button's vertical padding.
    static let sm: CGFloat = 10
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    /// Between rows of a list or messages in a conversation.
    static let row: CGFloat = 14
    /// Side margin of reading content.
    static let gutter: CGFloat = 20
    /// Widest a column of text gets, for comfortable reading on iPad.
    static let readable: CGFloat = 760
}

enum Radius {
    /// Small image previews: a link's image, a file's.
    static let xs: CGFloat = 6
    static let s: CGFloat = 10
    /// An attachment's thumbnail in the composer.
    static let thumbnail: CGFloat = 12
    static let m: CGFloat = 16
    /// A card: an empty state's, a prompt's.
    static let card: CGFloat = 18
    static let l: CGFloat = 22
    /// The composer and other floating input surfaces.
    static let field: CGFloat = 26
}

/// Fixed sizes of controls.
enum Size {
    /// An icon button in a panel's header or a floating bar: the toolbar's own size.
    #if os(iOS)
    static let iconButton: CGFloat = 44
    /// The symbol in an icon button.
    static let iconFont: CGFloat = 18
    #else
    static let iconButton: CGFloat = 36
    /// The symbol in an icon button.
    static let iconFont: CGFloat = 15
    #endif
    /// The strip above each pane of a split, naming its session.
    static let paneHeader: CGFloat = 32
    /// The column a list row's leading icon sits in, so the titles line up.
    static let rowIcon: CGFloat = 22
    /// The icon column in a menu or popover row.
    static let menuIcon: CGFloat = 18
    /// The icon column in a conversation's steps and summaries.
    static let stepIcon: CGFloat = 16
    /// An image you sent, as a thumbnail in your message.
    static let sentThumbnail: CGFloat = 132
    /// The widest your message's bubble gets.
    static let userBubbleMaxWidth: CGFloat = 620
    /// An image in a message, at most.
    static let mediaPreviewMaxWidth: CGFloat = 560
    static let mediaPreviewMaxHeight: CGFloat = 320
}

/// Column and panel sizes of the window's layout.
enum ColumnLayout {
    /// The sessions sidebar: narrower on iPhone and iPad, where it sits beside a session on a
    /// smaller screen and iPadOS keeps it at its ideal width.
    #if os(iOS)
    static let sidebarMinWidth: CGFloat = 270
    static let sidebarIdealWidth: CGFloat = 300
    static let sidebarMaxWidth: CGFloat = 400
    #else
    static let sidebarMinWidth: CGFloat = 300
    static let sidebarIdealWidth: CGFloat = 340
    static let sidebarMaxWidth: CGFloat = 420
    #endif
    /// The session's column on the Mac.
    static let detailMinWidth: CGFloat = 360
    static let detailIdealWidth: CGFloat = 720
    /// The files panel beside a session (the inspector column).
    static let panelMinWidth: CGFloat = 320
    static let panelIdealWidth: CGFloat = 560
    static let panelMaxWidth: CGFloat = 1400
    /// The pins panel holds short messages, so it goes narrower than the files.
    static let pinsMinWidth: CGFloat = 240
    static let pinsIdealWidth: CGFloat = 360
    /// A panel narrower than this was squeezed by the window, not set by the user, so the width isn't saved.
    static let panelSavedMinWidth = 330
    /// Narrower regular-width windows (iPad portrait, Split View, Duo) float the sidebar over the
    /// session instead of tiling beside it. Wide iPad landscape still floats on edge swipe.
    static let sidebarOverlayBreakpoint: CGFloat = 1060
    /// Narrower windows tuck the sidebar away while the files panel is open.
    static let sidebarTuckBreakpoint: CGFloat = 1180
    /// The session list slid over a session at phone width: at most this wide, leaving `drawerSessionPeek` in view.
    static let drawerMaxWidth: CGFloat = 440
    static let drawerSessionPeek: CGFloat = 64
}

/// The app's animations: crisp, critically damped, with no bounce.
enum Motion {
    static let quick = Animation.smooth(duration: 0.18)
    static let gentle = Animation.smooth(duration: 0.28)
    /// New content, such as a message or a row, fades in and moves up 8pt.
    static var appear: AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity)
    }
}

extension Shape where Self == RoundedRectangle {
    /// A rounded rectangle with the app's continuous corners.
    static func rounded(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    /// A card's shape: an empty state's, a prompt's.
    static var card: RoundedRectangle { rounded(Radius.card) }
}
