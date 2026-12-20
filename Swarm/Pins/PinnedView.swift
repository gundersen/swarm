import SwiftUI
import MarkdownUI
import UniformTypeIdentifiers

/// Your pinned messages, newest first; each opens to read, edit as Markdown, share, or return to its conversation.
struct PinnedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.pins.pins) { pin in
                    NavigationLink(value: pin.url) { PinRow(pin: pin) }
                }
                .onDelete { offsets in
                    offsets.map { model.pins.pins[$0] }.forEach(model.pins.unpin)
                }
            }
            .overlay {
                if model.pins.pins.isEmpty {
                    EmptyState("No pins yet", symbol: "pin", message: "Pin a message from its menu to keep it here.")
                }
            }
            .navigationTitle("Pinned")
            .navigationDestination(for: URL.self) { url in
                PinDetail(url: url, onOpenSource: { dismiss() })
            }
            #if os(iOS)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CancelButton(title: "Close") { dismiss() }
                }
            }
            #endif
            .refreshable { model.pins.reload() }
            .onAppear { model.pins.reload() }
        }
    }
}

/// The pins in a session's side panel, beside the conversation: the list, and a pin opened over it.
/// The panel's own bar, as the files have, since the Mac's inspector has no system Back.
struct PinsPanel: View {
    let id: String
    @Environment(AppModel.self) private var model
    @State private var path: [URL] = []

    var body: some View {
        Group {
            #if os(macOS)
            // Only the top page, as the files panel has: a stack in the inspector kept re-adding
            // its items to the window toolbar until AppKit crashed.
            if let url = path.last {
                detail(url)
                    .environment(\.panelBack, { withAnimation(Motion.gentle) { path.removeAll() } })
            } else {
                list
            }
            #else
            NavigationStack(path: $path) {
                list.navigationDestination(for: URL.self) { detail($0) }
            }
            #endif
        }
        .onAppear { model.pins.reload() }
        .onChange(of: model.pins.pins) { _, pins in
            path.removeAll { url in !pins.contains { $0.url == url } }
        }
    }

    private var list: some View {
        List {
            ForEach(model.pins.pins) { pin in
                row(pin)
                    .contextMenu {
                        Button("Copy", systemImage: "doc.on.doc") { Pasteboard.string = pin.body }
                            .tint(.primary)
                        Button("Unpin", systemImage: "pin.slash", role: .destructive) { model.pins.unpin(pin) }
                            .tint(Theme.destructive)
                    }
                    .listRowBackground(Color.clear)
            }
            .onDelete { offsets in
                offsets.map { model.pins.pins[$0] }.forEach(model.pins.unpin)
            }
        }
        // As the file browser: a plain list on the canvas, softened under the bar as it scrolls.
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        #if os(macOS)
        .scrollTopFade()
        #else
        .floatingChrome()
        #endif
        .overlay {
            if model.pins.pins.isEmpty {
                EmptyState("No pins yet", symbol: "pin", message: "Pin a message from its menu to keep it here.")
            }
        }
        .canvasBackground()
        .paneBar(title: "Pinned", subtitle: count, isRoot: true, onClose: close) { EmptyView() }
        .refreshable { model.pins.reload() }
    }

    @ViewBuilder private func row(_ pin: Pin) -> some View {
        #if os(macOS)
        PinRow(pin: pin)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(Motion.gentle) { path = [pin.url] } }
        #else
        NavigationLink(value: pin.url) { PinRow(pin: pin) }
        #endif
    }

    private func detail(_ url: URL) -> some View {
        PinDetail(url: url, inPanel: true, onOpenSource: {})
    }

    private var count: String {
        let n = model.pins.pins.count
        return n == 0 ? "" : n == 1 ? "1 message" : "\(n) messages"
    }

    private func close() {
        withAnimation(Motion.gentle) { _ = model.pinsInPanel.remove(id) }
    }
}

private struct PinRow: View {
    let pin: Pin
    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(pin.preview).font(.subheadline.weight(.medium)).lineLimit(3)
            HStack(spacing: Space.xs) {
                Text(pin.source.session)
                Text(pin.pinned, format: .relative(presentation: .named))
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, Space.xxs)
    }
}

