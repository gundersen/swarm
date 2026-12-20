import SwiftUI

/// Where the composer goes on a device folded part way like a book: wholly below the crease
/// when there's room above the keyboard, otherwise wholly above it, never on it.
struct CreaseFit: Equatable {
    var maxHeight: CGFloat?
    var lift: CGFloat = 0
    /// The composer as one row, to fit the strip below the crease.
    var compact = false

    init() {}

    /// The conversation's height, its bottom safe area (the keyboard's, while it's up) and the crease.
    /// Stores height rather than full global frame so horizontal sidebar slides never re-evaluate the conversation.
    struct Area: Equatable {
        var height: CGFloat = 0
        var safeBottom: CGFloat = 0
        var fold: CGRect?
    }

    /// Width of the trailing panel so its leading divider lands on a vertical book-mode fold.
    /// Nil when there is no active vertical crease splitting the window into two usable halves.
    static func bookPanelWidth(windowWidth: CGFloat, verticalFold: CGRect?) -> CGFloat? {
        guard let fold = verticalFold,
              fold.height > fold.width,
              fold.minX > 0, fold.maxX < windowWidth else { return nil }
        let trailing = (windowWidth - fold.midX).rounded()
        guard trailing >= 180, windowWidth - trailing >= 180 else { return nil }
        return trailing
    }

    #if os(iOS)
    static func area(_ proxy: GeometryProxy) -> Area {
        var fold: CGRect?
        if #available(iOS 27.1, *) {
            fold = proxy.reservedRegions(kind: .division)
                .first(where: { $0.isActive && $0.frame.width > $0.frame.height })?.frame
        }
        return Area(height: proxy.size.height, safeBottom: proxy.safeAreaInsets.bottom, fold: fold)
    }

    /// Trailing panel width aligned to the active vertical book-mode fold on a foldable device.
    static func bookPanelWidth(_ proxy: GeometryProxy) -> CGFloat? {
        guard #available(iOS 27.1, *) else { return nil }
        let verticalFold = proxy.reservedRegions(kind: .division)
            .first(where: { $0.isActive && $0.frame.height > $0.frame.width })?.frame
        return bookPanelWidth(windowWidth: proxy.size.width, verticalFold: verticalFold)
    }

    init(_ space: Area) {
        guard let fold = space.fold else { return }
        let bottom = space.height - space.safeBottom
        guard fold.minY < bottom, fold.maxY > 0 else { return }
        let below = bottom - fold.maxY - Space.s
        if below >= 60 {
            maxHeight = below
            compact = true
        } else {
            lift = bottom - fold.minY + Space.s
        }
    }
    #endif
}
