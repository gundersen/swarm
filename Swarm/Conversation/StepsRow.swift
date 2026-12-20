import SwiftUI
import MarkdownUI

/// A run of tool calls in words ("Ran a command, read a file"), expanding into each step and its output.
struct StepsRow: View {
    let calls: [ToolCall]
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.sm)) {
            Button {
                withAnimation(Motion.quick) { open.toggle() }
            } label: {
                HStack(spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: Self.headerSymbol(for: calls))
                        .font(ChatStyle.font(12.5, weight: .regular))
                        .frame(width: ChatStyle.size(Size.stepIcon))
                    Self.headline(calls)
                        .lineLimit(Self.thoughtSentence(calls) == nil ? 1 : 2)
                        .fixedSize(horizontal: false, vertical: true)
                    if calls.contains(where: \.isError) {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(Theme.attention)
                            .accessibilityLabel("A step failed")
                    }
                    Image(systemName: "chevron.right")
                        .font(ChatStyle.font(.caption2, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .font(ChatStyle.font(14))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
                    // One step's row above already names it, so its output shows without a second header.
                    ForEach(calls, id: \.id) { StepDetail(call: $0, headless: calls.count == 1) }
                }
                .padding(.leading, ChatStyle.space(Space.xl) + ChatStyle.space(Space.xxs))
                .transition(.opacity.combined(with: .offset(y: -4)))
            }
        }
    }

    /// The symbol for the collapsed steps row: a single tool's icon, `brain` for thought-only runs,
    /// or `list.bullet` for several tools.
    nonisolated static func headerSymbol(for calls: [ToolCall]) -> String {
        let actions = calls.filter { $0.category != .thinking }
        if actions.isEmpty { return "brain" }
        return actions.count == 1 ? actions[0].symbol : "list.bullet"
    }

    /// The row's words: what the steps did, or a lone thought's first sentence.
    static func headline(_ calls: [ToolCall]) -> Text {
        // A lone thought reads as its first sentence; its icon says it's a thought.
        guard let sentence = thoughtSentence(calls) else { return Text(describe(calls)) }
        return Text(sentence).italic()
    }

    /// The first sentence of a run that is one thought with words, to show beside it.
    nonisolated static func thoughtSentence(_ calls: [ToolCall]) -> String? {
        guard calls.count == 1, let thought = calls.first, thought.category == .thinking else { return nil }
        let flat = thought.detail.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !flat.isEmpty else { return nil }
        if let end = flat.firstMatch(of: #/[.!?](\s|$)/#) { return String(flat[..<end.range.lowerBound]) + String(flat[end.range].prefix(1)) }
        return flat
    }

    /// The steps of the thread's last row that are settled while the agent works: without the
    /// running step or the newest thought, which the row of what it does now shows instead.
    nonisolated static func settled(_ calls: [ToolCall]) -> [ToolCall] {
        var calls = calls[...]
        if let last = calls.last, last.category != .thinking, last.result == nil { calls = calls.dropLast() }
        while calls.last?.category == .thinking { calls = calls.dropLast() }
        return Array(calls)
    }

    /// One step reads as what it did; several as what each kind did, naming up to two files
    /// or one command, in first-seen order. Thoughts fold in quietly alongside tool calls and
    /// show as "Thought" only when alone.
    nonisolated static func describe(_ calls: [ToolCall]) -> String {
        let actions = calls.filter { $0.category != .thinking }
        if actions.isEmpty {
            return calls.count <= 1 ? "Thought" : "Thought \(calls.count) times"
        }
        if actions.count == 1 { return done(actions[0]) }
        var order: [ToolCall.Category] = []
        var counts: [ToolCall.Category: Int] = [:]
        var files: [ToolCall.Category: Set<String>] = [:]
        for call in actions {
            let c = call.category
            if counts[c] == nil { order.append(c) }
            counts[c, default: 0] += 1
            if c == .read || c == .edit, !call.detail.isEmpty { files[c, default: []].insert(call.detail) }
        }
        let parts = order.map { c -> String in
            let ofKind = actions.filter { $0.category == c }
            if let names = files[c].map({ $0.map { ($0 as NSString).lastPathComponent }.sorted() }), (1...2).contains(names.count),
               Set(names).count == names.count {
                return "\(c == .read ? "read" : "edited") \(names.joined(separator: " and "))"
            }
            if ofKind.count == 1, c == .command || c == .agent || c == .search || c == .web {
                let words = done(ofKind[0])
                return words.prefix(1).lowercased() + words.dropFirst()
            }
            let n = files[c].map { max($0.count, 1) } ?? counts[c] ?? 1
            return phrase(c, n)
        }
        guard let first = parts.first else { return "" }
        let joined = ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
        return joined
    }

    /// A finished step in words: "Ran the tests" for "Run the tests". A step named by its
    /// command line reads as running a command, the line itself being in its detail.
    nonisolated static func done(_ call: ToolCall) -> String {
        let summary = call.summary.trimmingCharacters(in: .whitespaces)
        // A step that never ended, cut off by an interrupt, keeps its name as it was given.
        if call.result == nil, call.category != .thinking { return summary.isEmpty ? "Run a command" : summary }
        if let words = StepWords.done(summary) { return words }
        if call.category == .command {
            let line = call.detail.split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            if summary.isEmpty || summary == line { return "Ran a command" }
        }
        return summary
    }

    nonisolated private static func phrase(_ c: ToolCall.Category, _ n: Int) -> String {
        let one = n == 1
        switch c {
        case .command: return one ? "ran a command" : "ran \(n) commands"
        case .read: return one ? "read a file" : "read \(n) files"
        case .edit: return one ? "edited a file" : "edited \(n) files"
        case .search: return one ? "searched" : "searched \(n) times"
        case .web: return one ? "looked something up" : "looked up \(n) things"
        case .agent: return one ? "ran an agent" : "ran \(n) agents"
        case .plan: return "updated the plan"
        case .thinking: return one ? "thought" : "thought \(n) times"
        case .question: return one ? "asked a question" : "asked \(n) questions"
        case .other: return one ? "used a tool" : "used \(n) tools"
        }
    }
}

