import SwiftUI
import Observation
import MarkdownUI
import ImageIO
import UniformTypeIdentifiers

/// Multi-select state for picking a series of blocks in a Markdown preview to copy or export.
@MainActor
@Observable
final class MarkdownBlockSelection {
    var isActive = false
    var selected: Set<Int> = []
    /// The last individually toggled block, used as the start of a Shift-click range.
    var anchorID: Int?

    var count: Int { selected.count }

    func begin(with id: Int? = nil) {
        isActive = true
        if let id {
            selected = [id]
            anchorID = id
        } else {
            selected = []
            anchorID = nil
        }
    }

    func toggle(_ id: Int, in blocks: [MarkdownBlock], extendingRange: Bool = false) {
        if extendingRange, let anchorID,
           let from = blocks.firstIndex(where: { $0.id == anchorID }),
           let to = blocks.firstIndex(where: { $0.id == id }) {
            let range = min(from, to)...max(from, to)
            for block in blocks[range] { selected.insert(block.id) }
            return
        }
        if selected.contains(id) {
            selected.remove(id)
        } else {
            selected.insert(id)
        }
        anchorID = id
    }

    func selectAll(in blocks: [MarkdownBlock]) {
        selected = Set(blocks.map(\.id))
        anchorID = blocks.last?.id
    }

    /// Applies a drag from `startID` to `endID` over `base` (the selection before the drag began).
    /// Blocks inside the dragged range are added or removed while blocks outside keep their `base`
    /// state, so pulling back mid-drag undoes an overshoot cleanly.
    func applyDrag(from startID: Int, to endID: Int, in blocks: [MarkdownBlock], base: Set<Int>, adding: Bool) {
        guard let from = blocks.firstIndex(where: { $0.id == startID }),
              let to = blocks.firstIndex(where: { $0.id == endID }) else { return }
        let range = min(from, to)...max(from, to)
        var next = base
        for block in blocks[range] {
            if adding { next.insert(block.id) } else { next.remove(block.id) }
        }
        selected = next
    }

    func clear() {
        isActive = false
        selected = []
        anchorID = nil
    }

    func ordered(in blocks: [MarkdownBlock]) -> [MarkdownBlock] {
        blocks.filter { selected.contains($0.id) }
    }
}

/// Tracks block vertical bounds and active drag-to-select state without triggering SwiftUI redraws.
@MainActor
final class MarkdownDragTracker {
    var frames: [Int: ClosedRange<CGFloat>] = [:]
    var startID: Int?
    var snapshot: Set<Int> = []
    var adding = true
    var lastHoverID: Int?

    func reset() {
        startID = nil
        snapshot = []
        adding = true
        lastHoverID = nil
    }

    func blockID(at y: CGFloat, in blocks: [MarkdownBlock], clamped: Bool, tolerance: CGFloat = 16) -> Int? {
        let positioned: [(id: Int, range: ClosedRange<CGFloat>)] = blocks.compactMap { block in
            guard let range = frames[block.id] else { return nil }
            return (block.id, range)
        }
        guard let first = positioned.first, let last = positioned.last else { return nil }
        if let hit = positioned.first(where: { $0.range.contains(y) }) {
            return hit.id
        }
        if y < first.range.lowerBound {
            return (clamped || first.range.lowerBound - y <= tolerance) ? first.id : nil
        }
        if y > last.range.upperBound {
            return (clamped || y - last.range.upperBound <= tolerance) ? last.id : nil
        }
        guard let nearest = positioned.min(by: { a, b in
            distance(from: y, to: a.range) < distance(from: y, to: b.range)
        }) else { return nil }
        return (clamped || distance(from: y, to: nearest.range) <= tolerance) ? nearest.id : nil
    }

    private func distance(from y: CGFloat, to range: ClosedRange<CGFloat>) -> CGFloat {
        if y < range.lowerBound { return range.lowerBound - y }
        if y > range.upperBound { return y - range.upperBound }
        return 0
    }
}

