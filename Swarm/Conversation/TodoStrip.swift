import SwiftUI

/// Tabs inside the expanded activity bar above the composer.
enum ActivityTab: Hashable {
    case plan, status

    static func available(hasPlan: Bool, hasBackground: Bool) -> [ActivityTab] {
        var tabs: [ActivityTab] = []
        if hasPlan { tabs.append(.plan) }
        if hasBackground { tabs.append(.status) }
        return tabs
    }

    static func resolved(preferred: ActivityTab?, hasPlan: Bool, hasRunning: Bool, hasDone: Bool) -> ActivityTab? {
        let tabs = available(hasPlan: hasPlan, hasBackground: hasRunning || hasDone)
        if let preferred, tabs.contains(preferred) { return preferred }
        if hasRunning { return .status }
        if hasPlan { return .plan }
        return tabs.first
    }

    static func stepped(from current: ActivityTab, in tabs: [ActivityTab], delta: Int) -> ActivityTab {
        guard let i = tabs.firstIndex(of: current) else { return current }
        let next = min(max(i + delta, 0), tabs.count - 1)
        return tabs[next]
    }
}

/// Unified Liquid Glass bar above the composer for the agent's plan and background tasks.
/// Collapsed: one quiet summary line. Expanded: Plan and Status tabs replace the summary on the
/// top line, sized to the taller tab up to `maxListHeight` so short lists stay compact and
/// switching tabs never jumps.
struct ActivityStrip: View {
    let conversation: Conversation
    var keyboardUp = false
    var now: Date = .now
    @Environment(AppModel.self) private var model
    @Environment(\.isRegularWidth) private var isRegularWidth
    @State private var open = false
    @State private var preferredTab: ActivityTab?
    /// Width of the expanded tab viewport and live horizontal swipe offset between Plan and Status.
    @State private var pagerWidth: CGFloat = 0
    @State private var swipeOffset: CGFloat = 0
    @State private var swipeHorizontal: Bool?
    @GestureState private var swiping = false
    /// Keeps the Plan tab visible if all steps finish while the user has the tray open.
    @State private var keepPlanWhileOpen = false
    @State private var planHeight: CGFloat = 0
    @State private var statusHeight: CGFloat = 0

    private var todos: [Todo] { conversation.todos }
    private var hasPlan: Bool { conversation.hasActivePlan }
    private var showPlanTab: Bool { hasPlan || (open && keepPlanWhileOpen && !todos.isEmpty) }
    private var doneTodos: Int { todos.filter { $0.status == .completed }.count }
    private var currentTodo: Todo? { todos.first { $0.status == .inProgress } }

    private var runningTasks: [BackgroundTask] { conversation.runningTasks }
    private var finishedTasks: [BackgroundTask] { conversation.visibleFinishedTasks(at: now) }
    private var activeAgents: [String] { conversation.unrecordedActiveAgents }
    private var runningCount: Int { conversation.backgroundWorkCount }
    private var hasRunning: Bool { !runningTasks.isEmpty || !activeAgents.isEmpty || runningCount > 0 || !conversation.shownFooter.isEmpty }
    private var hasDone: Bool { !finishedTasks.isEmpty }
    private var hasBackground: Bool { hasRunning || hasDone }

    private var tabs: [ActivityTab] {
        ActivityTab.available(hasPlan: showPlanTab, hasBackground: hasBackground)
    }

    private var activeTab: ActivityTab? {
        ActivityTab.resolved(preferred: preferredTab, hasPlan: showPlanTab, hasRunning: hasRunning, hasDone: hasDone)
    }

    private var maxListHeight: CGFloat {
        #if os(macOS)
        220
        #else
        isRegularWidth ? 220 : 190
        #endif
    }

