import SwiftUI

/// A square thumbnail: the bytes it carries, or the file fetched from the host.
struct MediaThumb: View {
    let item: MediaItem
    let host: Host?
    @State private var image: PlatformImage?
    @State private var failed = false

    init(item: MediaItem, host: Host?) {
        self.item = item
        self.host = host
        _image = State(initialValue: RemoteImageLoader.cached(item, host: host))
    }

    var body: some View {
        Theme.fill
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                if let image {
                    Image(platformImage: image).resizable().scaledToFill()
                        .transition(.opacity)
                } else if failed {
                    Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.tertiary)
                } else {
                    Loading(size: .small)
                }
            }
            .clipShape(.card)
            .overlay {
                RoundedRectangle.card
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
            }
            .animation(Motion.quick, value: image != nil)
            .task(id: item.id) { await load() }
            .accessibilityLabel(item.direction == .sent ? "Image you sent" : "Image")
    }

    /// The image's own shape, kept between a portrait and a wide panorama; square while loading.
    private var aspect: CGFloat {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return 1 }
        return min(max(size.width / size.height, 0.5), 2)
    }

    /// Shows the cached copy first, then the file again if it changed since.
    private func load() async {
        let fresh = await RemoteImageLoader.image(for: item, host: host)
        if let fresh, fresh !== image { image = fresh }
        failed = image == nil
    }
}

/// An image the agent showed, whole: its own shape, as wide as the reply allows.
struct MediaPreview: View {
    let item: MediaItem
    let host: Host?
    @State private var image: PlatformImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                let aspect = image.size.height > 0 ? image.size.width / image.size.height : 1
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(aspect, contentMode: .fit)
                    .frame(maxWidth: min(image.size.width, Size.mediaPreviewMaxWidth, Size.mediaPreviewMaxHeight * aspect))
                    .clipShape(.rounded(Radius.m))
                    .overlay {
                        RoundedRectangle.rounded(Radius.m)
                            .strokeBorder(Theme.hairline, lineWidth: 0.5)
                    }
                    .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
                    .transition(.opacity)
            } else if !failed {
                Loading(size: .small)
                    .frame(width: 44, height: 44)
            }
        }
        .animation(Motion.quick, value: image != nil)
        .task(id: item.id) {
            let fresh = await RemoteImageLoader.image(for: item, host: host)
            if let fresh, fresh !== image { image = fresh }
            failed = image == nil
        }
        .accessibilityLabel("Image")
    }
}

/// One image at full size: pinch, double-tap or the zoom buttons.
struct MediaViewer: View {
    let item: MediaItem
    let host: Host?
    /// Room around the image at fit size, more where controls float over it.
    var inset: CGFloat = Space.l
    @State private var image: PlatformImage?

    var body: some View {
        Group {
            if let image {
                ZoomableImage(image: image, inset: inset)
                    .contextMenu {
                        Button("Copy Image", systemImage: "doc.on.doc") { Pasteboard.setImage(image) }
                            .tint(.primary)
                    }
            } else {
                Loading()
            }
        }
        .fillsCanvas()
        .navigationTitle(item.path.map { ($0 as NSString).lastPathComponent } ?? (item.direction == .sent ? "Sent" : "Received"))
        .task(id: item.id) {
            image = RemoteImageLoader.cached(item, host: host)
            image = await RemoteImageLoader.image(for: item, host: host)
        }
    }
}

extension RemoteImageLoader {
    /// A message's image: decoded when it came inline, else fetched from the host.
    /// An image left on the host in earlier history is fetched here, when its row shows.
    static func image(for item: MediaItem, host: Host?) async -> PlatformImage? {
        switch item.source {
        case .inline(let data):
            if let hit = cached(item, host: host) { return hit }
            guard let data = await TranscriptImage.resolve(data, host: host) else { return nil }
            return inlineImage(data, key: item.id)
        case .file(let path):
            guard let host else { return nil }
            return await image(at: path, on: host)
        case .original(let path, let copy):
            if let hit = cached(item, host: host) { return hit }
            guard let copy = await TranscriptImage.resolve(copy, host: host) else { return nil }
            guard let host else { return inlineImage(copy, key: item.id) }
            return await original(at: path, copy: copy, key: item.id, on: host)
        }
    }
}
