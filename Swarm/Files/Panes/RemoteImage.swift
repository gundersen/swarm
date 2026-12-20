import SwiftUI
import MarkdownUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// An image tapped in a Markdown document, shown in the full-size zoom and share preview.
struct MarkdownPreviewImage: Identifiable {
    enum Source {
        case remoteFile(host: Host, path: String)
        case web(url: URL, data: Data)
    }

    let id: String
    let title: String
    let image: PlatformImage
    let source: Source

    /// Ensures the shared filename carries an image extension so Share Sheet and Photos recognize it.
    nonisolated static func shareFilename(title: String, fallbackExtension: String = "png") -> String {
        let base = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return "image.\(fallbackExtension)" }
        let ext = (base as NSString).pathExtension
        return ext.isEmpty ? "\(base).\(fallbackExtension)" : base
    }
}

/// Loads markdown images with file paths from the host over SFTP. MarkdownUI asks for images
/// from its views' bodies, on the main actor, but its protocol predates actor isolation.
@MainActor
struct RemoteImageProvider: @preconcurrency ImageProvider {
    let host: Host
    var onOpen: ((MarkdownPreviewImage) -> Void)? = nil

    func makeImage(url: URL?) -> some View {
        Group {
            if let url, url.isFileURL {
                RemoteImage(host: host, path: url.path, onOpen: onOpen)
            } else if let url, url.scheme == "https" || url.scheme == "http" {
                WebMarkdownImage(url: url, onOpen: onOpen)
            } else {
                DefaultImageProvider.default.makeImage(url: url)
            }
        }
        .modifier(ImageWidth(width: url?.fragment.flatMap(ImageWidth.parse)))
    }
}

/// The width an <img> asked for: a share of the text column, or points.
struct ImageWidth: ViewModifier {
    enum Width { case share(CGFloat), points(CGFloat) }
    let width: Width?
    @Environment(\.markdownColumnWidth) private var column

    nonisolated static func parse(_ fragment: String) -> Width? {
        guard fragment.hasPrefix("width=") else { return nil }
        let value = fragment.dropFirst("width=".count)
        if value.hasSuffix("pct"), let n = Double(value.dropLast(3)) { return .share(n / 100) }
        if let n = Double(value.replacingOccurrences(of: "px", with: "")) { return .points(n) }
        return nil
    }

    func body(content: Content) -> some View {
        switch width {
        case .share(let share) where column > 0: content.frame(width: (column * share).rounded(.down))
        case .points(let points): content.frame(maxWidth: points)
        default: content
        }
    }
}

extension EnvironmentValues {
    /// The markdown text column's width, for images sized as a share of it.
    @Entry var markdownColumnWidth: CGFloat = 0
}

struct RemoteImage: View {
    let host: Host
    let path: String
    var onOpen: ((MarkdownPreviewImage) -> Void)? = nil
    @State private var image: PlatformImage?
    @State private var failed = false

    private var name: String { (path as NSString).lastPathComponent }

    var body: some View {
        Group {
            if let image {
                let rendered = Image(platformImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle.rounded(Radius.xs))
                if let onOpen {
                    Button {
                        Haptics.tap()
                        onOpen(MarkdownPreviewImage(id: path, title: name, image: image, source: .remoteFile(host: host, path: path)))
                    } label: {
                        rendered.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open \(name)")
                } else {
                    rendered
                }
            } else if failed {
                Label(name, systemImage: "photo")
                    .font(.footnote).foregroundStyle(.tertiary)
            } else {
                RoundedRectangle.rounded(Radius.xs).fill(Theme.surface).frame(height: 120)
                    .overlay { Loading(size: .small) }
            }
        }
        .tint(Theme.accent)
        .menu {
            guard let image else { return [] }
            var actions = [MenuAction("Copy Image", symbol: "doc.on.doc") { Pasteboard.setImage(image) }]
            if let onOpen {
                actions.insert(MenuAction("Preview", symbol: "arrow.up.left.and.arrow.down.right") {
                    onOpen(MarkdownPreviewImage(id: path, title: name, image: image, source: .remoteFile(host: host, path: path)))
                }, at: 0)
            }
            return actions
        }
        .task(id: path) {
            image = await RemoteImageLoader.image(at: path, on: host)
            failed = image == nil
        }
    }
}

/// Loads an HTTP(S) image in Markdown so tapping it opens the same zoom and share preview.
private struct WebMarkdownImage: View {
    let url: URL
    var onOpen: ((MarkdownPreviewImage) -> Void)? = nil
    @State private var image: PlatformImage?
    @State private var data: Data?
    @State private var failed = false

