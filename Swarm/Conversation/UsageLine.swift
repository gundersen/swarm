import SwiftUI

/// The plan side of the line under the composer: a ring for the window closest to its cap,
/// and a warning when billed to an API key. Tap for each limit, its reset and context.
struct UsageLine: View {
    let usage: SessionUsage
    var account: AgentAccount? = nil
    /// The agent's words for billing an API key, shown while `usage` says it does.
    var apiKeyNote: APIKeyNote? = nil
    /// Opening the detail: reads the account and usage again, so they're current as you look.
    var onOpen: () -> Void = {}
    @State private var showing = false
    /// On the Mac, the pointer over the ring: its percentage shows beside it.
    @State private var hovering = false

    /// The ring's window and how full it is: the plan window closest to its cap, else the context.
    private var shown: (label: String, percent: Int) {
        if let limit = usage.tightest { return (limit.label, limit.percent) }
        return ("Context", usage.contextPercent ?? 0)
    }

    /// How far the tap area reaches past the ring on touch, taken back from layout.
    #if os(iOS)
    private static let reach = (h: Space.s, v: Space.m)
    #else
    private static let reach = (h: Space.xs, v: Space.xs)
    #endif

    var body: some View {
        HStack(spacing: Space.s) {
            if usage.onAPIKey, let apiKeyNote {
                Label("API key", systemImage: "exclamationmark.triangle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(Theme.attention)
                    .help(apiKeyNote.help)
                    .accessibilityLabel(apiKeyNote.accessibilityLabel)
            }
            Button { showing = true; onOpen() } label: {
                HStack(spacing: Space.xs) {
                    if hovering {
                        Text("\(shown.percent)%")
                            .monospacedDigit()
                            .foregroundStyle(Theme.usage(shown.percent) ?? .secondary)
                            .transition(.opacity)
                    }
                    UsageRing(percent: shown.percent)
                        .frame(width: ChatStyle.size(14), height: ChatStyle.size(14))
                }
                .padding(Space.xs)
                .padding(.horizontal, Self.reach.h)
                .padding(.vertical, Self.reach.v)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, -Self.reach.h)
            .padding(.vertical, -Self.reach.v)
            #if os(macOS)
            .onHover { over in withAnimation(Motion.quick) { hovering = over } }
            #endif
            .accessibilityLabel("Usage")
            .accessibilityValue("\(shown.label) \(shown.percent)%")
            .popover(isPresented: $showing) {
                UsageDetail(usage: usage, account: account, apiKeyNote: apiKeyNote)
                    .presentationCompactAdaptation(.popover)
            }
        }
        .font(ChatStyle.font(13))
        .padding(.horizontal, Space.s)
    }
}

extension Theme {
    /// A plan window's color by how full it is: amber from 80%, red from 95%, nil below. `swarm
    /// usage` colors a terminal the same (`UsageReport.Level` in host/SwarmTools).
    static func usage(_ percent: Int) -> Color? {
        percent >= 95 ? destructive : percent >= 80 ? warning : nil
    }
}

/// A thin ring filled to the percentage: orange from 80%, red from 95%.
struct UsageRing: View {
    let percent: Int
    var body: some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: 2)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(percent, 0), 100)) / 100)
                .stroke(Theme.usage(percent) ?? Color.secondary,
                        style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(Motion.gentle, value: percent)
    }
}

private struct UsageDetail: View {
    let usage: SessionUsage
    let account: AgentAccount?
    let apiKeyNote: APIKeyNote?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if usage.onAPIKey, let apiKeyNote {
                Label {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("Billed to an API key").font(.subheadline.weight(.semibold))
                        Text(apiKeyNote.detail)
                            .font(.footnote).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.attention)
                }
                Divider()
            }
            if let account {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(account.email)
                        .font(.subheadline.weight(.semibold))
                        .textSelection(.enabled).selectableTextTint()
                    let line = [account.plan, account.organization]
                        .compactMap { $0 }.joined(separator: " · ")
                    if !line.isEmpty {
                        Text(line).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Divider()
            }
            // An agent with no plan, such as one on a local model, shows only its context.
            if !usage.limits.isEmpty {
                Text("Plan usage").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(usage.limits) { limit in
                    row(limit.label,
                        detail: limit.resetsAt.map { "Resets \($0.formatted(.dateTime.weekday(.abbreviated).hour().minute()))" },
                        percent: limit.percent)
                }
            }
            if let context = usage.contextPercent {
                if !usage.limits.isEmpty { Divider() }
                row("Context", detail: nil, percent: context)
            }
        }
        .padding(Space.l)
        .frame(width: 300)
    }

    private func row(_ title: String, detail: String?, percent: Int) -> some View {
        VStack(alignment: .leading, spacing: Space.xs + Space.xxs) {
            HStack {
                Text(title)
                Spacer()
                if let detail { Text(detail).foregroundStyle(.secondary) }
                Text("\(percent)%").monospacedDigit()
                    .foregroundStyle(Theme.usage(percent) ?? .primary)
            }
            .font(.subheadline)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track)
                    Capsule().fill(Theme.usage(percent) ?? Theme.accent)
                        .frame(width: geo.size.width * CGFloat(min(percent, 100)) / 100)
                }
            }
            .frame(height: 4)
        }
    }
}