/// Renders Markdown previews (a block, a section, selected blocks, or a full document) to a PNG
/// with crisp tables, static code blocks, and preloaded embedded images.
enum MarkdownExport {
    static func markdown(for blocks: [MarkdownBlock]) -> String {
        blocks
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    /// Resolves local or remote file image paths referenced in `markdown` (including HTML `<img>`)
    /// relative to `baseURL`, skipping fenced code blocks and remote HTTP URLs.
    static func imagePaths(in markdown: String, baseURL: URL?) -> [String] {
        let cleaned = TextPane.stripHTML(markdown)
        var inFence = false
        var seen: Set<String> = []
        var paths: [String] = []
        let pattern = /!\[[^\]]*\]\(([^)\n]+)\)/

        for rawLine in cleaned.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                continue
            }
            if inFence { continue }

            for match in line.matches(of: pattern) {
                let rawDest = String(match.output.1).trimmingCharacters(in: .whitespaces)
                guard let path = resolvedFilePath(rawDest, baseURL: baseURL),
                      seen.insert(path).inserted else { continue }
                paths.append(path)
            }
        }
        return paths
    }

    private static func resolvedFilePath(_ rawDestination: String, baseURL: URL?) -> String? {
        var dest = rawDestination
        if dest.hasPrefix("<"), let close = dest.firstIndex(of: ">") {
            dest = String(dest[dest.index(after: dest.startIndex)..<close])
        } else if let quoteStart = dest.range(of: #"\s+["'][^"']*["']$"#, options: .regularExpression) {
            dest = String(dest[..<quoteStart.lowerBound])
        }
        dest = dest.trimmingCharacters(in: .whitespaces)
        guard !dest.isEmpty else { return nil }

        // Strip fragment (`#width=50pct`) before resolving the file path.
        if let hash = dest.firstIndex(of: "#") {
            dest = String(dest[..<hash])
        }
        guard !dest.isEmpty else { return nil }

        let url: URL?
        if let direct = URL(string: dest, relativeTo: baseURL) {
            url = direct
        } else if let encoded = dest.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
            url = URL(string: encoded, relativeTo: baseURL)
        } else {
            url = nil
        }
        guard let url, url.isFileURL else { return nil }
        return url.standardizedFileURL.path
    }

    /// Preloads file images referenced in `markdown` via `RemoteImageLoader` so `ImageRenderer`
    /// can draw them synchronously in a single pass.
    @MainActor static func preloadImages(in markdown: String, baseURL: URL?, host: Host?) async -> [String: PlatformImage] {
        guard let host else { return [:] }
        let paths = imagePaths(in: markdown, baseURL: baseURL)
        guard !paths.isEmpty else { return [:] }
        var loaded: [String: PlatformImage] = [:]
        for path in paths {
            if let image = await RemoteImageLoader.image(at: path, on: host) {
                loaded[path] = image
            }
        }
        return loaded
    }

    @MainActor static func widestTableWidth(in markdown: String, textSize: CGFloat) -> CGFloat {
        guard markdown.contains("|") else { return 0 }
        var widest: CGFloat = 0
        for table in CopiedTable.tables(in: markdown) {
            widest = max(widest, TableImage.measuredWidth(table, textSize: textSize))
        }
        return widest
    }

    /// Renders `markdown` onto `background` as PNG bytes, widening past `width` when any Markdown
    /// table needs more horizontal room so columns never clip.
    @MainActor static func png(
        markdown: String,
        frontMatter: [FrontMatter.Property] = [],
        baseURL: URL? = nil,
        images: [String: PlatformImage] = [:],
        textSize: CGFloat,
        headings: CGFloat = 1,
        background: Color = Theme.document,
        colorScheme: ColorScheme,
        width: CGFloat = Space.readable
    ) -> Data? {
        let cleaned = TextPane.stripHTML(markdown)
        guard !cleaned.isEmpty || !frontMatter.isEmpty else { return nil }
        let exportWidth = max(width, widestTableWidth(in: cleaned, textSize: textSize))
        let view = MarkdownSnapshot(
            markdown: cleaned,
            frontMatter: frontMatter,
            baseURL: baseURL,
            images: images,
            textSize: textSize,
            headings: headings,
            background: background,
            width: exportWidth
        )
        .environment(\.colorScheme, colorScheme)
        let renderer = ImageRenderer(content: view)
        #if os(iOS)
        renderer.scale = 3
        #else
        renderer.scale = 2
        #endif
        guard let image = renderer.cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Preloads embedded remote images from `host` and renders `markdown` as PNG bytes.
    @MainActor static func renderPNG(
        markdown: String,
        frontMatter: [FrontMatter.Property] = [],
        baseURL: URL? = nil,
        host: Host? = nil,
        textSize: CGFloat,
        headings: CGFloat = 1,
        background: Color = Theme.document,
        colorScheme: ColorScheme,
        width: CGFloat = Space.readable
    ) async -> Data? {
        let images = await preloadImages(in: markdown, baseURL: baseURL, host: host)
        return png(
            markdown: markdown,
            frontMatter: frontMatter,
            baseURL: baseURL,
            images: images,
            textSize: textSize,
            headings: headings,
            background: background,
            colorScheme: colorScheme,
            width: width
        )
    }
}