    private var name: String {
        let last = url.lastPathComponent
        return last.isEmpty || last == "/" ? "Image" : last
    }

    var body: some View {
        Group {
            if let image, let data {
                let rendered = Image(platformImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle.rounded(Radius.xs))
                if let onOpen {
                    Button {
                        Haptics.tap()
                        onOpen(MarkdownPreviewImage(id: url.absoluteString, title: name, image: image, source: .web(url: url, data: data)))
                    } label: {
                        rendered.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open \(name)")
                } else {
                    rendered
                }
            } else if failed {
                Label(name, systemImage: "photo")
                    .font(.footnote).foregroundStyle(.tertiary)
            } else {
                RoundedRectangle.rounded(Radius.xs).fill(Theme.surface).frame(height: 120)
                    .overlay { Loading(size: .small) }
            }
        }
        .tint(Theme.accent)
        .menu {
            guard let image else { return [] }
            var actions = [MenuAction("Copy Image", symbol: "doc.on.doc") { Pasteboard.setImage(image) }]
            if let onOpen, let data {
                actions.insert(MenuAction("Preview", symbol: "arrow.up.left.and.arrow.down.right") {
                    onOpen(MarkdownPreviewImage(id: url.absoluteString, title: name, image: image, source: .web(url: url, data: data)))
                }, at: 0)
            }
            return actions
        }
        .task(id: url) {
            guard let (bytes, _) = try? await URLSession.shared.data(from: url),
                  let decoded = PlatformImage(data: bytes) else {
                failed = true
                return
            }
            data = bytes
            image = decoded
        }
    }
}

/// Full-size preview for an image tapped in a Markdown document, with pinch/double-tap zoom,
/// share sheet, copy, save, and left/right stepping across all images in the document.
struct MarkdownImagePreview: View {
    let initial: MarkdownPreviewImage
    /// All resolved file image paths in the document, for left/right arrow stepping.
    var allPaths: [String] = []
    var host: Host? = nil
    var onClose: () -> Void

    @State private var current: MarkdownPreviewImage?
    @State private var shareData: Data?
    @State private var shareURL: URL?

    private var item: MarkdownPreviewImage { current ?? initial }

