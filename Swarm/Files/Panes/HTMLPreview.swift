import SwiftUI
import WebKit
import UniformTypeIdentifiers

/// An HTML file rendered as a page. The page is the pane's text, so it shows unsaved edits;
/// what it links to by relative path (styles, scripts, images) comes from the host over SFTP.
struct HTMLPreview: View {
    let html: String
    let path: String
    var version = 0
    @State private var page: WebPage
    @State private var loadedVersion: Int?

    init(html: String, path: String, host: Host, version: Int = 0) {
        self.html = html
        self.path = path
        self.version = version
        var config = WebPage.Configuration()
        config.urlSchemeHandlers[URLScheme("swarm-file")!] = RemoteFileScheme(host: host)
        _page = State(initialValue: WebPage(configuration: config))
    }

    var body: some View {
        WebView(page)
            .task(id: "\(version)\n\(html)") {
                // Typing reloads after a pause; an explicit reload (version bump) reloads at once.
                if page.url != nil && loadedVersion == version { try? await Task.sleep(for: .milliseconds(400)) }
                guard !Task.isCancelled else { return }
                loadedVersion = version
                page.load(html: html, baseURL: RemoteFileScheme.url(for: (path as NSString).deletingLastPathComponent + "/"))
            }
    }
}

/// Serves `swarm-file:` URLs from the host's files, for a page's relative links.
struct RemoteFileScheme: URLSchemeHandler {
    let host: Host

    static func url(for path: String) -> URL {
        var parts = URLComponents()
        parts.scheme = "swarm-file"
        parts.host = "host"
        parts.path = path
        return parts.url ?? URL(string: "swarm-file://host/")!
    }

    func reply(for request: URLRequest) -> AsyncThrowingStream<URLSchemeTaskResult, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                guard let url = request.url else { continuation.finish(throwing: URLError(.badURL)); return }
                do {
                    let data = try await RemoteFiles.readData(url.path, on: host)
                    let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                    continuation.yield(.response(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: nil)))
                    continuation.yield(.data(data))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: URLError(.fileDoesNotExist))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