/// Synchronous image provider for `ImageRenderer` snapshots backed by preloaded images.
@MainActor
private struct SnapshotImageProvider: @preconcurrency ImageProvider {
    let images: [String: PlatformImage]

    func makeImage(url: URL?) -> some View {
        Group {
            if let url, url.isFileURL {
                if let image = images[url.standardizedFileURL.path] ?? images[url.path] {
                    Image(platformImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle.rounded(Radius.xs))
                } else {
                    Label((url.path as NSString).lastPathComponent, systemImage: "photo")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
            } else {
                DefaultImageProvider.default.makeImage(url: url)
            }
        }
        .modifier(ImageWidth(width: url?.fragment.flatMap(ImageWidth.parse)))
    }
}

private struct MarkdownSnapshot: View {
    let markdown: String
    let frontMatter: [FrontMatter.Property]
    let baseURL: URL?
    let images: [String: PlatformImage]
    let textSize: CGFloat
    let headings: CGFloat
    let background: Color
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if !frontMatter.isEmpty {
                FrontMatterView(properties: frontMatter)
            }
            if !markdown.isEmpty {
                Markdown(MarkdownDepth.bounded(markdown), baseURL: baseURL)
                    .markdownImageProvider(SnapshotImageProvider(images: images))
                    .markdownTheme(.exportProse(body: textSize, headings: headings))
                    .markdownCodeSyntaxHighlighter(.swarm)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: width, alignment: .leading)
        .environment(\.markdownColumnWidth, width)
        .padding(Space.xl)
        .background(background)
    }
}

