import SwiftUI
import MarkdownUI

/// A text file to preview, edit, or both side by side, with ⌘E to toggle.
struct TextPane: View {
    @Bindable var doc: RemoteDocument
    var isRoot = true
    var onClose: () -> Void
    var onOpenLink: (String) -> Void
    /// Set for an OpenSCAD design's code, to go back to its model.
    var onShowModel: (() -> Void)? = nil

    private var subtitle: String {
        (doc.isDirty ? "Edited · " : "") + "\(doc.host.name):\(abbreviated(doc.path))"
    }

    enum Mode: String {
        case preview = "Preview", edit = "Edit", split = "Split"
    }

    #if DEBUG
    @State private var mode: Mode = DebugFlag.fileEdit.isSet ? .edit : .preview
    #else
    @State private var mode: Mode = .preview
    #endif
    @State private var preview: String = ""
    /// The line the editor opens at, chosen from a block of the rendered file.
    @State private var editLine: Int?
    @State private var columnWidth: CGFloat = 0
    /// Where each heading starts in the rendered document, by its line, for Left and Right.
    @State private var headingTops: [Int: CGFloat] = [:]
    @State private var debounce: Task<Void, Never>?
    @Environment(\.isRegularWidth) private var isRegularWidth
    @Environment(\.panelShowsClose) private var hasClose
    /// Wrap long lines, remembered per file extension.
    @State private var wrapLines = false
    /// Large type for notes on a call or a shared screen, per window.
    @SceneStorage("files.presenter") private var presenterMode = false
    @Environment(\.isFileWindow) private var isFileWindow
    private var presenting: Bool { presenterMode && isFileWindow }
    static let presenterSize: CGFloat = 28
    /// A narrow panel moves Edit into the menu.
    @State private var narrow = false

    private var wrapKey: String {
        DefaultsKey.fileWrap(ext: (doc.name as NSString).pathExtension.lowercased())
    }

    /// Prose-like files wrap by default; code doesn't.
    private var wrapsByDefault: Bool {
        ["txt", "log", "text", "out", ""].contains((doc.name as NSString).pathExtension.lowercased())
    }

