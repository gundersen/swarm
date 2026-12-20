import Foundation
import os
import Citadel
import NIOCore

/// File access over SFTP on the pooled connection.
enum RemoteFiles {
    /// Folders first. A directory is S_IFDIR, or ls -l's leading "d" when the server
    /// omits permissions. A link to a folder, such as ~/Notes to a vault in iCloud, lists as a folder.
    static func list(_ path: String, on host: Host) async throws -> [RemoteEntry] {
        #if DEBUG
        if DemoMode.isOn { return DemoFiles.list(path) }
        #endif
        return try await withSFTP(host) { sftp in
            let path = try await expand(path, sftp)
            let names = try await sftp.listDirectory(atPath: path)
            let base = path.hasSuffix("/") ? path : path + "/"
            var entries: [RemoteEntry] = []
            for c in names.flatMap(\.components) where c.filename != "." && c.filename != ".." {
                let perms = c.attributes.permissions ?? 0
                var isDir = (perms & 0o170000) == 0o040000 || c.longname.hasPrefix("d")
                if (perms & 0o170000) == 0o120000 || c.longname.hasPrefix("l"),
                   let target = try? await sftp.getAttributes(at: base + c.filename) {
                    isDir = ((target.permissions ?? 0) & 0o170000) == 0o040000
                }
                entries.append(RemoteEntry(name: c.filename, path: base + c.filename, isDirectory: isDir,
                                           size: c.attributes.size ?? 0,
                                           modified: c.attributes.accessModificationTime?.modificationTime))
            }
            return entries.sorted { a, b in
                if a.isDirectory != b.isDirectory { return a.isDirectory }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    static func read(_ path: String, on host: Host) async throws -> (String, Date?) {
        #if DEBUG
        if DemoMode.isOn { return (DemoFiles.read(path) ?? "", Date.now.addingTimeInterval(-3600)) }
        #endif
        return try await withSFTP(host) { sftp in
            let path = try await expand(path, sftp)
            let file = try await sftp.openFile(filePath: path, flags: .read)
            let attrs = try? await file.readAttributes()
            let buffer = try await file.readAll()
            try? await file.close()
            guard let text = String(buffer: buffer).nilIfInvalid else { throw SwarmError.other("Not a text file.") }
            return (text, attrs?.accessModificationTime?.modificationTime)
        }
    }

    static func readData(_ path: String, on host: Host) async throws -> Data {
        try await withSFTP(host) { sftp in
            let path = try await expand(path, sftp)
            let file = try await sftp.openFile(filePath: path, flags: .read)
            let buffer = try await file.readAll()
            try? await file.close()
            return Data(buffer.readableBytesView)
        }
    }

    /// Copies a file from the host to `url` a piece at a time, so a large file, such as a video,
    /// never sits in memory whole.
    static func download(_ path: String, on host: Host, to url: URL) async throws {
        #if DEBUG
        if DemoMode.isOn { return try DemoFiles.download(path, to: url) }
        #endif
        try await withSFTP(host, timeout: nil) { sftp in
            let path = try await expand(path, sftp)
            let file = try await sftp.openFile(filePath: path, flags: .read)
            do {
                guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
                let out = try FileHandle(forWritingTo: url)
                defer { try? out.close() }
                var offset: UInt64 = 0
                while true {
                    try Task.checkCancellation()
                    let piece = try await file.read(from: offset, length: 1 << 20)
                    guard piece.readableBytes > 0 else { break }
                    try out.write(contentsOf: piece.readableBytesView)
                    offset += UInt64(piece.readableBytes)
                }
                try? await file.close()
            } catch {
                try? await file.close()
                try? FileManager.default.removeItem(at: url)
                throw error
            }
        }
    }

    /// Uploads an image fitted by `ImageFit` to ~/.cache/swarm under a timestamped,
    /// randomly tagged name, and returns its absolute path.
    static func upload(_ original: Data, ext originalExt: String, on host: Host) async throws -> String {
        let (data, ext) = await Task.detached(priority: .userInitiated) { ImageFit.fitted(original, ext: originalExt) }.value
        return try await withSFTP(host) { sftp in
            let home = try await sftp.getRealPath(atPath: ".")
            let dir = home + "/.cache/swarm"
            try? await sftp.createDirectory(atPath: home + "/.cache")
            try? await sftp.createDirectory(atPath: dir)
            var privateDir = SFTPFileAttributes()
            privateDir.permissions = 0o700
            try? await sftp.setAttributes(at: dir, to: privateDir)
            let stamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
                .replacingOccurrences(of: ":", with: "")
            let path = "\(dir)/image-\(stamp)-\(UUID().uuidString.prefix(6).lowercased()).\(ext)"
            var privateFile = SFTPFileAttributes()
            privateFile.permissions = 0o600
            let file = try await sftp.openFile(filePath: path, flags: [.write, .create, .truncate], attributes: privateFile)
            try await file.write(ByteBuffer(bytes: data), at: 0)
            try await file.close()
            return path
        }
    }

    /// The file's modification time and size, to tell a change apart even within the second
    /// the modification time counts in.
    static func stamp(_ path: String, on host: Host) async throws -> FileStamp {
        #if DEBUG
        if DemoMode.isOn { return FileStamp(modified: Date.now.addingTimeInterval(-3600), size: nil) }
        #endif
        return try await withSFTP(host) { sftp in
            let attrs = try await sftp.getAttributes(at: try await expand(path, sftp))
            return FileStamp(modified: attrs.accessModificationTime?.modificationTime, size: attrs.size)
        }
    }

    static func modified(_ path: String, on host: Host) async throws -> Date? {
        #if DEBUG
        if DemoMode.isOn { return Date.now.addingTimeInterval(-3600) }
        #endif
        return try await withSFTP(host) { sftp in
            try await sftp.getAttributes(at: try await expand(path, sftp)).accessModificationTime?.modificationTime
        }
    }

    /// Saves through a sibling temp file with the original's permissions, moving the original aside
    /// first since SFTP v3 rename won't replace a file. A failed swap restores the original.
    /// A symlink is saved through to its target, so the link stays a link.
    static func write(_ text: String, to path: String, on host: Host) async throws -> Date? {
        try await withSFTP(host) { sftp in
            let given = try await expand(path, sftp)
            let path = (try? await sftp.getRealPath(atPath: given)) ?? given
            let tag = UUID().uuidString.prefix(6)
            let tmp = path + ".swarm-new-\(tag)"
            let old = path + ".swarm-old-\(tag)"
            // Created private, so the text is never readable by others before the original's permissions are copied.
            var privateFile = SFTPFileAttributes()
            privateFile.permissions = 0o600
            let file = try await sftp.openFile(filePath: tmp, flags: [.write, .create, .truncate], attributes: privateFile)
            do {
                try await file.write(ByteBuffer(string: text), at: 0)
                try await file.close()
            } catch {
                try? await file.close()
                try? await sftp.remove(at: tmp)
                throw error
            }
            let existing = try? await sftp.getAttributes(at: path)
            if let perms = existing?.permissions {
                var a = SFTPFileAttributes()
                a.permissions = perms
                try? await sftp.setAttributes(at: tmp, to: a)
            }
            if existing != nil {
                try await sftp.rename(at: path, to: old)
                do {
                    try await sftp.rename(at: tmp, to: path)
                } catch {
                    try? await sftp.rename(at: old, to: path)
                    try? await sftp.remove(at: tmp)
                    throw error
                }
                try? await sftp.remove(at: old)
            } else {
                try await sftp.rename(at: tmp, to: path)
            }
            return try? await sftp.getAttributes(at: path).accessModificationTime?.modificationTime
        }
    }

    /// The home folder on the host, where SFTP starts.
    static func home(on host: Host) async throws -> String {
        #if DEBUG
        if DemoMode.isOn { return "/Users/you" }
        #endif
        return try await withSFTP(host) { try await $0.getRealPath(atPath: ".") }
    }

    /// Expands ~ through the server's "." since SFTP doesn't.
    private static func expand(_ path: String, _ sftp: SFTPClient) async throws -> String {
        guard path == "~" || path.hasPrefix("~/") else { return path }
        let home = try await sftp.getRealPath(atPath: ".")
        return path == "~" ? home : home + path.dropFirst(1)
    }

    /// The working directory of a session's active pane.
    static func currentDirectory(of session: TmuxSession, on host: Host) async -> String {
        #if DEBUG
        if DemoMode.isOn { return session.path }
        #endif
        return (try? await ConnectionPool.shared.run(TmuxCommand(session).currentPath, on: host)) ?? session.path
    }

    /// Finds a path from an agent's message on the host: as written, else relative to
    /// each folder, else a match a few levels under the first, skipping dependencies.
    static func resolve(_ path: String, from folders: [String], on host: Host) async -> (path: String, isDirectory: Bool)? {
        let relative = !(path.hasPrefix("/") || path.hasPrefix("~"))
        let candidates = relative ? folders.map { ($0 as NSString).appendingPathComponent(path) } : [path]
        var script = "for p in \(candidates.map(shellPath).joined(separator: " ")); do "
            + "if [ -e \"$p\" ]; then [ -d \"$p\" ] && echo \"D $p\" || echo \"F $p\"; exit 0; fi; done; "
        if relative, let base = folders.first {
            let clean = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
            script += "f=$(find \(shellPath(base)) -maxdepth 6 \\( -name node_modules -o -name .git -o -name .build -o -name DerivedData -o -name Pods \\) -prune "
                + "-o -path \(shellQuoted("*/" + clean)) -print 2>/dev/null | head -n 1); "
                + "[ -n \"$f\" ] && { [ -d \"$f\" ] && echo \"D $f\" || echo \"F $f\"; }"
        }
        let find = RemoteCommand(.line(script), timeout: 8, retry: .idempotent) { out -> (path: String, isDirectory: Bool)? in
            guard let line = out.split(separator: "\n").last(where: { $0.hasPrefix("D ") || $0.hasPrefix("F ") }) else { return nil }
            return (String(line.dropFirst(2)), line.hasPrefix("D "))
        }
        return try? await ConnectionPool.shared.run(find, on: host)
    }

    /// Files under `folder` whose name contains `query`, ignoring case, as paths. Ripgrep lists
    /// them where the host has it, which skips what .gitignore does; otherwise find, without the usual build folders.
    static func search(_ query: String, under folder: String, on host: Host, limit: Int = 300) async throws -> [String] {
        let script = "\(inFolder(folder)) || exit 1; "
            + "{ if command -v rg >/dev/null 2>&1; then rg --files --hidden -g '!.git' 2>/dev/null; "
            + "else find . \\( -name node_modules -o -name .git -o -name .build -o -name DerivedData -o -name Pods \\) -prune "
            + "-o -type f -print 2>/dev/null | sed 's|^\\./||'; fi; } "
            + "| awk -F/ -v q=\(shellQuoted(query.lowercased())) 'index(tolower($NF), q)' | head -n \(limit)"
        let base = folder.hasSuffix("/") ? folder : folder + "/"
        let find = RemoteCommand(.line(script), timeout: 20, retry: .idempotent) { out in
            out.split(separator: "\n").map { base + $0 }
        }
        return try await ConnectionPool.shared.run(find, on: host)
    }

    /// A file whose contents match a search: the first matching line, trimmed.
    struct ContentHit: Hashable {
        let path: String
        let line: Int
        let text: String
    }

    /// Files under `folder` containing `query`, ignoring case, at most one line each. Ripgrep
    /// where the host has it, which skips binaries and what .gitignore does; otherwise grep.
    static func searchContents(_ query: String, under folder: String, on host: Host, limit: Int = 200) async throws -> [ContentHit] {
        let q = shellQuoted(query)
        let script = "\(inFolder(folder)) || exit 1; "
            + "if command -v rg >/dev/null 2>&1; then rg -i -F -m 1 -n --null --no-heading --hidden -g '!.git' --max-columns 300 -- \(q) . 2>/dev/null; "
            + "else grep -rIin -F -m 1 --null --exclude-dir=node_modules --exclude-dir=.git --exclude-dir=.build "
            + "--exclude-dir=DerivedData --exclude-dir=Pods -- \(q) . 2>/dev/null; fi | head -n \(limit)"
        let base = folder.hasSuffix("/") ? folder : folder + "/"
        let find = RemoteCommand(.line(script), timeout: 25, retry: .idempotent) { out in
            out.split(separator: "\n").compactMap { row -> ContentHit? in
                guard let nul = row.firstIndex(of: "\u{0}") else { return nil }
                var file = String(row[..<nul])
                if file.hasPrefix("./") { file.removeFirst(2) }
                let rest = row[row.index(after: nul)...]
                guard let colon = rest.firstIndex(of: ":"), let line = Int(rest[..<colon]) else { return nil }
                let text = rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                return ContentHit(path: base + file, line: line, text: String(text.prefix(200)))
            }
        }
        return try await ConnectionPool.shared.run(find, on: host)
    }

    /// Whether the folder exists on the host; nil when the host didn't answer.
    static func folderExists(_ path: String, on host: Host) async -> Bool? {
        #if DEBUG
        if DemoMode.isOn { return true }
        #endif
        let script = "[ -d \(shellPath(path)) ] && echo @yes || echo @no"
        let check = RemoteCommand(.line(script), timeout: 8, retry: .idempotent) { out -> Bool? in
            out.contains("@yes") ? true : out.contains("@no") ? false : nil
        }
        return try? await ConnectionPool.shared.run(check, on: host)
    }

    /// The deepest existing folder along the path.
    static func nearestFolder(of path: String, on host: Host) async -> String? {
        let script = "p=\(shellPath(path)); while [ ! -d \"$p\" ] && [ \"$p\" != / ] && [ -n \"$p\" ]; do p=$(dirname \"$p\"); done; echo \"@dir:$p\""
        let find = RemoteCommand(.line(script), timeout: 8, retry: .idempotent) { out -> String? in
            guard let line = out.split(separator: "\n").last(where: { $0.hasPrefix("@dir:") }) else { return nil }
            let dir = String(line.dropFirst(5))
            return dir.isEmpty ? nil : dir
        }
        return try? await ConnectionPool.shared.run(find, on: host)
    }

    /// SFTP status codes as readable sentences.
    static func describe(_ error: Error, path: String, host: Host) -> String {
        guard let status = error as? SFTPMessage.Status else { return error.localizedDescription }
        let name = (path as NSString).lastPathComponent
        switch status.errorCode {
        case .noSuchFile, .eof:
            guard !name.isEmpty else { return "No file was given to open." }
            return "There's no \(name) at \(path) on \(host.name). The path may be wrong, or the file moved."
        case .permissionDenied:
            return "You don't have permission to read \(path) on \(host.name)."
        case .noConnection, .connectionLost:
            return "Lost the connection to \(host.name). Try again."
        default:
            return status.message.isEmpty ? "Couldn't open \(path) on \(host.name)." : status.message
        }
    }

    /// Opens a new channel to the host's files on the next request, for a reload after an
    /// error: the old one may have stopped answering.
    static func reconnect(_ host: Host) async {
        await ConnectionPool.shared.resetSFTP(host)
    }

    /// Runs `body` on the host's SFTP channel. Gives up after `timeout`, resetting the channel:
    /// a request that never came back kept its place at the gate, and once four had, nothing
    /// else reached the host, an image to send included. Downloads, which take as long as the
    /// file does, pass nil.
    private static func withSFTP<T: Sendable>(_ host: Host, timeout: Duration? = .seconds(60),
                                              _ body: @escaping @Sendable (SFTPClient) async throws -> T) async throws -> T {
        await SFTPGate.shared.enter(host.name)
        defer { Task { await SFTPGate.shared.leave(host.name) } }
        let sftp: SFTPClient
        do {
            sftp = try await ConnectionPool.shared.sftp(for: host)
        } catch {
            Logger.ssh.error("sftp open on \(host.name, privacy: .public): \(String(describing: error), privacy: .public)")
            throw error
        }
        do {
            guard let timeout else { return try await body(sftp) }
            return try await Deadline.run(within: timeout) { try await body(sftp) }
        } catch let error as Deadline.Missed {
            Logger.ssh.error("sftp on \(host.name, privacy: .public) timed out")
            await ConnectionPool.shared.resetSFTP(host)
            throw error
        } catch {
            Logger.ssh.error("sftp on \(host.name, privacy: .public): \(String(describing: error), privacy: .public)")
            // A request the server refused, such as a missing file, leaves the channel fine.
            if !sftp.isActive { await ConnectionPool.shared.resetSFTP(host) }
            throw error
        }
    }
}

/// A few SFTP requests per host at a time, on the host's one SFTP channel, so a README with
/// many images doesn't send them all at once.
private actor SFTPGate {
    static let shared = SFTPGate()
    private let limit = 4
    private var open: [String: Int] = [:]
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

    func enter(_ host: String) async {
        if open[host, default: 0] < limit {
            open[host, default: 0] += 1
            return
        }
        await withCheckedContinuation { waiting[host, default: []].append($0) }
    }

    func leave(_ host: String) {
        if let next = waiting[host]?.first {
            waiting[host]?.removeFirst()
            next.resume()
        } else {
            open[host, default: 1] -= 1
        }
    }
}

private extension String {
    var nilIfInvalid: String? { contains("\u{0}") ? nil : self }
}

/// Runs work with a time limit, returning when the limit passes even if the work never ends:
/// a task group would wait for a request that ignores cancellation.
enum Deadline {
    struct Missed: Error, LocalizedError {
        var errorDescription: String? { "The host took too long to answer." }
    }

    static func run<T: Sendable>(within limit: Duration, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let done = OSAllocatedUnfairLock(initialState: false)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            @Sendable func finish(_ result: Result<T, Error>) {
                guard done.withLock({ was in defer { was = true }; return !was }) else { return }
                continuation.resume(with: result)
            }
            let job = Task {
                do { finish(.success(try await work())) } catch { finish(.failure(error)) }
            }
            Task {
                try? await Task.sleep(for: limit)
                job.cancel()
                finish(.failure(Missed()))
            }
        }
    }
}
