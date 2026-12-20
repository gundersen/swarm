import Foundation

/// Messages sent from the app that the transcript doesn't show yet, and how the messages that
/// arrive in it settle them. An agent records a message typed while it works only when it
/// takes it up, so a message can stay pending for minutes.
struct PendingMessages {
    private enum Timing {
        static let expiry: TimeInterval = 30 * 60
        static let stuckAfter: TimeInterval = 15
    }

    private(set) var all: [PendingMessage] = []
    /// Messages that arrived in place of a pending one: they take its place as it goes, without
    /// an entrance of their own.
    private(set) var tookPlace: Set<String> = []
    /// The agent's own wrapping of a sent message, undone before matching.
    private let textForMatching: @Sendable (String) -> String

    init(textForMatching: @escaping @Sendable (String) -> String = { $0 }) {
        self.textForMatching = textForMatching
    }

    var isEmpty: Bool { all.isEmpty }

    func contains(_ id: PendingMessage.ID) -> Bool { all.contains { $0.id == id } }

    mutating func add(_ message: PendingMessage) { all.append(message) }

    mutating func remove(_ id: PendingMessage.ID) { all.removeAll { $0.id == id } }

    mutating func removeAll() { all.removeAll() }

    mutating func markTookPlace(_ ids: [String]) { tookPlace.formUnion(ids) }

    /// When an agent flushes multiple queued messages into a single newline-joined user turn,
    /// splits `arrived` back into the individual messages using the queued items currently pending.
    /// Returns nil unless at least two pending queued messages match in order and cover `arrived`.
    func splitMerged(_ arrived: String) -> [String]? {
        let queued = all.filter(\.queued)
        guard queued.count >= 2 else { return nil }
        let lines = arrived.components(separatedBy: "\n")
        guard lines.count >= 2 else { return nil }
        var starts: [Int] = []
        var searchFrom = 0
        for item in queued {
            let key = matchText(for: item)
            guard !key.isEmpty else { continue }
            var found: Int?
            for i in searchFrom..<lines.count {
                let normLine = normalized(lines[i])
                guard !normLine.isEmpty else { continue }
                if normLine == key || normLine.hasPrefix(key) || key.hasPrefix(normLine) {
                    found = i
                    break
                }
            }
            if let found {
                starts.append(found)
                searchFrom = found + 1
            }
        }
        guard starts.count >= 2, starts.first == 0 else { return nil }
        var parts: [String] = []
        for idx in starts.indices {
            let from = starts[idx]
            let to = idx + 1 < starts.count ? starts[idx + 1] : lines.count
            let chunk = lines[from..<to].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !chunk.isEmpty { parts.append(chunk) }
        }
        return parts.count >= 2 ? parts : nil
    }

    /// Marks `id` as sending now and moves it ahead of any remaining queued messages, keeping the
    /// remaining queued messages in their original order.
    mutating func promote(_ id: PendingMessage.ID) {
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        var item = all.remove(at: index)
        item.queued = false
        let target = all.firstIndex(where: \.queued) ?? all.endIndex
        all.insert(item, at: target)
    }

    /// Forgets everything, for a transcript that started over.
    mutating func reset(keepingMessages: Bool) {
        tookPlace = []
        if !keepingMessages { all = [] }
    }

    /// One sent a while ago that the agent hasn't taken up although it idles: a terminal menu
    /// may have taken the keys. Screen-synced entries are already in the agent's queue.
    func hasStuck(now: Date) -> Bool {
        all.contains { !$0.fromScreen && now.timeIntervalSince($0.sentAt) > Timing.stuckAfter }
    }

    /// Reconciles queued messages read off the agent's terminal screen (after relaunch or from
    /// another device) with locally tracked pending messages, keeping full local text and stable IDs.
    mutating func syncFromScreen(_ screenQueued: [String]) {
        var remaining = all
        var matchedIDs: Set<PendingMessage.ID> = []
        var additions: [PendingMessage] = []

        for raw in screenQueued {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = normalizedPrefix(trimmed)
            guard !key.isEmpty else { continue }
            if let idx = remaining.firstIndex(where: { !matchedIDs.contains($0.id) && matchesScreen(key, pending: $0) }) {
                matchedIDs.insert(remaining[idx].id)
            } else {
                additions.append(PendingMessage(text: trimmed, queued: true, fromScreen: true))
            }
        }

        remaining.removeAll { $0.fromScreen && !matchedIDs.contains($0.id) }
        remaining.append(contentsOf: additions)
        if remaining != all { all = remaining }
    }