    var body: some View {
        Group {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
                .documentBackground()
                .onGeometryChange(for: Bool.self) { $0.size.width < 560 } action: { narrow = $0 }
                .paneBar(title: doc.name, subtitle: subtitle, isRoot: isRoot, onClose: onClose) { paneActions }
                .background {
                    Button("") { toggleEdit() }
                        .keyboardShortcut("e", modifiers: .command)
                        .opacity(0)
                        .accessibilityHidden(true)
                    if isFileWindow {
                        Button("") { togglePresenter() }
                            .keyboardShortcut("p", modifiers: [.command, .shift])
                            .opacity(0)
                            .accessibilityHidden(true)
                    }
                }
        }
        .animation(Motion.gentle, value: mode)
        .onChange(of: mode) { _, new in if new == .preview { editLine = nil } }
        .animation(Motion.gentle, value: loaded)
        .animation(Motion.quick, value: doc.isDirty)
        .task(id: doc.id) {
            wrapLines = UserDefaults.standard.object(forKey: wrapKey) as? Bool ?? wrapsByDefault
            if doc.text.isEmpty { await doc.load() }
            preview = doc.text

        }
        .reloadsFromHost(doc)
        .onChange(of: doc.text) { _, new in
            debounce?.cancel()
            debounce = Task {
                try? await Task.sleep(for: .milliseconds(120))
                if !Task.isCancelled { preview = new }
            }
        }
        .alert("Changed on \(doc.host.name)", isPresented: $doc.conflict) {
            Button("Overwrite", role: .destructive) { Task { await doc.save(force: true) } }
            Button("Reload theirs") { Task { await doc.load(); preview = doc.text } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(doc.name) changed since you opened it. Overwrite it with your version, or reload and lose your edits?")
        }
    }

    private func toggleEdit() {
        guard !presenting else { return }
        withAnimation(Motion.quick) { mode = mode == .preview ? .edit : .preview }
    }

    /// Editing ends with the checkmark: it saves what changed, then shows the preview again.
    /// A save that fails or meets a conflict keeps the editor open, with the conflict's question.
    private func finishEditing() {
        Task {
            if doc.isDirty { await doc.save() }
            guard !doc.isDirty else { return }
            withAnimation(Motion.quick) { mode = .preview }
        }
    }

    private func togglePresenter() {
        withAnimation(Motion.gentle) {
            presenterMode.toggle()
            if presenterMode { mode = .preview }
        }
    }

    private var loaded: Bool { !doc.text.isEmpty || doc.error != nil }

    /// Editing shows one accent checkmark that saves and ends editing, so it's clear the edits
    /// still need it. Save on its own appears only for edits left after a failed save.
    @ViewBuilder private var paneActions: some View {
            if let onShowModel {
                Button(action: onShowModel) { Image(systemName: "cube") }
                    .help("Model")
                    .accessibilityLabel("Show Model")
            }
            if !presenting, mode != .preview {
                Button(action: finishEditing) {
                    if doc.saving {
                        Loading(size: .small)
                    } else {
                        Image(systemName: "checkmark")
                    }
                }
                .primaryAction()
                .disabled(doc.saving)
                .keyboardShortcut(.return, modifiers: .command)
                .help(doc.isDirty ? "Save and Preview" : "Done")
                .accessibilityLabel(doc.isDirty ? "Save and Preview" : "Done")
                // ⌘S saves and keeps editing.
                .background {
                    Button("Save") { Task { await doc.save() } }
                        .keyboardShortcut("s", modifiers: .command)
                        .opacity(0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            } else if !narrow, !presenting {
                Button(action: toggleEdit) { Image(systemName: "pencil") }
                    .accessibilityLabel("Edit")
            }

            if mode == .preview, (doc.isDirty || doc.saving) && !presenting {
                Button {
                    Task { await doc.save() }
                } label: {
                    if doc.saving {
                        Loading(size: .small)
                    } else {
                        Image(systemName: "square.and.arrow.down")
                    }
                }
                .disabled(doc.saving)
                .keyboardShortcut("s", modifiers: .command)
                .accessibilityLabel("Save")
            }

            Menu {
                FileWindowMenuItems()
                if isFileWindow {
                    Toggle(isOn: Binding(get: { presenterMode }, set: { _ in togglePresenter() })) {
                        Label("Presenter Mode", systemImage: "textformat.size")
                    }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    Divider()
                }
                if narrow, !presenting, mode == .preview {
                    Button("Edit", systemImage: "pencil", action: toggleEdit)
                    Divider()
                }
                if doc.rendersPreview && isRegularWidth {
                    Toggle("Side by Side", systemImage: "rectangle.split.2x1", isOn: Binding(
                        get: { mode == .split },
                        set: { on in withAnimation(Motion.quick) { mode = on ? .split : .preview } }))
                    Divider()
                }
                if !doc.rendersPreview {
                    Toggle("Wrap Lines", systemImage: "text.word.spacing", isOn: Binding(
                        get: { wrapLines },
                        set: { on in
                            wrapLines = on
                            UserDefaults.standard.set(on, forKey: wrapKey)
                        }))
                    Divider()
                }
                Button("Reload", systemImage: "arrow.clockwise") { Task { await doc.load(); preview = doc.text } }
                Button("Copy Path", systemImage: "doc.on.doc") { Pasteboard.string = doc.path }
                Button("Copy Contents", systemImage: "doc.on.clipboard") { Pasteboard.string = doc.text }
                DownloadButton(host: doc.host, path: doc.path)
                if hasClose {
                    Divider()
                    Button("Close", systemImage: "xmark", action: onClose)
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("More")
            .menuIndicator(.hidden)
    }

    @ViewBuilder private var content: some View {
        if doc.loading && doc.text.isEmpty {
            Loading().frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
        } else if let error = doc.error, doc.text.isEmpty {
            LoadFailedState(name: doc.name, host: doc.host, symbol: "doc.questionmark", error: error) { await doc.load() }
                .transition(.opacity)
        } else {
            Group {
                switch presenting ? .preview : mode {
                case .preview: previewView
                case .edit: editor
                case .split:
                    HStack(spacing: 0) {
                        editor.background(Theme.surface)
                        previewView
                    }
                }
            }
            .transition(.opacity)
        }
    }

    private var editor: some View {
        SourceEditor(text: $doc.text, fileName: doc.name, focusLine: editLine)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var previewView: some View {
        if doc.isMarkdown {
            markdownView
        } else if doc.isHTML {
            HTMLPreview(html: preview, path: doc.path, host: doc.host)
        } else {
            CodeView(text: preview, fileName: doc.name, wrap: wrapLines,
                     fontSize: presenting ? Self.presenterSize - 6 : CodeView.fontSize,
                     onEditLine: presenting ? nil : { edit(at: $0) })
                #if os(macOS)
                .scrollTopFade()
                #endif
        }
    }

    private var markdownView: some View {
        let (properties, body) = FrontMatter.split(preview)
        let bodyStart = preview.components(separatedBy: "\n").count - body.components(separatedBy: "\n").count + 1
        let blocks = MarkdownBlocks.split(body, firstLine: bodyStart)
        let base = URL(fileURLWithPath: (doc.path as NSString).deletingLastPathComponent, isDirectory: true)
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if !properties.isEmpty { FrontMatterView(properties: properties) }
                #if os(macOS)
                if !presenting, body.utf8.count <= Self.selectableLimit {
                    selectableBlocks(blocks)
                } else {
                    blockViews(blocks, all: blocks, base: base)
                }
                #else
                blockViews(blocks, all: blocks, base: base)
                #endif
            }
                .frame(maxWidth: Space.readable * bodySize / Self.baseSize, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnWidth = $0 }
                .environment(\.markdownColumnWidth, columnWidth)
                .padding(.horizontal, Space.gutter)
                .padding(.top, Space.l)
                .padding(.bottom, Space.xxl)
                .frame(maxWidth: .infinity)
                .coordinateSpace(.named(KeyScrolling.space))
        }
        .keyScrolling(stops: presenting ? Array(headingTops.values) : nil)
        #if os(macOS)
        .scrollTopFade()
        #endif
        .background(Theme.document)
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == nil || url.isFileURL {
                // The native view hands over links unresolved, so a relative one still has its escapes
                // (My%20Note.md, Notes%23Draft.md). Its path is decoded and leaves out any #fragment;
                // a bare #anchor has no path and goes nowhere.
                if !url.path.isEmpty { onOpenLink(url.path) }
                return .handled
            }
            return url.isSafeToOpenExternally ? .systemAction : .discarded
        })
    }

    #if os(macOS)
    /// Past this many bytes a document keeps a view per block: one native view lays out the
    /// whole run at once, which stalls opening and resizing a very large file.
    static let selectableLimit = 200_000

    /// Runs of text blocks as one native text view each, so a drag selects across paragraphs and
    /// DysLex can read a whole document; blocks with images keep MarkdownUI, which draws them.
    private func selectableBlocks(_ blocks: [MarkdownBlock]) -> some View {
        let base = URL(fileURLWithPath: (doc.path as NSString).deletingLastPathComponent, isDirectory: true)
        let runs = MarkdownBlocks.textRuns(blocks.map { MarkdownBlock(line: $0.line, text: Self.stripHTML($0.text), heading: $0.heading) })
        return VStack(alignment: .leading, spacing: Space.m) {
            ForEach(runs) { run in
                if run.isImage {
                    blockViews(run.blocks, all: blocks, base: base)
                } else {
                    SelectableReply(source: run.text, size: bodySize, finding: nil)
                }
            }
        }
    }
    #endif

    /// A view per block, so each can open the editor at its line.
    /// `all` is the whole document's blocks, so Copy Section finds headings outside `blocks`.
    private func blockViews(_ blocks: [MarkdownBlock], all: [MarkdownBlock], base: URL) -> some View {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                        Markdown(Self.stripHTML(block.text), baseURL: base)
                            // Margins collapse as in one view: the larger of the two, not both.
                            .padding(.top, index == 0 ? 0 : max(Self.topMargin(block, size: bodySize) - Self.bottomMargin(blocks[index - 1], size: bodySize), 0))
                            .padding(.bottom, index == blocks.count - 1 ? 0 : Self.bottomMargin(block, size: bodySize))
                            .textMenu(presenting ? [] : [
                                TextMenuItem(title: "Edit", symbol: "pencil") { edit(at: block.line) },
                                TextMenuItem(title: "Copy Section", symbol: "text.page") {
                                    let at = all.firstIndex { $0.id == block.id } ?? index
                                    Pasteboard.string = Self.section(around: at, in: all, source: preview)
                                },
                                TextMenuItem(title: "Copy Document", symbol: "doc.on.clipboard") { Pasteboard.string = preview },
                            ])
                            .onGeometryChange(for: CGFloat?.self) { proxy in
                                block.heading == nil ? nil : proxy.frame(in: .named(KeyScrolling.space)).minY
                            } action: { headingTops[block.line] = $0 }
                    }
                }
                .markdownImageProvider(RemoteImageProvider(host: doc.host))
                .markdownTheme(presenting ? .presenter : .swarm)
                .markdownCodeSyntaxHighlighter(.swarm)
                .textSelection(.enabled).selectableTextTint()
    }

