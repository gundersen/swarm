import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Download, in a file's menu: on the Mac into Downloads, shown in Finder; on iPhone and iPad
/// into the share sheet, to save to Files or send on.
struct DownloadButton: View {
    let host: Host
    let path: String

    var body: some View {
        Button("Download", systemImage: "arrow.down.circle") {
            Task { await FileDownload.start(path, on: host) }
        }
    }
}

@MainActor
enum FileDownload {
    static func start(_ path: String, on host: Host) async {
        let name = (path as NSString).lastPathComponent
        #if os(macOS)
        guard let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return NSSound.beep() }
        let url = free(name, in: folder.resolvingSymlinksInPath())
        do {
            try await RemoteFiles.download(path, on: host, to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            NSSound.beep()
        }
        #else
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await RemoteFiles.download(path, on: host, to: url)
            share(url)
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
        #endif
    }

    /// Several files: on the Mac into Downloads, shown together in Finder once they're all in;
    /// on iPhone and iPad into one share sheet, to save to Files or send on together.
    static func start(_ paths: [String], on host: Host) async {
        guard paths.count > 1 else {
            if let path = paths.first { await start(path, on: host) }
            return
        }
        #if os(macOS)
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return NSSound.beep() }
        let folder = downloads.resolvingSymlinksInPath()
        #else
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
            return UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
        #endif
        var saved: [URL] = []
        var failed = false
        for path in paths {
            // Named against the files saved so far, so two of the same name don't overwrite each other.
            let url = free((path as NSString).lastPathComponent, in: folder)
            do {
                try await RemoteFiles.download(path, on: host, to: url)
                saved.append(url)
            } catch {
                failed = true
            }
        }
        #if os(macOS)
        if failed { NSSound.beep() }
        if !saved.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(saved) }
        #else
        if failed { UINotificationFeedbackGenerator().notificationOccurred(.error) }
        if !saved.isEmpty { share(saved) }
        #endif
    }

    /// `name` in `folder`, or "name 2.ext", "name 3.ext" and so on when it's taken, as Safari names downloads.
    private static func free(_ name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var url = folder.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return url
    }

    #if os(iOS)
    /// Photos and videos straight into the Photos library, through temporary copies removed after.
    static func saveToPhotos(_ paths: [String], on host: Host) async {
        var saved: [URL] = []
        for path in paths {
            guard let url = TemporaryFiles.place(named: (path as NSString).lastPathComponent, folder: "Photos") else { continue }
            do {
                try await RemoteFiles.download(path, on: host, to: url)
                saved.append(url)
            } catch {
                TemporaryFiles.remove(url)
            }
        }
        guard !saved.isEmpty else { return UINotificationFeedbackGenerator().notificationOccurred(.error) }
        await PhotoLibrary.save(saved)
        for url in saved { TemporaryFiles.remove(url) }
    }

    private static func share(_ url: URL) { share([url]) }

    private static func share(_ urls: [URL]) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard let window = scene?.keyWindow, var top = window.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = window
            popover.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(sheet, animated: true)
    }
    #endif
}