/// Bottom action bar shown while selecting blocks in a Markdown preview.
struct MarkdownSelectionBar: View {
    let blocks: [MarkdownBlock]
    let selection: MarkdownBlockSelection
    let fileStem: String
    let baseURL: URL
    let host: Host
    let textSize: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isRegularWidth) private var isRegularWidth
    @State private var copiedLabel: String?

    private var chosen: [MarkdownBlock] { selection.ordered(in: blocks) }
    private var hasSelection: Bool { !selection.selected.isEmpty }
    private var allSelected: Bool { !blocks.isEmpty && selection.selected.count == blocks.count }

    var body: some View {
        GlassEffectContainer(spacing: Space.s) {
            HStack(spacing: Space.s) {
                HStack(spacing: Space.s) {
                    Text(copiedLabel ?? (hasSelection ? "\(selection.count) selected" : "Select blocks"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(copiedLabel != nil ? Theme.accent : .primary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .contentTransition(.opacity)

                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(width: 1, height: 14)

                    Button(allSelected ? "None" : "All") {
                        withAnimation(Motion.quick) {
                            if allSelected { selection.selected = [] } else { selection.selectAll(in: blocks) }
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .disabled(blocks.isEmpty)
                }
                .padding(.horizontal, Space.l)
                .frame(height: 38)
                .glassEffect(.regular.interactive(), in: .capsule)

                Spacer(minLength: Space.s)

                Menu {
                    Button("Rich Text", systemImage: "doc.richtext") { copyRichText() }
                    Button("Plain Text", systemImage: "doc.plaintext") { copyText() }
                    Button("Markdown", systemImage: "text.document") { copyMarkdown() }
                    Button("Image", systemImage: "photo") { copyImage() }
                } label: {
                    glassMenuLabel(title: "Copy", symbol: "doc.on.doc")
                }
                .accessibilityLabel("Copy")
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(hasSelection ? 1 : 0.45)
                .disabled(!hasSelection)

                Menu {
                    Button("Image…", systemImage: "photo") { exportImage() }
                    Button("Markdown…", systemImage: "text.document") { exportMarkdown() }
                } label: {
                    glassMenuLabel(title: "Share", symbol: "square.and.arrow.up")
                }
                .accessibilityLabel("Share")
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(hasSelection ? 1 : 0.45)
                .disabled(!hasSelection)

                Button {
                    withAnimation(Motion.quick) { selection.clear() }
                } label: {
                    Text("Done")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, Space.l)
                        .frame(height: 38)
                        .contentShape(.capsule)
                        .glassEffect(.regular.tint(Theme.accent).interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
        }
        .frame(maxWidth: Space.readable + Space.xl * 2)
        .padding(.horizontal, Space.m)
        .padding(.bottom, Space.m)
        .animation(Motion.quick, value: copiedLabel)
        #if os(macOS)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            LinearGradient(stops: [.init(color: Theme.document.opacity(0), location: 0),
                                   .init(color: Theme.document, location: 0.5),
                                   .init(color: Theme.document, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .padding(.top, -Space.xl)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
        #endif
    }

    private func glassMenuLabel(title: String, symbol: String) -> some View {
        HStack(spacing: Space.xs) {
            Image(systemName: symbol)
            if isRegularWidth { Text(title) }
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, isRegularWidth ? Space.m : Space.sm)
        .frame(height: 38)
        .contentShape(.capsule)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func flash(_ message: String) {
        copiedLabel = message
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if copiedLabel == message { copiedLabel = nil }
        }
    }

    private func copyRichText() {
        Pasteboard.setMarkdownRichText(MarkdownExport.markdown(for: chosen))
        Haptics.success()
        flash("Copied rich text")
    }

    private func copyText() {
        let md = MarkdownExport.markdown(for: chosen)
        Pasteboard.string = MessageCopy.plainText(md)
        Haptics.success()
        flash("Copied plain text")
    }

    private func copyMarkdown() {
        Pasteboard.string = MarkdownExport.markdown(for: chosen)
        Haptics.success()
        flash("Copied Markdown")
    }

    private func copyImage() {
        let md = MarkdownExport.markdown(for: chosen)
        guard !md.isEmpty else { return }
        Task {
            guard let png = await MarkdownExport.renderPNG(
                markdown: md,
                baseURL: baseURL,
                host: host,
                textSize: textSize,
                colorScheme: colorScheme
            ) else { return }
            Pasteboard.setImage(png, ext: "png")
            Haptics.success()
            flash("Copied image")
        }
    }

    private func exportImage() {
        let md = MarkdownExport.markdown(for: chosen)
        guard !md.isEmpty else { return }
        Task {
            guard let png = await MarkdownExport.renderPNG(
                markdown: md,
                baseURL: baseURL,
                host: host,
                textSize: textSize,
                colorScheme: colorScheme
            ) else { return }
            Haptics.tap()
            ThreadExport.export(png, suggestedName: "\(fileStem).png", contentType: .png)
        }
    }

    private func exportMarkdown() {
        let md = MarkdownExport.markdown(for: chosen)
        guard !md.isEmpty else { return }
        Haptics.tap()
        ThreadExport.export(Data(md.utf8), suggestedName: "\(fileStem).md", contentType: .plainText)
    }
}