    private func matchesScreen(_ key: String, pending: PendingMessage) -> Bool {
        let p = normalizedPrefix(pending.text)
        guard !p.isEmpty else { return false }
        return p == key || p.hasPrefix(key) || key.hasPrefix(p)
    }

    /// Normalized text without trailing truncation ellipses (`...` / `…`), for matching truncated screen previews.
    private func normalizedPrefix(_ s: String) -> String {
        var n = normalized(s)
        while let last = n.last, last == "." || last == "…" || last == " " {
            n.removeLast()
        }
        return n
    }

    private func matchText(for message: PendingMessage) -> String {
        message.fromScreen ? normalizedPrefix(message.text) : normalized(message.text)
    }

    /// Whether any arrival in `arrivals` matches a currently pending message, so the UI can swap
    /// the pending bubble for its transcript row without animating both in the stack at once.
    func wouldSettle(_ arrivals: [TranscriptArrival]) -> Bool {
        guard !all.isEmpty else { return false }
        return arrivals.contains { arrival in
            switch arrival {
            case .message(_, let text, let images):
                guard !text.isEmpty || images > 0 else { return false }
                let arrived = normalized(text)
                return all.contains { Self.matches(sent: matchText(for: $0), arrived: arrived, images: images) }
            case .answer(let text):
                guard !text.isEmpty else { return false }
                let arrived = normalized(text)
                return all.contains { Self.matches(sent: matchText(for: $0), arrived: arrived, images: 0) }
            case .imageSource(let path):
                guard !path.isEmpty else { return false }
                return all.contains { $0.text.contains(path) }
            }
        }
    }

    /// Settles what an arrival shows came through.
    mutating func settle(with arrival: TranscriptArrival, now: Date = .now) {
        guard !all.isEmpty else { return }
        switch arrival {
        case .message(let id, let text, let images):
            guard !text.isEmpty || images > 0 else { return }
            let arrived = normalized(text)
            if all.contains(where: { Self.matches(sent: matchText(for: $0), arrived: arrived, images: images) }) {
                tookPlace.insert(id)
            }
            settle(arrived, images: images, now: now)
        case .answer(let text):
            guard !text.isEmpty else { return }
            settle(normalized(text), images: 0, now: now)
        case .imageSource(let path):
            guard !path.isEmpty else { return }
            all.removeAll { $0.text.contains(path) }
        }
    }

    /// Drops pending copies of a message that arrived, and ones too old to still come. Matches
    /// either way round, since an agent may fold several queued messages into one.
    private mutating func settle(_ arrived: String, images: Int, now: Date) {
        let copy = self
        all.removeAll { p in
            Self.matches(sent: copy.matchText(for: p), arrived: arrived, images: images)
                || now.timeIntervalSince(p.sentAt) > Timing.expiry
        }
    }

    /// Whether a message that arrived as `arrived` with `images` is the one sent as `sent`, both
    /// normalized. A message of only images matches one that arrives with images and no text,
    /// since an agent may turn the uploaded paths into inline images and drop the paths.
    static func matches(sent: String, arrived: String, images: Int) -> Bool {
        if sent.isEmpty || arrived.isEmpty { return sent.isEmpty && arrived.isEmpty && images > 0 }
        return arrived.contains(sent) || sent.contains(arrived)
    }

    /// The paths of images the app uploaded with a message, which arrive as images instead.
    private static let uploadedImage = NSRegularExpression.fixed(#"\S*/\.cache/swarm/image-\S+"#)

    /// Text for matching sent against arrived, ignoring case, spacing, the agent's wrapping and
    /// uploaded image paths.
    func normalized(_ s: String) -> String {
        Self.uploadedImage.replacing(in: textForMatching(s), with: " ")
            .lowercased().components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Something in newly read lines that may settle a pending message.
enum TranscriptArrival: Equatable, Sendable {
    /// A user message, with how many images came with it.
    case message(id: String, text: String, images: Int)
    /// The result of a question the agent asked, when the agent records a message typed while
    /// it asked as the answer.
    case answer(String)
    /// The file a pasted image came from. An image sent alone arrives with no text to match,
    /// so its path is what settles the pending copy.
    case imageSource(String)
}