    /// The source from the heading over a block to the next heading at its level or above;
    /// the start of the file to the first heading when there's none above.
    static func section(around index: Int, in blocks: [MarkdownBlock], source: String) -> String {
        let lines = source.components(separatedBy: "\n")
        let head = blocks[...index].lastIndex { $0.heading != nil }
        let level = head.flatMap { blocks[$0].heading } ?? 7
        let start = head.map { blocks[$0].line } ?? (blocks.first?.line ?? 1)
        let end = blocks[(index + 1)...].first { ($0.heading ?? 7) <= level }?.line ?? lines.count + 1
        let from = max(start - 1, 0), to = min(max(end - 1, from), lines.count)
        return lines[from..<to].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func edit(at line: Int) {
        editLine = line
        withAnimation(Motion.quick) { if mode == .preview { mode = .edit } }
    }

    #if os(macOS)
    private static let baseSize: CGFloat = 14
    #else
    private static let baseSize: CGFloat = 16
    #endif
    private var bodySize: CGFloat { presenting ? Self.presenterSize : Self.baseSize }

    /// The theme's margins, in points: each block is its own view, and a view drops its
    /// first block's top margin and its last block's bottom one.
    private static func topMargin(_ block: MarkdownBlock, size bodySize: CGFloat) -> CGFloat {
        let ems: [CGFloat] = [1.9 * 1.6, 2.1 * 1.3, 1.8 * 1.1, 1.6, 1.1 * 0.9, 1 * 0.85]
        return block.heading.map { ems[$0 - 1] * bodySize } ?? 0
    }

    private static func bottomMargin(_ block: MarkdownBlock, size bodySize: CGFloat) -> CGFloat {
        let ems: [CGFloat] = [0.75 * 1.6, 0.65 * 1.3, 0.55 * 1.1, 0.45, 0.25 * 0.9, 0.25 * 0.85]
        return (block.heading.map { ems[$0 - 1] } ?? 1.3) * bodySize
    }

    /// Strips HTML outside fenced code, since MarkdownUI shows it literally: <img> becomes
    /// a markdown image, other tags drop, and the blank runs they leave collapse to one.
    static func stripHTML(_ md: String) -> String {
        var out = md
        out = out.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        out = imagesAsMarkdown(out)
        // A linked image stays a link, so tapping a screenshot opens the original.
        out = out.replacingOccurrences(of: #"<a\b[^>]*?\bhref="([^"]*)"[^>]*>\s*(!\[[^\]]*\]\([^)\s]*\))\s*</a>"#, with: "[$2]($1)", options: .regularExpression)
        out = out.replacingOccurrences(of: #"<br\s*/?>"#, with: "  \n", options: [.regularExpression, .caseInsensitive])
        var inFence = false
        out = out.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inFence.toggle(); return String(line) }
            if inFence { return String(line) }
            return String(line).replacingOccurrences(of: #"</?[a-zA-Z][a-zA-Z0-9-]*(\s[^<>]*)?/?>"#, with: "", options: .regularExpression)
        }.joined(separator: "\n")
        var blank = 0
        var fence = false
        out = out.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line -> String? in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { fence.toggle(); blank = 0; return String(line) }
            if fence { return String(line) }
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                blank += 1
                return blank > 1 ? nil : ""
            }
            blank = 0
            return String(line)
        }.joined(separator: "\n")
        return out.trimmingCharacters(in: .newlines)
    }

    /// <img> as a markdown image. A width (24% or 300) rides along in the URL's fragment,
    /// where `MarkdownImage` reads it, since markdown has no image size.
    static func imagesAsMarkdown(_ md: String) -> String {
        let tag = /<img\b[^>]*>/
        return md.replacing(tag) { match in
            let html = String(match.output)
            func attribute(_ name: String) -> String? {
                (try? Regex(#"\b\#(name)="([^"]*)""#).firstMatch(in: html))
                    .flatMap { $0.output[1].substring.map(String.init) }
            }
            guard let src = attribute("src") else { return "" }
            let alt = attribute("alt") ?? ""
            // "%" isn't valid in a URL, so a share is written as "pct".
            let width = attribute("width").map { "#width=" + $0.replacingOccurrences(of: "%", with: "pct") } ?? ""
            return "![\(alt)](\(src)\(width))"
        }
    }

    private func abbreviated(_ path: String) -> String {
        path.replacingOccurrences(of: #"^/(Users|home)/[^/]+"#, with: "~", options: .regularExpression)
    }
}