    /// Tall enough for whichever visible tab is taller, capped at `maxListHeight`.
    private var expandedListHeight: CGFloat {
        let measured = max(showPlanTab ? planHeight : 0, hasBackground ? statusHeight : 0)
        return min(max(measured, 36), maxListHeight)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.s)) {
            if open, let tab = activeTab {
                expandedHeader(selected: tab)

                let pageIndex = tabs.firstIndex(of: tab) ?? 0
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: expandedListHeight)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pagerWidth = $0 }
                    .overlay(alignment: .topLeading) {
                        if pagerWidth > 0 {
                            HStack(spacing: 0) {
                                if showPlanTab {
                                    tabScroll {
                                        planList
                                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { planHeight = $0 }
                                    }
                                    .frame(width: pagerWidth)
                                }
                                if hasBackground {
                                    tabScroll {
                                        statusList
                                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { statusHeight = $0 }
                                    }
                                    .frame(width: pagerWidth)
                                }
                            }
                            .offset(x: -CGFloat(pageIndex) * pagerWidth + swipeOffset)
                            .animation(swipeHorizontal == true ? nil : Motion.quick, value: pageIndex)
                            .animation(swipeHorizontal == true ? nil : Motion.quick, value: swipeOffset)
                        }
                    }
                    .clipped()
                    .contentShape(Rectangle())
                    .simultaneousGesture(tabSwipeGesture(current: tab, pageIndex: pageIndex))
                    .onChange(of: swiping) { was, active in
                        if was && !active && (swipeOffset != 0 || swipeHorizontal != nil) {
                            swipeHorizontal = nil
                            withAnimation(Motion.quick) { swipeOffset = 0 }
                        }
                    }
                    .animation(Motion.quick, value: expandedListHeight)
            } else {
                collapsedHeader
            }
        }
        .padding(.horizontal, ChatStyle.space(Space.m))
        .padding(.vertical, ChatStyle.space(Space.sm))
        .background {
            Color.clear.glassEffect(.regular, in: .rounded(ChatStyle.cardRadius - ChatStyle.space(Space.xs)))
        }
        .animation(Motion.quick, value: open)
        #if os(iOS)
        .onChange(of: keyboardUp) { _, up in
            if up && open { close() }
        }
        #endif
    }

    private func tabScroll<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDisabled(swipeHorizontal == true)
    }

    // MARK: - Collapsed header

    private var collapsedHeader: some View {
        Button { toggleOpen() } label: {
            HStack(spacing: ChatStyle.space(Space.s)) {
                collapsedPrimary
                    .layoutPriority(1)

                if let detail = collapsedDetail {
                    Text(detail)
                        .foregroundStyle(hasRunning || hasPlan ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(-1)
                }

                Spacer(minLength: 0)

                chevron
            }
            .font(ChatStyle.font(14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilitySummary)
    }

    @ViewBuilder private var collapsedPrimary: some View {
        HStack(spacing: ChatStyle.space(Space.s)) {
            if hasPlan {
                HStack(spacing: ChatStyle.space(Space.xs) + 2) {
                    ProgressRing(fraction: todos.isEmpty ? 0 : Double(doneTodos) / Double(todos.count))
                        .frame(width: ChatStyle.size(14), height: ChatStyle.size(14))
                    Text("\(doneTodos)/\(todos.count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            if hasPlan && hasRunning {
                Text("·").foregroundStyle(.tertiary)
            }

            if runningCount > 0 {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 6, height: 6)
                    Text("\(runningCount)")
                        .fontWeight(.medium)
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
            } else if hasRunning {
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 6, height: 6)
            } else if !hasPlan && hasDone {
                HStack(spacing: ChatStyle.space(Space.xs) + 1) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(ChatStyle.font(13))
                        .foregroundStyle(Theme.accent)
                    Text("\(finishedTasks.count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var collapsedDetail: String? {
        if hasRunning {
            let titles = activeAgents
                + runningTasks.filter { $0.kind == .agent }.map(\.title)
                + runningTasks.filter { $0.kind != .agent }.map(\.title)
            if let detail = Self.detailText(footer: conversation.shownFooter, runningTitles: titles) {
                return detail
            }
            if let currentTodo {
                return currentTodo.active ?? currentTodo.content
            }
            if runningCount > 0 {
                return runningCount == 1 ? "Background task" : "Background tasks"
            }
            return nil
        }
        if let currentTodo {
            return currentTodo.active ?? currentTodo.content
        }
        if hasDone {
            return finishedTasks.first?.title
        }
        return nil
    }

    // MARK: - Expanded header

    private func expandedHeader(selected: ActivityTab) -> some View {
        HStack(spacing: ChatStyle.space(Space.xs)) {
            ForEach(tabs, id: \.self) { tab in
                let isSelected = tab == selected
                Button {
                    if tabs.count == 1 {
                        close()
                    } else {
                        if preferredTab != tab { Haptics.selection() }
                        withAnimation(Motion.quick) {
                            preferredTab = tab
                            swipeOffset = 0
                        }
                    }
                } label: {
                    HStack(spacing: Space.xs) {
                        Text(tabTitle(tab))
                        if let count = tabBadge(tab) {
                            Text(count)
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? .secondary : .tertiary)
                        }
                    }
                    .font(ChatStyle.font(13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.xs)
                    .background(isSelected ? Theme.fill : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            Button { close() } label: {
                HStack {
                    Spacer(minLength: 0)
                    chevron
                }
                .padding(.vertical, Space.xs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Collapse")
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.up")
            .font(ChatStyle.font(.caption2, weight: .semibold))
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(open ? 180 : 0))
    }

    private func toggleOpen() {
        if open {
            close()
        } else {
            #if os(iOS)
            Keyboard.dismiss()
            #endif
            keepPlanWhileOpen = hasPlan
            preferredTab = ActivityTab.resolved(preferred: preferredTab, hasPlan: hasPlan, hasRunning: hasRunning, hasDone: hasDone)
            swipeOffset = 0
            swipeHorizontal = nil
            Haptics.soft()
            withAnimation(Motion.quick) { open = true }
        }
    }

    private func close() {
        Haptics.soft()
        withAnimation(Motion.quick) {
            open = false
            keepPlanWhileOpen = false
            preferredTab = nil
            swipeOffset = 0
            swipeHorizontal = nil
        }
    }

    private func tabSwipeGesture(current: ActivityTab, pageIndex: Int) -> some Gesture {
        DragGesture(minimumDistance: 14)
            .updating($swiping) { _, state, _ in state = true }
            .onChanged { value in
                guard tabs.count > 1, pagerWidth > 0 else { return }
                if swipeHorizontal == nil {
                    swipeHorizontal = abs(value.translation.width) > abs(value.translation.height) * 1.3
                }
                guard swipeHorizontal == true else { return }
                let dx = value.translation.width
                let minDrag = -CGFloat(tabs.count - 1 - pageIndex) * pagerWidth
                let maxDrag = CGFloat(pageIndex) * pagerWidth
                if dx < minDrag {
                    swipeOffset = minDrag + (dx - minDrag) * 0.25
                } else if dx > maxDrag {
                    swipeOffset = maxDrag + (dx - maxDrag) * 0.25
                } else {
                    swipeOffset = dx
                }
            }
            .onEnded { value in
                let wasHorizontal = swipeHorizontal == true
                swipeHorizontal = nil
                guard wasHorizontal, tabs.count > 1, pagerWidth > 0 else {
                    if swipeOffset != 0 { withAnimation(Motion.quick) { swipeOffset = 0 } }
                    return
                }
                let projected = value.translation.width + (value.predictedEndTranslation.width - value.translation.width) * 0.4
                let threshold = pagerWidth * 0.22
                let delta = projected < -threshold ? 1 : (projected > threshold ? -1 : 0)
                let next = delta == 0 ? current : ActivityTab.stepped(from: current, in: tabs, delta: delta)
                if next != current { Haptics.selection() }
                withAnimation(Motion.quick) {
                    preferredTab = next
                    swipeOffset = 0
                }
            }
    }

    private func tabTitle(_ tab: ActivityTab) -> String {
        switch tab {
        case .plan: "Plan"
        case .status: "Status"
        }
    }

    private func tabBadge(_ tab: ActivityTab) -> String? {
        switch tab {
        case .plan:
            return "\(doneTodos)/\(todos.count)"
        case .status:
            if runningCount > 0 { return "\(runningCount)" }
            return finishedTasks.isEmpty ? nil : "\(finishedTasks.count)"
        }
    }

    private var accessibilitySummary: String {
        var parts: [String] = []
        if hasPlan { parts.append("Plan, \(doneTodos) of \(todos.count) done") }
        if runningCount > 0 { parts.append("\(runningCount) running") }
        else if hasDone { parts.append("\(finishedTasks.count) done") }
        return parts.joined(separator: ", ")
    }

    // MARK: - Tab content

    private var planList: some View {
        VStack(alignment: .leading, spacing: ChatStyle.space(Space.xs) + 2) {
            ForEach(todos) { todo in
                HStack(alignment: .firstTextBaseline, spacing: ChatStyle.space(Space.s)) {
                    Image(systemName: todo.status == .completed ? "checkmark.circle.fill"
                          : todo.status == .inProgress ? "circle.inset.filled" : "circle")
                        .font(ChatStyle.font(13))
                        .foregroundStyle(todo.status == .pending ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Theme.accent))
                        .frame(width: Size.menuIcon)
                    Text(todo.content)
                        .strikethrough(todo.status == .completed, color: .secondary)
                        .foregroundStyle(todo.status == .completed ? .secondary : .primary)
                        .fontWeight(todo.status == .inProgress ? .medium : .regular)
                }
                .font(ChatStyle.font(14))
                .padding(.vertical, 2)
            }
        }
        .padding(.top, Space.xxs)
    }

    @ViewBuilder private var statusList: some View {
        if hasRunning {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                statusRows(now: context.date)
            }
        } else {
            statusRows(now: now)
        }
    }

    private func statusRows(now: Date) -> some View {
        let agents = runningTasks.filter { $0.kind == .agent }
        let others = runningTasks.filter { $0.kind != .agent }
        let hasRunningRows = !agents.isEmpty || !activeAgents.isEmpty || !others.isEmpty
        let hasFooterFallback = !hasRunningRows && !conversation.shownFooter.isEmpty

        return VStack(alignment: .leading, spacing: 2) {
            ForEach(activeAgents, id: \.self) { line in
                HStack(spacing: Space.s) {
                    Image(systemName: "sparkles")
                        .font(ChatStyle.font(12.5))
                        .foregroundStyle(Theme.accent)
                        .frame(width: Size.menuIcon)
                    Text(line)
                        .font(ChatStyle.font(13.5))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, Space.xs)
                .padding(.horizontal, Space.xs)
            }
            ForEach(agents) { task in
                ActivityTaskRow(task: task, now: now) { openOutput(of: task) }
            }
            ForEach(others) { task in
                ActivityTaskRow(task: task, now: now) { openOutput(of: task) }
            }
            if hasFooterFallback {
                ForEach(conversation.shownFooter, id: \.self) { line in
                    HStack(spacing: Space.s) {
                        Image(systemName: "circle.dotted")
                            .font(ChatStyle.font(12.5))
                            .foregroundStyle(.secondary)
                            .frame(width: Size.menuIcon)
                        Text(Self.cleanFooterLine(line))
                            .font(ChatStyle.font(13.5))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, Space.xs)
                    .padding(.horizontal, Space.xs)
                }
            }

            if (hasRunningRows || hasFooterFallback) && !finishedTasks.isEmpty {
                Text("Done")
                    .font(ChatStyle.font(.caption, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, Space.xs)
                    .padding(.top, Space.s)
                    .padding(.bottom, Space.xxs)
            }

            ForEach(finishedTasks) { task in
                ActivityTaskRow(task: task, now: now) { openOutput(of: task) }
            }
        }
    }

    private func openOutput(of task: BackgroundTask) {
        guard let file = task.outputFile else { return }
        Haptics.tap()
        model.files.open(file: file, for: conversation.session.id, host: conversation.host)
    }

    // MARK: - Summary formatting

    /// Cleaned detail line for the collapsed header: first running task title or cleaned footer line.
    nonisolated static func detailText(footer: [String], runningTitles: [String] = []) -> String? {
        if let title = runningTitles.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return title
        }
        return footer.lazy
            .filter { $0.range(of: #"^\d+ background tasks?$"#, options: .regularExpression) == nil }
            .map(cleanFooterLine)
            .first { !$0.isEmpty }
    }

    nonisolated static func cleanFooterLine(_ line: String) -> String {
        line.replacing(/^[◯○◉●⏺]\s*/, with: "")
            .replacing(/^\[\d{2}:\d{2}:\d{2}\]\s*/, with: "")
            .replacing(/\s{2,}/, with: ": ", maxReplacements: 1)
            .replacing(/\s+/, with: " ")
            .replacing(/\s+running$/, with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}

/// One crisp single-line task row: kind/status icon, title, right-aligned time, and a quiet chevron when a log exists.
private struct ActivityTaskRow: View {
    let task: BackgroundTask
    let now: Date
    var onOpen: () -> Void
    @State private var hovered = false

    private var canOpen: Bool { task.outputFile != nil }

    var body: some View {
        if canOpen {
            Button(action: onOpen) { content }
                .buttonStyle(.plain)
                #if os(macOS)
                .onHover { hovered = $0 }
                .help("Open output")
                #endif
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: Space.s) {
            leadingIcon
                .frame(width: Size.menuIcon)

            Text(task.title)
                .font(ChatStyle.font(13.5, weight: task.isRunning ? .medium : .regular))
                .foregroundStyle(task.isRunning || task.status == .failed ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: Space.s)

            if let time = timeLabel {
                Text(time)
                    .font(ChatStyle.font(12))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .fixedSize()
            }

            if canOpen {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, Space.xs)
        #if os(iOS)
        .padding(.vertical, Space.xs + 3)
        .frame(minHeight: 38)
        #else
        .padding(.vertical, Space.xs + 1)
        #endif
        .background(hovered ? Theme.fill : Color.clear, in: RoundedRectangle.rounded(Radius.s))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var leadingIcon: some View {
        switch task.status {
        case .running:
            Image(systemName: kindSymbol)
                .font(ChatStyle.font(12.5))
                .foregroundStyle(task.kind == .agent ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(ChatStyle.font(12.5))
                .foregroundStyle(Theme.accent)
        case .failed:
            Image(systemName: "exclamationmark.circle")
                .font(ChatStyle.font(12.5))
                .foregroundStyle(.secondary)
        case .stopped:
            Image(systemName: "minus.circle")
                .font(ChatStyle.font(12.5))
                .foregroundStyle(.tertiary)
        }
    }

    private var kindSymbol: String {
        switch task.kind {
        case .shell: "terminal"
        case .agent: "sparkles"
        case .monitor: "clock"
        case .other: "gearshape"
        }
    }

    private var timeLabel: String? {
        switch task.status {
        case .running:
            guard let start = task.startedAt else { return nil }
            let elapsed = max(0, now.timeIntervalSince(start))
            return elapsed < 60
                ? "<1m"
                : Duration.seconds(elapsed).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
        case .completed, .failed, .stopped:
            guard let end = task.finishedAt else {
                return task.status == .failed ? "failed" : task.status == .stopped ? "stopped" : nil
            }
            let age = max(0, now.timeIntervalSince(end))
            let ago = age < 60
                ? "now"
                : Duration.seconds(age).formatted(.units(allowed: [.hours, .minutes], width: .narrow)) + " ago"
            return task.status == .failed ? "failed · \(ago)" : ago
        }
    }
}

/// A thin ring filled to how much is done.
private struct ProgressRing: View {
    let fraction: Double
    var body: some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: 2)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}