/// One pin: the message rendered, or its Markdown to edit.
private struct PinDetail: View {
    let url: URL
    /// In a session's side panel: the panel's bar in place of the window's toolbar.
    var inPanel = false
    var onOpenSource: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.railSession) private var railSession
    @State private var editing = false
    @State private var text = ""

    private var pin: Pin? { model.pins.pins.first { $0.url == url } }
    /// The session it came from, if it's still running.
    private var session: TmuxSession? {
        guard let pin else { return nil }
        return model.sessions.sessions.first { $0.name == pin.source.session && $0.host == pin.source.host }
    }

    var body: some View {
        Group {
            if let pin {
                if editing {
                    TextEditor(text: $text)
                        .font(.system(.body, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, Space.m)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.l) {
                            source(pin)
                            Markdown(MarkdownDepth.bounded(pin.body))
                                .markdownTheme(.chat)
                                .environment(\.markdownSource, pin.body)
                                .markdownCodeSyntaxHighlighter(.swarm)
                                .textSelection(.enabled).selectableTextTint()
                                .menu {
                                    MessageCopy.items(
                                        pin.body,
                                        copyAsImage: { copyAsImage(pin.body) },
                                        shareAsImage: { shareAsImage(pin) },
                                        shareAsMarkdown: { shareAsMarkdown(pin) }
                                    )
                                }
                        }
                        .frame(maxWidth: 720, alignment: .leading)
                        .frame(maxWidth: .infinity)
                        .padding(Space.gutter)
                    }
                    #if os(macOS)
                    .scrollTopFade()
                    #else
                    .floatingChrome()
                    #endif
                }
            }
        }
        .canvasBackground()
        .modifier(PinChrome(inPanel: inPanel, editing: editing, pin: pin, actions: { actions }, done: finishEditing))
        .onDisappear { if editing { finishEditing() } }
    }

    /// Edit, back to the message in its conversation, copy, share and unpin.
    @ViewBuilder private var actions: some View {
        if let pin {
            ShareLink(item: pin.url) { Image(systemName: "square.and.arrow.up") }
                .accessibilityLabel("Share")
            Menu {
                Button("Edit", systemImage: "pencil") {
                    text = pin.body
                    editing = true
                }
                if let session {
                    Button("Show in Conversation", systemImage: "arrow.uturn.backward") {
                        model.show(session.id, at: pin.source.message)
                        onOpenSource()
                    }
                }
                Button("Copy", systemImage: "doc.on.doc") { Pasteboard.setMarkdownRichText(pin.body) }
                Button("Copy as Markdown", systemImage: "text.document") { Pasteboard.string = pin.body }
                Button("Copy as Image", systemImage: "photo") { copyAsImage(pin.body) }
                Button("Share Image…", systemImage: "square.and.arrow.up") { shareAsImage(pin) }
                Divider()
                Button("Unpin", systemImage: "pin.slash", role: .destructive) { model.pins.unpin(pin) }
                    .tint(Theme.destructive)
                #if os(iOS)
                if let railSession {
                    RailSessionOverflowSection(id: railSession)
                }
                #endif
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuIndicator(.hidden)
            .accessibilityLabel("More")
        }
    }

    private func copyAsImage(_ markdown: String) {
        if let png = MarkdownExport.png(
            markdown: markdown,
            textSize: ChatStyle.bodySize,
            headings: 0.55,
            background: Theme.canvas,
            colorScheme: colorScheme
        ) {
            Pasteboard.setImage(png, ext: "png")
            Haptics.success()
        }
    }

    private func pinStem(_ pin: Pin) -> String {
        let base = pin.url.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: #"[^A-Za-z0-9._-]+"#, with: "-", options: .regularExpression)
        return base.isEmpty ? "pin" : base
    }

    private func shareAsImage(_ pin: Pin) {
        if let png = MarkdownExport.png(
            markdown: pin.body,
            textSize: ChatStyle.bodySize,
            headings: 0.55,
            background: Theme.canvas,
            colorScheme: colorScheme
        ) {
            Haptics.tap()
            ThreadExport.export(png, suggestedName: "\(pinStem(pin)).png", contentType: .png)
        }
    }

    private func shareAsMarkdown(_ pin: Pin) {
        Haptics.tap()
        ThreadExport.export(Data(pin.body.utf8), suggestedName: "\(pinStem(pin)).md", contentType: .plainText)
    }

    private func source(_ pin: Pin) -> some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text("\(pin.source.session) · \(pin.source.host)")
                .font(.footnote.weight(.medium))
            Text("\(pin.source.folder) · \(pin.pinned.formatted(date: .abbreviated, time: .shortened))")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func finishEditing() {
        editing = false
        guard var pin, text != pin.body else { return }
        pin.body = text
        model.pins.save(pin)
    }
}

/// A pin's bar: the window's toolbar in the Pinned window or sheet, the panel's bar beside a session.
private struct PinChrome<Actions: View>: ViewModifier {
    let inPanel: Bool
    let editing: Bool
    let pin: Pin?
    @ViewBuilder let actions: () -> Actions
    let done: () -> Void

    func body(content: Content) -> some View {
        if inPanel {
            // The message shows its own source and date under the bar, so the bar only says where you are.
            content.paneBar(title: editing ? "Edit" : "Pinned", subtitle: editing ? "" : pin?.source.session ?? "",
                            isRoot: false, hasOwnMenu: !editing && pin != nil, onClose: {}) {
                if editing {
                    ConfirmButton("Done", action: done)
                } else {
                    actions()
                }
            }
        } else {
            content
                .navigationTitle(editing ? "Edit" : "")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    if editing {
                        ToolbarItem(placement: .confirmationAction) {
                            ConfirmButton("Done", action: done)
                        }
                    } else if pin != nil {
                        ToolbarItemGroup(placement: .primaryAction) { actions() }
                    }
                }
        }
    }
}