    var body: some View {
        #if os(iOS)
        NavigationStack {
            ZoomableImage(image: item.image)
                .id(item.id)
                .fillsCanvas()
                .navigationTitle(item.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(action: onClose) { Image(systemName: "xmark") }
                            .keyboardShortcut(.cancelAction)
                            .accessibilityLabel("Close")
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        if let shareURL {
                            ShareLink(item: shareURL) { Image(systemName: "square.and.arrow.up") }
                                .accessibilityLabel("Share Image")
                        } else {
                            Button {} label: { Image(systemName: "square.and.arrow.up") }
                                .disabled(true)
                                .accessibilityLabel("Share Image")
                        }
                        Menu {
                            Button("Copy Image", systemImage: "doc.on.doc") { copyImage() }
                            if let shareURL {
                                Button("Save to Photos", systemImage: "photo.badge.arrow.down") {
                                    Task {
                                        await PhotoLibrary.save([shareURL])
                                        Haptics.success()
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .menuIndicator(.hidden)
                        .accessibilityLabel("More")
                    }
                }
        }
        .background { arrowKeys }
        .task(id: item.id) { await prepareShare() }
        #else
        ZoomableImage(image: item.image, inset: 68)
            .id(item.id)
            .fillsCanvas()
            .overlay(alignment: .top) {
                HStack(spacing: Space.m) {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 36, height: 36)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Close")
                    .accessibilityLabel("Close")
                    Spacer(minLength: 0)
                    Text(item.title)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, Space.l)
                        .frame(height: 36)
                        .glassEffect(.regular, in: .capsule)
                    Spacer(minLength: 0)
                    HStack(spacing: Space.s) {
                        if let shareURL {
                            ShareLink(item: shareURL) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 15, weight: .medium))
                                    .frame(width: 36, height: 36)
                                    .glassEffect(.regular.interactive(), in: .circle)
                            }
                            .buttonStyle(.plain)
                            .help("Share Image")
                            .accessibilityLabel("Share Image")
                        }
                        Menu {
                            Button("Copy Image", systemImage: "doc.on.doc") { copyImage() }
                            if let shareData {
                                Button("Open in Preview", systemImage: "arrow.up.forward.app") {
                                    ImageFiles.openInPreview(shareData, name: MarkdownPreviewImage.shareFilename(title: item.title))
                                }
                                Button("Save…", systemImage: "arrow.down.circle") {
                                    let name = MarkdownPreviewImage.shareFilename(title: item.title)
                                    let ext = (name as NSString).pathExtension.lowercased()
                                    ThreadExport.export(shareData, suggestedName: name, contentType: UTType(filenameExtension: ext) ?? .png)
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 15, weight: .medium))
                                .frame(width: 36, height: 36)
                                .glassEffect(.regular.interactive(), in: .circle)
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("More")
                        .accessibilityLabel("More")
                    }
                }
                .padding(Space.l)
            }
            .background { arrowKeys }
            .task(id: item.id) { await prepareShare() }
        #endif
    }

    @ViewBuilder private var arrowKeys: some View {
        if allPaths.count > 1, host != nil {
            Group {
                Button("Previous Image") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("Next Image") { step(1) }.keyboardShortcut(.rightArrow, modifiers: [])
            }
            .opacity(0)
            .accessibilityHidden(true)
        }
    }

    private func step(_ by: Int) {
        guard let host,
              let index = allPaths.firstIndex(of: item.id),
              allPaths.indices.contains(index + by) else { return }
        let nextPath = allPaths[index + by]
        Task {
            guard let nextImage = await RemoteImageLoader.image(at: nextPath, on: host) else { return }
            let name = (nextPath as NSString).lastPathComponent
            current = MarkdownPreviewImage(id: nextPath, title: name, image: nextImage, source: .remoteFile(host: host, path: nextPath))
        }
    }

    private func prepareShare() async {
        shareData = nil
        shareURL = nil
        let target = item
        var bytes: Data?
        switch target.source {
        case .remoteFile(let host, let path):
            bytes = try? await RemoteFiles.readData(path, on: host)
        case .web(_, let data):
            bytes = data
        }
        guard !Task.isCancelled else { return }
        let fallbackPNG = bytes == nil
        let resolved = bytes ?? Self.pngData(for: target.image)
        guard let resolved else { return }
        let name = fallbackPNG
            ? "\((target.title as NSString).deletingPathExtension.isEmpty ? "image" : (target.title as NSString).deletingPathExtension).png"
            : MarkdownPreviewImage.shareFilename(title: target.title)
        shareData = resolved
        shareURL = TemporaryFiles.write(resolved, named: name, folder: "ImagePreview")
    }

    private func copyImage() {
        if let shareData {
            let ext = (MarkdownPreviewImage.shareFilename(title: item.title) as NSString).pathExtension.lowercased()
            Pasteboard.setImage(shareData, ext: ext)
        } else {
            Pasteboard.setImage(item.image)
        }
        Haptics.success()
    }

    private static func pngData(for image: PlatformImage) -> Data? {
        #if os(iOS)
        image.pngData()
        #else
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
        #endif
    }
}
