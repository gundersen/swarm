import SwiftUI

/// The text of one of your messages: inline markdown rendered, and pasted blocks shown as a
/// compact card instead of the agent's raw tags. Image paths are taken out by the bubble,
/// which shows the images apart.
struct MessageBody: View {
    let segments: [MessageSegment]
    /// Off for a queued message, whose right-click is its own menu rather than the text's.
    @Environment(\.textSelectable) private var selectable

    private func words(_ t: String) -> some View {
        let blocks = Self.paragraphs(of: t)
        return VStack(alignment: .leading, spacing: ChatStyle.space(Space.xs) + 2) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, part in
                // A step under replies, so the bubble stays compact.
                InlineMarkdown(FileLinks.linkify(part))
                    .font(ChatStyle.font(15))
                    .lineSpacing(ChatStyle.space(Space.xxs))
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                switch segment {
                case .text(let t):
                    #if os(macOS)
                    if selectable {
                        words(t).textSelection(.enabled).selectableTextTint()
                    } else {
                        words(t)
                    }
                    #else
                    words(t)
                    #endif
                case .pasted(let content):
                    PastedCard(content: content)
                }
            }
        }
    }
}

extension MessageBody {
    /// The text with image paths taken out, since they show as images.
    static func withoutPaths(_ text: String, _ paths: [String]) -> String {
        paths.reduce(text) { $0.replacingOccurrences(of: $1, with: "") }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Splits a user message into visually spaced paragraphs: blank lines always separate blocks,
    /// and a single newline after sentence-ending punctuation separates stacked prose lines (such
    /// as queued messages the agent joined with `\n`), while keeping lists and quotes tight.
    static func paragraphs(of text: String) -> [String] {
        guard text.contains("\n") else { return [text] }
        let lines = text.components(separatedBy: "\n")
        var blocks: [String] = []
        var current: [String] = []
        func isStructured(_ line: String) -> Bool {
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix(">") || t.hasPrefix("```") || t.hasPrefix("~~~")
                || t.range(of: #"^(?:[-*+]|\d+[.)])\s+"#, options: .regularExpression) != nil
        }
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if !current.isEmpty { blocks.append(current.joined(separator: "\n")); current = [] }
                continue
            }
            if let prev = current.last?.trimmingCharacters(in: .whitespaces),
               let lastChar = prev.last, ".?!".contains(lastChar),
               !isStructured(prev), !isStructured(trimmed) {
                blocks.append(current.joined(separator: "\n"))
                current = [line]
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { blocks.append(current.joined(separator: "\n")) }
        return blocks.isEmpty ? [text] : blocks
    }
}

extension EnvironmentValues {
    /// Whether a message's text can be selected.
    @Entry var textSelectable = true
}

/// Pasted text folded into one quiet line inside the bubble; tap for all of it.
private struct PastedCard: View {
    let content: String
    /// Split once, since a paste can run to thousands of lines.
    private let lines: [Substring]
    @State private var open = false

    init(content: String) {
        self.content = content
        lines = content.split(separator: "\n", omittingEmptySubsequences: false)
    }

    /// The most lines shown when opened: laying out more stalled the app.
    private static let shownLines = 300
    private var firstLine: String {
        lines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map(String.init) ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.xs)) {
            Button {
                withAnimation(Motion.quick) { open.toggle() }
            } label: {
                HStack(spacing: ChatStyle.space(Space.xs) + ChatStyle.space(Space.xxs)) {
                    Image(systemName: "doc.on.clipboard")
                        .font(ChatStyle.font(11, weight: .medium))
                    Text("Pasted · \(lines.count) \(lines.count == 1 ? "line" : "lines")")
                        .fontWeight(.medium)
                        .layoutPriority(1)
                    if !open, !firstLine.isEmpty {
                        Text(firstLine)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.down")
                        .font(ChatStyle.font(9, weight: .semibold))
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .font(ChatStyle.font(13))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                Text(lines.count > Self.shownLines ? lines.prefix(Self.shownLines).joined(separator: "\n") : content)
                    .font(ChatStyle.font(14))
                    .foregroundStyle(.primary.opacity(0.85))
                    .lineSpacing(ChatStyle.space(Space.xxs))
                    #if os(macOS)
                    .textSelection(.enabled).selectableTextTint()
                    #endif
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, ChatStyle.space(Space.sm))
                    .overlay(alignment: .leading) {
                        Capsule().fill(Theme.track).frame(width: 2)
                    }
                    .transition(.opacity)
                if lines.count > Self.shownLines {
                    Button("Copy All \(lines.count) Lines", systemImage: "doc.on.doc") { Pasteboard.string = content }
                        .buttonStyle(.plain)
                        .font(ChatStyle.font(13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.leading, ChatStyle.space(Space.sm))
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Pasted text, \(lines.count) lines")
    }
}