extension ToolCall {
    /// What a right-click on the step copies: its command, path, pattern or link, and its output.
    var copyItems: [MenuAction] {
        var items: [MenuAction] = []
        let detail = detail
        if !detail.isEmpty, !detailIsProse {
            switch category {
            case .command:
                items.append(MenuAction("Copy Command", symbol: "terminal") { Pasteboard.string = detail })
            case .read, .edit:
                items.append(MenuAction("Copy Path", symbol: "doc") { Pasteboard.string = detail })
                let name = (detail as NSString).lastPathComponent
                items.append(MenuAction("Copy Name", symbol: "textformat") { Pasteboard.string = name })
            case .search:
                items.append(MenuAction("Copy Pattern", symbol: "magnifyingglass") { Pasteboard.string = detail })
            case .web:
                items.append(MenuAction("Copy Link", symbol: "link") { Pasteboard.string = detail })
            default:
                break
            }
        }
        if category == .thinking, !detail.isEmpty {
            items.append(MenuAction("Copy Thought", symbol: "doc.on.doc") { Pasteboard.string = detail })
        }
        if edits.isEmpty, let result, !result.isEmpty {
            items.append(MenuAction("Copy Output", symbol: "doc.on.doc") { Pasteboard.string = result })
        }
        return items
    }
}

private struct StepDetail: View {
    let call: ToolCall
    var headless = false
    @State private var expanded = false
    private var open: Bool { headless || expanded }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
            if call.category == .thinking, !headless {
                // In an opened run a thought reads in full, with no header of its own to open.
                HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: call.symbol)
                        .font(ChatStyle.font(.subheadline))
                        .foregroundStyle(.secondary)
                        .frame(width: ChatStyle.size(Size.stepIcon))
                    StepProse(text: call.detail.isEmpty ? "Thought" : call.detail)
                }
            } else if !headless { header }
            if call.category == .thinking, !headless {
                EmptyView()
            } else if open {
                output
            } else if let line = preview {
                Text(line)
                    .mono(ChatStyle.codeSize(11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, ChatStyle.size(Size.stepIcon) + ChatStyle.space(Space.s))
                    .padding(.top, -ChatStyle.space(Space.xs))
            }
        }
        .menu { call.copyItems }
    }

    /// A command's last line of output, so a closed step still says how it ended.
    private var preview: String? {
        guard call.category == .command, call.edits.isEmpty, let result = call.result else { return nil }
        return result.split(separator: "\n").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { String($0.trimmingCharacters(in: .whitespaces).prefix(200)) }
    }

    private var header: some View {
            Button {
                withAnimation(Motion.quick) { expanded.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: call.symbol).frame(width: ChatStyle.size(Size.stepIcon))
                    Text(call.category == .thinking ? call.summary : StepsRow.done(call)).lineLimit(open ? nil : 1)
                    if !call.edits.isEmpty {
                        let n = DiffView.counts(call.edits)
                        HStack(spacing: ChatStyle.space(Space.xs)) {
                            if n.added > 0 { Text("+\(n.added)").foregroundStyle(Theme.Diff.added) }
                            if n.removed > 0 { Text("−\(n.removed)").foregroundStyle(Theme.Diff.removed) }
                        }
                        .font(ChatStyle.font(.caption).monospacedDigit())
                    }
                    Spacer(minLength: 0)
                }
                .font(ChatStyle.font(.subheadline))
                .foregroundStyle(call.isError ? Theme.attention : .secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
    }

    private var output: some View {
                VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
                    if !call.detail.isEmpty {
                        if call.detailIsProse {
                            StepProse(text: call.detail)
                        } else {
                            Text(call.detail).mono(ChatStyle.codeSize(12)).textSelection(.enabled).selectableTextTint()
                        }
                    }
                    if !call.edits.isEmpty {
                        DiffView(changes: call.edits, fileName: (call.detail as NSString).lastPathComponent)
                    } else if let result = call.result, !result.isEmpty {
                        Divider()
                        if call.resultIsProse {
                            StepProse(text: result)
                        } else {
                            Text(result).mono(ChatStyle.codeSize(11.5)).foregroundStyle(.secondary).lineLimit(16).textSelection(.enabled).selectableTextTint()
                        }
                    }
                }
                .padding(ChatStyle.space(Space.m))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface, in: RoundedRectangle.rounded(Radius.m))
                .transition(.opacity)
    }
}

/// A step's writing, such as a prompt or an agent's report, as Markdown a size under replies.
private struct StepProse: View {
    let text: String

    var body: some View {
        Markdown(MarkdownDepth.bounded(text))
            .markdownTheme(.chat)
            .markdownTextStyle { FontSize(ChatStyle.size(15)) }
            .textSelection(.enabled).selectableTextTint()
    }
}
