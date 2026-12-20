import Foundation
import Observation

/// A message kept for later: a Markdown file you can edit, share and find in Files or Finder,
/// with its source in front matter.
struct Pin: Identifiable, Equatable {
    struct Source: Equatable {
        var session: String
        var host: String
        var folder: String
        var conversation: String?
        var message: String?
    }

    var url: URL
    var id: URL { url }
    var source: Source
    var pinned: Date
    /// The message as Markdown, which is what you edit.
    var body: String

    /// The start of the message as one run of text, without code blocks or Markdown marks: what the
    /// list shows, over a few lines.
    var preview: String {
        var inCode = false
        var lines: [String] = []
        for raw in body.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inCode.toggle(); continue }
            guard !inCode, !line.isEmpty else { continue }
            lines.append(String(line.drop { "#>*-+ ".contains($0) }))
            if lines.joined(separator: " ").count > 300 { break }
        }
        let plain = lines.joined(separator: " ").replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        return plain.isEmpty ? "Pinned message" : String(plain.prefix(300))
    }

    /// The first heading or line, without its Markdown marks.
    var title: String {
        let line = body.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("```") } ?? ""
        let plain = line.drop { "#>*-+ ".contains($0) }.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
        return plain.isEmpty ? "Pinned message" : String(plain.prefix(120))
    }
}

/// The pins, one Markdown file each in the Pinned folder: iCloud Drive's Swarm folder when available,
/// so every device shares them, otherwise the app's own folder.
@MainActor
@Observable
final class PinStore {
    private(set) var pins: [Pin] = [] {
        didSet {
            let next = Set(pins.compactMap(\.source.message))
            if next != pinnedMessages { pinnedMessages = next }
        }
    }
    /// O(1) lookup of pinned message ids for `ThreadList`.
    private(set) var pinnedMessages: Set<String> = []
    private(set) var folder: URL?
    /// Whether the folder is iCloud Drive's, shared with the other devices.
    private(set) var shared = false

    init() {
        Task { await locate() }
    }

    /// Finds the folder off the main thread, since iCloud's container can take a moment to answer.
    private func locate() async {
        let cloud = await Task.detached { FileManager.default.url(forUbiquityContainerIdentifier: nil) }.value
        let base = cloud?.appendingPathComponent("Documents")
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Pinned", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if cloud != nil { await Self.moveLocalPins(into: folder) }
        self.folder = folder
        shared = cloud != nil
        reload()
    }

    /// Moves pins made before this device had iCloud into the shared folder.
    private static func moveLocalPins(into folder: URL) async {
        let local = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pinned", isDirectory: true)
        guard local != folder,
              let files = try? FileManager.default.contentsOfDirectory(at: local, includingPropertiesForKeys: nil) else { return }
        await Task.detached {
            for file in files where file.pathExtension == "md" {
                var target = folder.appendingPathComponent(file.lastPathComponent)
                if FileManager.default.fileExists(atPath: target.path) {
                    target = folder.appendingPathComponent(file.deletingPathExtension().lastPathComponent + " (moved)")
                        .appendingPathExtension("md")
                }
                try? FileManager.default.setUbiquitous(true, itemAt: file, destinationURL: target)
            }
            try? FileManager.default.removeItem(at: local)
        }.value
    }

    /// Reads the folder again, picking up pins edited or added elsewhere. Off the main thread:
    /// reading a pin iCloud hasn't downloaded yet waits for the download, which can take a
    /// while or never end, so those wait for a later reload once they are here.
    func reload() {
        guard let folder else { return }
        let shared = shared
        reloads += 1
        let round = reloads
        Task {
            let read = await Task.detached { Self.read(folder, shared: shared) }.value
            guard round == reloads else { return }
            pins = read.pins
            // Pins still downloading: look again once iCloud has had a moment.
            if read.waiting, !retrying {
                retrying = true
                try? await Task.sleep(for: .seconds(5))
                retrying = false
                if round == reloads { reload() }
            }
        }
    }

