import SwiftUI
import Redact

/// Personal data in a draft, found on the device by Desert Ant's Redact model before the
/// draft goes to an agent.
enum PersonalData {
    /// What's checked: only what does harm in the wrong place, a street address, an email
    /// address and the numbers below. Names and cities are fine to send to an agent.
    static let labels: Set<PersonalDataLabel> = sensitive.union([.streetName, .buildingNumber, .email])

    /// Finds that warrant red over yellow: what can move money or prove who someone is.
    static let sensitive: Set<PersonalDataLabel> = [.creditCard, .bankAccount, .routingNumber, .governmentID,
                                        .passport, .driversLicense, .taxID, .ssn]

    /// One model for the app. It downloads its weights (about 12 MB) on first use.
    private static let model = Redact()

    /// The scan running now; one at a time, so typing never stacks up model runs.
    @MainActor private static var running: Task<Redaction?, Never>?
    /// The last text scanned and what it held, so a repeat (like a check on send) is free.
    @MainActor private static var last: (body: String, found: Redaction?)?

    /// The draft with its personal data found, or nil when there's none or the check failed.
    @MainActor static func scan(_ text: String) async -> Redaction? {
        let body = body(of: text)
        guard !body.isEmpty else { return nil }
        while let current = running {
            _ = await current.value
            if Task.isCancelled { return nil }
        }
        if let last, last.body == body { return last.found }
        let task = Task { @MainActor () -> Redaction? in
            let found = try? await model.redaction(of: body, options: Options(labels: labels))
            let result = found?.items.isEmpty == false ? found : nil
            last = (body, result)
            running = nil
            return result
        }
        running = task
        return await task.value
    }

    /// A scan that gives up after `limit`, so a slow model never holds up a send.
    @MainActor static func scan(_ text: String, within limit: Duration) async -> Redaction? {
        let race = Race()
        return await withCheckedContinuation { done in
            Task { @MainActor in
                let found = await scan(text)
                if race.finish() { done.resume(returning: found) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: limit)
                if race.finish() { done.resume(returning: nil) }
            }
        }
    }

    @MainActor private final class Race {
        private var over = false
        func finish() -> Bool { defer { over = true }; return !over }
    }

    static func isSensitive(_ found: Redaction) -> Bool {
        found.items.contains { sensitive.contains($0.label) }
    }

    /// Amber for street and email addresses; red for money and identity.
    static let cautionColor = Theme.platformColor(Theme.palette.caution)
    static let dangerColor = Theme.platformColor(Theme.palette.danger)
    static let caution = Color(platformColor: cautionColor)
    static let danger = Color(platformColor: dangerColor)

    /// The draft without trailing whitespace, which is what's scanned: a trailing line break
    /// makes the model take a lone word, like "Done", for a name.
    static func body(of text: String) -> String {
        String(text[..<(text.lastIndex { !$0.isWhitespace }.map(text.index(after:)) ?? text.startIndex)])
    }

    /// Where the found items sit in `draft`, which may have changed since `scanned` was read:
    /// items before or after the edit move with the text, and items the edit touched drop out.
    static func ranges(_ found: Redaction, scanned: String, in draft: String) -> [(range: NSRange, item: Redaction.Item)] {
        let body = body(of: scanned)
        let old = scanned as NSString, new = draft as NSString
        var prefix = 0
        let limit = min(old.length, new.length)
        while prefix < limit, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix,
              old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) { suffix += 1 }
        let editEnd = old.length - suffix, shift = new.length - old.length
        return found.items.compactMap { item in
            let r = NSRange(item.range, in: body)
            if NSMaxRange(r) <= prefix { return (r, item) }
            if r.location >= editEnd { return (NSRange(location: r.location + shift, length: r.length), item) }
            return nil
        }
    }

    /// `draft` with placeholders in for the items still in it.
    static func redacted(_ found: Redaction, scanned: String, in draft: String) -> String {
        let text = NSMutableString(string: draft)
        for item in ranges(found, scanned: scanned, in: draft).sorted(by: { $0.range.location > $1.range.location }) {
            text.replaceCharacters(in: item.range, with: item.item.placeholder)
        }
        return text as String
    }
}

/// Beside the mic when the draft holds personal data: amber, or red for cards, accounts and
/// IDs. Tapping it puts placeholders in the draft for what was found; tapping again puts it back.
struct PersonalDataButton: View {
    let found: Redaction
    let redacted: Bool
    var size: CGFloat = 36
    /// Bumped to draw the eye when a send was held back for what was found.
    var nudge = 0
    let toggle: () -> Void

    var body: some View {
        let tint = PersonalData.isSensitive(found) ? PersonalData.danger : PersonalData.caution
        Button {
            Haptics.selection()
            toggle()
        } label: {
            Image(systemName: redacted ? "checkmark.shield.fill" : "exclamationmark.shield")
                .font(.system(size: size * 0.45, weight: .medium))
                .foregroundStyle(redacted ? Theme.onBackdrop : tint)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: nudge)
                .frame(width: size, height: size)
                .background(redacted ? AnyShapeStyle(tint) : AnyShapeStyle(Theme.fill), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(redacted ? "Personal data replaced. Click to put it back." : "Personal data: \(kinds). Click to replace it with placeholders.")
        .accessibilityLabel(redacted ? "Personal data replaced" : "Personal data found")
        .accessibilityValue(kinds)
        .accessibilityHint(redacted ? "Puts the original text back" : "Replaces it with placeholders")
        .contextMenu {
            Section(redacted ? "Replaced" : "Found") {
                ForEach(found.items) { item in
                    Text(redacted ? "\(item.placeholder) · \(item.original)" : "\(item.original) · \(item.label.displayName)")
                }
            }
            Button(redacted ? "Put Back" : "Replace with Placeholders",
                   systemImage: redacted ? "arrow.uturn.backward" : "checkmark.shield", action: toggle)
                .tint(.primary)
        }
        .transition(.scale(scale: 0.8).combined(with: .opacity))
    }

    private var kinds: String {
        var seen: [String] = []
        for item in found.items where !seen.contains(item.label.displayName) { seen.append(item.label.displayName) }
        return seen.joined(separator: ", ")
    }
}

/// Check for Personal Data in the View menu.
struct PersonalDataCommands: Commands {
    @AppStorage(DefaultsKey.checkPersonalData) private var on = true

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Toggle("Check for Personal Data", isOn: $on)
            Divider()
        }
    }
}
