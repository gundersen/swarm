import SwiftUI
import MarkdownUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.railSession) private var railSession
    /// Multi-select state for picking Markdown blocks to copy or export.
    @State private var selection = MarkdownBlockSelection()
    @State private var drag = MarkdownDragTracker()
    @GestureState private var selectionDragActive = false
    /// Brief pill shown after copying a block, section, or document as an image.
    @State private var copiedLabel: String?
    /// Image tapped in the rendered Markdown, shown in a zoomable preview with Share.
    @State private var previewImage: MarkdownPreviewImage?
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
                .paneBar(title: doc.name, subtitle: subtitle, isRoot: isRoot, hasOwnMenu: true, onClose: onClose) { paneActions }
                .environment(\.parentFolderShortcutEnabled, mode == .preview)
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
        .onChange(of: mode) { _, new in
            if new == .preview { editLine = nil }
            if new == .edit { selection.clear() }
        }
        .onChange(of: presenting) { _, on in if on { selection.clear() } }
        .animation(Motion.gentle, value: loaded)
        .animation(Motion.quick, value: doc.isDirty)
        .task(id: doc.id) {
            selection.clear()
            previewImage = nil
            wrapLines = UserDefaults.standard.object(forKey: wrapKey) as? Bool ?? wrapsByDefault
            if doc.text.isEmpty { await doc.load() }
            preview = doc.text

        }
        .reloadsFromHost(doc)
        .onChange(of: doc.version) { _, _ in preview = doc.text }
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
                Button("Reload", systemImage: "arrow.clockwise") { Task { await doc.reload() } }
                    .keyboardShortcut("r", modifiers: .command)
                if doc.isMarkdown, !presenting, mode != .edit {
                    Button("Select…", systemImage: "checkmark.circle") {
                        withAnimation(Motion.quick) { selection.begin() }
                    }
                }
                Button("Copy Path", systemImage: "doc.on.doc") { Pasteboard.string = doc.path }
                Button("Copy Contents", systemImage: "doc.on.clipboard") { Pasteboard.string = doc.text }
                if doc.isMarkdown {
                    Button("Copy as Rich Text", systemImage: "doc.richtext") {
                        let (_, body) = FrontMatter.split(preview)
                        Pasteboard.setMarkdownRichText(body)
                        Haptics.success()
                        flash("Copied rich text")
                    }
                    Button("Copy as Image", systemImage: "photo") { copyDocumentAsImage() }
                    Button("Share Image…", systemImage: "square.and.arrow.up") { exportDocumentAsImage() }
                }
                DownloadButton(host: doc.host, path: doc.path)
                if hasClose {
                    Divider()
                    Button("Close", systemImage: "xmark", action: onClose)
                }
                #if os(iOS)
                if let railSession {
                    RailSessionOverflowSection(id: railSession)
                }
                #endif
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
                case .preview: previewView.transition(.opacity)
                case .edit: editor.transition(.opacity)
                case .split:
                    HStack(spacing: 0) {
                        editor.background(Theme.surface)
                        previewView
                    }
                    .transition(.opacity)
                }
            }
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
            HTMLPreview(html: preview, path: doc.path, host: doc.host, version: doc.version)
        } else {
            CodeView(text: preview, fileName: doc.name, wrap: wrapLines,
                     fontSize: presenting ? Self.presenterSize - 6 : CodeView.fontSize,
                     onEditLine: presenting ? nil : { edit(at: $0) })
                #if os(macOS)
                .scrollTopFade()
                #endif
        }
    }

    private static let selectionSpace = "markdown.selection"

    private var fileStem: String {
        let stem = ((doc.name as NSString).deletingPathExtension)
            .replacingOccurrences(of: #"[^A-Za-z0-9._-]+"#, with: "-", options: .regularExpression)
        return stem.isEmpty ? "document" : stem
    }

    private var markdownBaseURL: URL {
        URL(fileURLWithPath: (doc.path as NSString).deletingLastPathComponent, isDirectory: true)
    }

    private var markdownView: some View {
        let (properties, body) = FrontMatter.split(preview)
        let bodyStart = preview.components(separatedBy: "\n").count - body.components(separatedBy: "\n").count + 1
        let blocks = MarkdownBlocks.split(body, firstLine: bodyStart)
        let base = markdownBaseURL
        let selecting = selection.isActive && !presenting
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if !properties.isEmpty { FrontMatterView(properties: properties) }
                // A view per block, so each can open the editor at its line or be selected for export.
                // On the Mac, reading shows runs of blocks in one native text view each instead, so a
                // drag selects across paragraphs; picking blocks and presenting keep a view per block.
                VStack(alignment: .leading, spacing: 0) {
                    #if os(macOS)
                    if !selecting, !presenting, body.utf8.count <= Self.selectableLimit {
                        selectableRuns(blocks, body: body, properties: properties)
                    } else {
                        ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                            blockRow(block, index: index, blocks: blocks, body: body, properties: properties, selecting: selecting)
                        }
                    }
                    #else
                    ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                        blockRow(block, index: index, blocks: blocks, body: body, properties: properties, selecting: selecting)
                    }
                    #endif
                }
                .coordinateSpace(name: Self.selectionSpace)
                .overlay(alignment: .leading) {
                    if selecting {
                        #if os(macOS)
                        Color.clear
                            .padding(.horizontal, -Space.gutter)
                            .contentShape(Rectangle())
                            .gesture(selectionDragGesture(blocks: blocks, minimumDistance: 0))
                        #else
                        Color.clear
                            .frame(width: 44)
                            .contentShape(Rectangle())
                            .onTapGesture(coordinateSpace: .named(Self.selectionSpace)) { location in
                                guard let hit = drag.blockID(at: location.y, in: blocks, clamped: false) else { return }
                                withAnimation(Motion.quick) {
                                    selection.toggle(hit, in: blocks, extendingRange: false)
                                }
                            }
                            .gesture(selectionDragGesture(blocks: blocks, minimumDistance: 6))
                        #endif
                    }
                }
                .onChange(of: selecting) { _, active in
                    if !active { drag.reset() }
                }
                .onChange(of: selectionDragActive) { wasActive, active in
                    if wasActive && !active { drag.reset() }
                }
                .markdownImageProvider(RemoteImageProvider(host: doc.host, onOpen: selecting ? nil : { previewImage = $0 }))
                .markdownTheme(presenting ? .presenter : .swarm)
                .environment(\.markdownSource, preview)
                .markdownCodeSyntaxHighlighter(.swarm)
                .textSelection(.enabled).selectableTextTint()
            }
                .frame(maxWidth: Space.readable * bodySize / Self.baseSize, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnWidth = $0 }
                .environment(\.markdownColumnWidth, columnWidth)
                .padding(.horizontal, Space.gutter)
                .padding(.top, Space.l)
                .padding(.bottom, selecting ? Space.xxl + 56 : Space.xxl)
                .frame(maxWidth: .infinity)
                .coordinateSpace(.named(KeyScrolling.space))
        }
        .overlay(alignment: .bottom) {
            if selecting {
                MarkdownSelectionBar(
                    blocks: blocks,
                    selection: selection,
                    fileStem: fileStem,
                    baseURL: base,
                    host: doc.host,
                    textSize: bodySize
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let copiedLabel {
                Text(copiedLabel)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, Space.l)
                    .frame(height: 36)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.bottom, Space.l)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(Motion.quick, value: selecting)
        .animation(Motion.quick, value: copiedLabel)
        .keyScrolling(stops: presenting ? Array(headingTops.values) : nil)
        #if os(macOS)
        .scrollTopFade()
        #endif
        .background(Theme.document)
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == nil || url.isFileURL {
                // A relative link is percent-encoded in the Markdown (My%20Note.md, Notes%23Draft.md).
                // Its path is decoded and leaves out any #fragment; a bare #anchor goes nowhere.
                if !url.path.isEmpty { onOpenLink(url.path) }
                return .handled
            }
            return url.isSafeToOpenExternally ? .systemAction : .discarded
        })
        #if os(iOS)
        .fullScreenCover(item: $previewImage) { item in
            MarkdownImagePreview(
                initial: item,
                allPaths: MarkdownExport.imagePaths(in: preview, baseURL: base),
                host: doc.host
            ) { previewImage = nil }
        }
        #else
        .sheet(item: $previewImage) { item in
            MarkdownImagePreview(
                initial: item,
                allPaths: MarkdownExport.imagePaths(in: preview, baseURL: base),
                host: doc.host
            ) { previewImage = nil }
            .frame(minWidth: 760, idealWidth: 960, minHeight: 540, idealHeight: 720)
        }
        #endif
    }

    /// One block as its own MarkdownUI view, with its menu, its checkmark while picking blocks, and
    /// the margins between it and the blocks around it.
    @ViewBuilder private func blockRow(_ block: MarkdownBlock, index: Int, blocks: [MarkdownBlock], body: String,
                                       properties: [FrontMatter.Property], selecting: Bool) -> some View {
        let base = markdownBaseURL
        let isChosen = selecting && selection.selected.contains(block.id)
        let topPad = index == 0 ? 0 : max(Self.topMargin(block, size: bodySize) - Self.bottomMargin(blocks[index - 1], size: bodySize), 0)
        let bottomPad = index == blocks.count - 1 ? 0 : Self.bottomMargin(block, size: bodySize)
        HStack(alignment: .top, spacing: Space.m) {
            if selecting {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isChosen ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                    .padding(.top, 2)
                    .transition(.opacity.combined(with: .scale(scale: 0.75)))
            }
            Markdown(MarkdownDepth.bounded(Self.stripHTML(block.text)), baseURL: base)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.selectMarkdownBlock, (presenting || selecting) ? nil : {
                    withAnimation(Motion.quick) { selection.begin(with: block.id) }
                })
                .allowsHitTesting(!selecting)
        }
        .padding(.top, topPad)
        .padding(.bottom, bottomPad)
        .background {
            if isChosen {
                RoundedRectangle.rounded(Radius.m)
                    .fill(Theme.accent.opacity(0.08))
                    .padding(.horizontal, -Space.s)
                    .padding(.top, max(topPad - Space.xs, 0))
                    .padding(.bottom, max(bottomPad - Space.xs, 0))
            }
        }
        .menu(enabled: !presenting && !selecting) {
            blockMenuItems(block: block, index: index, blocks: blocks, body: body, properties: properties)
        } preview: {
            MessageMenuPreview(maxWidth: isRegularWidth ? 480 : 340, maxHeight: 300,
                               background: Theme.document, padding: Space.l) {
                Markdown(MarkdownDepth.bounded(Self.stripHTML(block.text)), baseURL: base)
                    .markdownImageProvider(RemoteImageProvider(host: doc.host))
                    .markdownTheme(.swarm)
                    .markdownCodeSyntaxHighlighter(.swarm)
            }
        }
        #if os(iOS)
        .overlay {
            if selecting {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(Motion.quick) {
                            selection.toggle(block.id, in: blocks, extendingRange: false)
                        }
                    }
            }
        }
        #endif
        .onGeometryChange(for: ClosedRange<CGFloat>.self) { proxy in
            let r = proxy.frame(in: .named(Self.selectionSpace))
            return r.minY...r.maxY
        } action: { range in
            drag.frames[block.id] = range
        }
        .onGeometryChange(for: CGFloat?.self) { proxy in
            block.heading == nil ? nil : proxy.frame(in: .named(KeyScrolling.space)).minY
        } action: { headingTops[block.line] = $0 }

    }

    #if os(macOS)
    /// Past this many bytes a document keeps a view per block: one native view lays out a whole
    /// run at once, which stalls opening and resizing a very large file.
    static let selectableLimit = 200_000

    /// Runs of text blocks as one native text view each, so a drag selects across paragraphs.
    /// A block with an image keeps its MarkdownUI view, which draws it.
    @ViewBuilder private func selectableRuns(_ blocks: [MarkdownBlock], body: String, properties: [FrontMatter.Property]) -> some View {
        let shown = blocks.map { MarkdownBlock(line: $0.line, text: MarkdownDepth.bounded(Self.stripHTML($0.text)), heading: $0.heading) }
        let indices = Dictionary(uniqueKeysWithValues: blocks.enumerated().map { ($0.element.id, $0.offset) })
        ForEach(MarkdownBlocks.textRuns(shown)) { run in
            if run.isImage, let block = run.blocks.first, let index = indices[block.id] {
                blockRow(blocks[index], index: index, blocks: blocks, body: body, properties: properties, selecting: false)
            } else if let first = run.blocks.first.flatMap({ indices[$0.id] }), let last = run.blocks.last.flatMap({ indices[$0.id] }) {
                SelectableDocument(pieces: run.blocks.map(\.text), style: .app(body: bodySize, headings: 1),
                                   baseURL: markdownBaseURL, textSize: bodySize) { piece in
                    blockMenuItems(block: blocks[first + piece], index: first + piece, blocks: blocks, body: body, properties: properties)
                }
                .padding(.top, first == 0 ? 0 : max(Self.topMargin(blocks[first], size: bodySize) - Self.bottomMargin(blocks[first - 1], size: bodySize), 0))
                .padding(.bottom, last == blocks.count - 1 ? 0 : Self.bottomMargin(blocks[last], size: bodySize))
            }
        }
    }
    #endif

    private func blockMenuItems(
        block: MarkdownBlock,
        index: Int,
        blocks: [MarkdownBlock],
        body: String,
        properties: [FrontMatter.Property]
    ) -> [MenuAction] {
        let sectionMarkdown = Self.section(around: index, in: blocks, source: preview)
        let stem = fileStem
        let copyAs: [MenuAction] = [
            MenuAction("Plain Text", symbol: "doc.plaintext") {
                Pasteboard.string = MessageCopy.plainText(sectionMarkdown)
                Haptics.success()
                flash("Copied plain text")
            },
            MenuAction("Markdown", symbol: "text.document") {
                Pasteboard.string = sectionMarkdown
                Haptics.success()
                flash("Copied Markdown")
            },
            MenuAction("Image", symbol: "photo") {
                copyMarkdownAsImage(sectionMarkdown)
            },
        ]
        let share: [MenuAction] = [
            MenuAction("Image…", symbol: "photo") {
                shareMarkdownAsImage(sectionMarkdown)
            },
            MenuAction("Markdown…", symbol: "text.document") {
                Haptics.tap()
                ThreadExport.export(Data(sectionMarkdown.utf8), suggestedName: "\(stem).md", contentType: .plainText)
            },
        ]
        return [
            MenuAction("Edit", symbol: "pencil") { edit(at: block.line) },
            MenuAction("Copy Section", symbol: "doc.on.doc") {
                Pasteboard.setMarkdownRichText(sectionMarkdown)
                Haptics.success()
                flash("Copied section")
            },
            MenuAction("Copy As", symbol: "square.on.square", children: copyAs),
            MenuAction("Share", symbol: "square.and.arrow.up", children: share),
            MenuAction("Select…", symbol: "checkmark.circle") {
                withAnimation(Motion.quick) { selection.begin(with: block.id) }
            },
        ]
    }

    private func selectionDragGesture(blocks: [MarkdownBlock], minimumDistance: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: minimumDistance, coordinateSpace: .named(Self.selectionSpace))
            .updating($selectionDragActive) { _, active, _ in active = true }
            .onChanged { value in
                if drag.startID == nil {
                    guard let hit = drag.blockID(at: value.startLocation.y, in: blocks, clamped: false) else { return }
                    #if os(macOS)
                    let extend = NSEvent.modifierFlags.contains(.shift)
                    #else
                    let extend = false
                    #endif
                    drag.snapshot = selection.selected
                    if extend, let anchor = selection.anchorID {
                        drag.startID = anchor
                        drag.adding = true
                        drag.lastHoverID = hit
                        withAnimation(Motion.quick) {
                            selection.applyDrag(from: anchor, to: hit, in: blocks, base: drag.snapshot, adding: true)
                        }
                    } else {
                        drag.startID = hit
                        drag.adding = !selection.selected.contains(hit)
                        drag.lastHoverID = hit
                        withAnimation(Motion.quick) {
                            selection.applyDrag(from: hit, to: hit, in: blocks, base: drag.snapshot, adding: drag.adding)
                        }
                    }
                    if let current = drag.blockID(at: value.location.y, in: blocks, clamped: true),
                       current != drag.lastHoverID, let start = drag.startID {
                        drag.lastHoverID = current
                        withAnimation(Motion.quick) {
                            selection.applyDrag(from: start, to: current, in: blocks, base: drag.snapshot, adding: drag.adding)
                        }
                    }
                    return
                }
                guard let start = drag.startID,
                      let hover = drag.blockID(at: value.location.y, in: blocks, clamped: true),
                      hover != drag.lastHoverID else { return }
                drag.lastHoverID = hover
                withAnimation(Motion.quick) {
                    selection.applyDrag(from: start, to: hover, in: blocks, base: drag.snapshot, adding: drag.adding)
                }
            }
            .onEnded { _ in
                if let end = drag.lastHoverID ?? drag.startID {
                    selection.anchorID = end
                }
                drag.reset()
            }
    }

    private func copyMarkdownAsImage(_ markdown: String, frontMatter: [FrontMatter.Property] = []) {
        let base = markdownBaseURL
        let host = doc.host
        let size = bodySize
        let scheme = colorScheme
        Task {
            guard let png = await MarkdownExport.renderPNG(
                markdown: markdown,
                frontMatter: frontMatter,
                baseURL: base,
                host: host,
                textSize: size,
                colorScheme: scheme
            ) else { return }
            Pasteboard.setImage(png, ext: "png")
            Haptics.success()
            flash("Copied image")
        }
    }

    private func copyDocumentAsImage() {
        let (properties, body) = FrontMatter.split(preview)
        copyMarkdownAsImage(body, frontMatter: properties)
    }

    private func shareMarkdownAsImage(_ markdown: String, frontMatter: [FrontMatter.Property] = []) {
        let base = markdownBaseURL
        let host = doc.host
        let size = bodySize
        let scheme = colorScheme
        let stem = fileStem
        Task {
            guard let png = await MarkdownExport.renderPNG(
                markdown: markdown,
                frontMatter: frontMatter,
                baseURL: base,
                host: host,
                textSize: size,
                colorScheme: scheme
            ) else { return }
            Haptics.tap()
            ThreadExport.export(png, suggestedName: "\(stem).png", contentType: .png)
        }
    }

    private func exportDocumentAsImage() {
        let (properties, body) = FrontMatter.split(preview)
        shareMarkdownAsImage(body, frontMatter: properties)
    }

    private func flash(_ message: String) {
        copiedLabel = message
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if copiedLabel == message { copiedLabel = nil }
        }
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
    nonisolated static func stripHTML(_ md: String) -> String {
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
    nonisolated static func imagesAsMarkdown(_ md: String) -> String {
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