    private var reloads = 0
    private var retrying = false

    /// The pins on this device, newest first, and whether any wait to come down from iCloud.
    private nonisolated static func read(_ folder: URL, shared: Bool) -> (pins: [Pin], waiting: Bool) {
        let keys: [URLResourceKey] = [.ubiquitousItemDownloadingStatusKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? [])
            .filter { $0.pathExtension == "md" }
        var waiting = false
        let here = files.filter { url in
            guard shared else { return true }
            let status = try? url.resourceValues(forKeys: Set(keys)).ubiquitousItemDownloadingStatus
            guard let status, status != .current else { return true }
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            waiting = true
            return false
        }
        let pins = here.compactMap { url in (try? String(contentsOf: url, encoding: .utf8)).map { parse($0, at: url) } }
            .sorted { $0.pinned > $1.pinned }
        return (pins, waiting)
    }

    func isPinned(message: String) -> Bool { pinnedMessages.contains(message) }

    func pin(_ text: String, source: Pin.Source) {
        guard let folder else { return }
        let now = Date()
        let url = Self.freeName(for: text, date: now, in: folder)
        let pin = Pin(url: url, source: source, pinned: now, body: text)
        write(pin)
        pins.insert(pin, at: 0)
    }

    func save(_ pin: Pin) {
        write(pin)
        if let i = pins.firstIndex(where: { $0.url == pin.url }) { pins[i] = pin }
    }

    func unpin(_ pin: Pin) {
        try? FileManager.default.removeItem(at: pin.url)
        pins.removeAll { $0.url == pin.url }
    }

    func unpin(message: String) {
        pins.filter { $0.source.message == message }.forEach(unpin)
    }

    private func write(_ pin: Pin) {
        try? Self.render(pin).write(to: pin.url, atomically: true, encoding: .utf8)
    }


    static func render(_ pin: Pin) -> String {
        var lines = ["---",
                     "session: \(pin.source.session)",
                     "host: \(pin.source.host)",
                     "folder: \(pin.source.folder)"]
        if let c = pin.source.conversation { lines.append("conversation: \(c)") }
        if let m = pin.source.message { lines.append("message: \(m)") }
        lines += ["pinned: \(pin.pinned.formatted(.iso8601))", "---", ""]
        return lines.joined(separator: "\n") + pin.body + (pin.body.hasSuffix("\n") ? "" : "\n")
    }

    nonisolated static func parse(_ text: String, at url: URL) -> Pin {
        var fields: [String: String] = [:]
        var body = text
        if text.hasPrefix("---\n"), let end = text.range(of: "\n---\n", range: text.index(text.startIndex, offsetBy: 4)..<text.endIndex) {
            for line in text[text.index(text.startIndex, offsetBy: 4)..<end.lowerBound].split(separator: "\n") {
                guard let colon = line.firstIndex(of: ":") else { continue }
                fields[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            body = String(text[end.upperBound...])
            if body.hasPrefix("\n") { body.removeFirst() }
        }
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return Pin(url: url,
                   source: .init(session: fields["session"] ?? "", host: fields["host"] ?? "",
                                 folder: fields["folder"] ?? "", conversation: fields["conversation"],
                                 message: fields["message"]),
                   pinned: fields["pinned"].flatMap { try? Date($0, strategy: .iso8601) } ?? modified ?? .distantPast,
                   body: body)
    }

    /// "2026-11-29 First words of it.md", numbered if that's taken.
    private static func freeName(for text: String, date: Date, in folder: URL) -> URL {
        let day = date.formatted(.iso8601.year().month().day())
        let words = Pin(url: folder, source: .init(session: "", host: "", folder: ""), pinned: date, body: text).title
            .components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted).joined()
            .split(separator: " ").prefix(8).joined(separator: " ")
        let base = "\(day) \(words.isEmpty ? "Pinned" : words)"
        var url = folder.appendingPathComponent(base).appendingPathExtension("md")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension("md")
            n += 1
        }
        return url
    }
}
