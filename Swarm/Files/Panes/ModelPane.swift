import SwiftUI
#if os(macOS)
import AppKit
#endif

/// A 3D model to turn and zoom, with its size in millimeters under the name.
struct ModelPane: View {
    let doc: RemoteDocument
    var isRoot = true
    var onClose: () -> Void
    /// Set for an OpenSCAD design, rendered on the host, to show its code.
    var onShowSource: (() -> Void)? = nil
    private var isOpenSCAD: Bool { onShowSource != nil }
    @State private var loadedModel: LoadedModel?
    @State private var failed = false
    @State private var renderError: String?
    @State private var rendering = false
    @State private var camera = ModelCamera()

    var body: some View {
        Group {
            if let loadedModel {
                ModelSceneView(model: loadedModel, camera: camera)
                    .overlay(alignment: .bottomTrailing) {
                        ZoomControls(zoomOut: { camera.zoom(by: 1 / 1.5) }, fit: { camera.fit() },
                                     zoomIn: { camera.zoom(by: 1.5) })
                            .padding(Space.l)
                    }
                    .transition(.opacity)
            } else if let error = doc.error {
                LoadFailedState(name: doc.name, host: doc.host, symbol: "cube.transparent", error: error) { await load() }
            } else if let renderError {
                LoadFailedState(name: doc.name, host: doc.host, symbol: "cube.transparent", error: renderError, verb: "render") { await load() }
            } else if failed {
                EmptyState("Can't show \(doc.name)", symbol: "cube.transparent", message: "The file isn't a model this can read.")
            } else {
                VStack(spacing: Space.m) {
                    Loading()
                    if isOpenSCAD { Text("Rendering with OpenSCAD").font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }
        .fillsCanvas()
        .siblingKeys(doc)
        .paneBar(title: doc.name, subtitle: [doc.host.name, loadedModel?.size].compactMap { $0 }.joined(separator: " · "),
                 isRoot: isRoot, hasOwnMenu: true, onClose: onClose) { actions }
        .animation(Motion.gentle, value: loadedModel != nil)
        .task(id: "\(doc.id) \(doc.version)") { await load() }
        .reloadsFromHost(doc)
    }

    /// OpenSCAD designs render to STL on the host; a 3MF's meshes come unzipped from
    /// the host, and the file itself only when opened in its app.
    private func load() async {
        renderError = nil
        failed = false
        let data: Data
        let ext: String
        let name: String
        if isOpenSCAD {
            if doc.version == 0 { await doc.load() }
            rendering = true
            defer { rendering = false }
            do {
                data = try await RemoteFiles.renderSCAD(doc.path, on: doc.host)
            } catch {
                renderError = "OpenSCAD couldn't render it on \(doc.host.name). Open the code to check it."
                return
            }
            ext = "stl"
            name = ((doc.name as NSString).deletingPathExtension) + ".stl"
        } else if (doc.name as NSString).pathExtension.lowercased() == "3mf" {
            if doc.version == 0 { await doc.watch() }
            do {
                let parts = try await RemoteFiles.threeMFParts(doc.path, on: doc.host)
                let loaded = await Task.detached(priority: .userInitiated) { LoadedModel(threeMF: parts) }.value
                if let loaded { loadedModel = loaded } else { failed = true }
            } catch {
                renderError = RemoteFiles.describe(error, path: doc.path, host: doc.host)
            }
            return
        } else {
            if doc.data == nil { await doc.load() }
            guard let bytes = doc.data else { return }
            data = bytes
            ext = (doc.name as NSString).pathExtension
            name = doc.name
        }
        let loaded = await Task.detached(priority: .userInitiated) { LoadedModel(data: data, ext: ext, name: name) }.value
        if let loaded { loadedModel = loaded } else { failed = true }
    }

    #if os(macOS)
    /// Opens the file in its app: the copy downloaded for the view, or for a 3MF, one
    /// fetched now.
    private func openInApp() async {
        guard canOpenInApp else { return }
        if let file = loadedModel?.file { NSWorkspace.shared.open(file); return }
        if doc.data == nil { await doc.load() }
        guard let data = doc.data,
              let url = TemporaryFiles.write(data, named: doc.name, folder: "Files") else { return }
        NSWorkspace.shared.open(url)
    }
    #endif

    /// Only document kinds open in another app; an OpenSCAD design opens as its STL.
    private var canOpenInApp: Bool {
        TemporaryFiles.canOpen(isOpenSCAD ? "model.stl" : doc.name)
    }

    /// Open stays present and is enabled once loaded, for the same reason as `ImagePane.actions`.
    @ViewBuilder private var actions: some View {
        if let onShowSource {
            if loadedModel != nil, !rendering {
                Button { loadedModel = nil; Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                .help("Render Again")
                .accessibilityLabel("Render Again")
            }
            Button(action: onShowSource) { Image(systemName: "chevron.left.forwardslash.chevron.right") }
            .help("Code")
            .accessibilityLabel("Show Code")
        }
        #if os(macOS)
        if canOpenInApp {
            Button { Task { await openInApp() } } label: { Image(systemName: "arrow.up.forward.app") }
            .disabled(loadedModel == nil)
            .help("Open in its app (your slicer, say)")
            .accessibilityLabel("Open")
        }
        #endif
        FileWindowMenu(doc: doc)
    }
}

/// An OpenSCAD design: the rendered model, with its code a tap away.
struct SCADPane: View {
    let doc: RemoteDocument
    var isRoot: Bool
    var onClose: () -> Void
    var onOpenLink: (String) -> Void
    @State private var showsSource = false

    var body: some View {
        if showsSource {
            TextPane(doc: doc, isRoot: isRoot, onClose: onClose, onOpenLink: onOpenLink,
                         onShowModel: { withAnimation(Motion.gentle) { showsSource = false } })
        } else {
            ModelPane(doc: doc, isRoot: isRoot, onClose: onClose, onShowSource: { withAnimation(Motion.gentle) { showsSource = true } })
        }
    }
}
