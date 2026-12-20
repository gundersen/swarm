import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import ActivityKit
#endif

enum SettingsFooter {
    static let devices = "Each device has its own key, usable only from your tailnet."
    static let hostKeys = "Host keys are trusted on first connect."
}

struct GeneralRows: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var hosts = model.hosts
        @Bindable var prefs = model.prefs
        AppearancePicker()
        TerminalAppearancePicker()
        Picker("Default Host", selection: $hosts.defaultHostName) {
            ForEach(hosts.hosts) { Text($0.name).tag($0.name) }
        }
        Picker("Refresh Every", selection: $prefs.refreshInterval) {
            Text("3 seconds").tag(3.0)
            Text("6 seconds").tag(6.0)
            Text("15 seconds").tag(15.0)
            Text("30 seconds").tag(30.0)
        }
        #if os(macOS)
        EditorPicker()
        #endif
        PersonalDataToggle()
        FollowOpenSessionToggle()
        #if os(iOS)
        SwipeBetweenSessionsToggle()
        #endif
        LabeledContent("Version", value: Self.version)
    }

    /// "1.0 (261209.0918)": the version and the build number, when the commit built was made (UTC).
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}

/// Opens the session opened last on another device, when you come back to this one.
private struct FollowOpenSessionToggle: View {
    @AppStorage(DefaultsKey.followOpenSession) private var on = true

    var body: some View {
        Toggle("Sync Open Session", isOn: $on)
            .help("Open the session you opened last on another device when you come back to this one.")
    }
}

#if os(iOS)
/// Sideways flick across a session to step to the next or previous one. Off by default.
private struct SwipeBetweenSessionsToggle: View {
    @AppStorage(DefaultsKey.swipeBetweenSessions) private var on = false

    var body: some View {
        Toggle("Swipe Between Sessions", isOn: $on)
    }
}
#endif

/// Scans drafts for personal data on the device, with a shield beside the mic when it finds any.
private struct PersonalDataToggle: View {
    @AppStorage(DefaultsKey.checkPersonalData) private var on = true

    var body: some View {
        Toggle("Check Drafts for Personal Data", isOn: $on)
            .help("Looks for names, emails and numbers in what you type, on this device, before you send it.")
    }
}

/// Conversation behavior: how messages send and scrolling on new messages.
struct ConversationRows: View {
    @AppStorage(DefaultsKey.sendWithReturn) private var sendWithReturn = false
    @AppStorage(DefaultsKey.scrollToLatest) private var scrollToLatest = false

    var body: some View {
        Section {
            Picker("Send Message", selection: $sendWithReturn) {
                Text("Command-Return").tag(false)
                Text("Return").tag(true)
            }
            Toggle("Scroll to Latest Message", isOn: $scrollToLatest)
                .help("Scroll to the bottom when a new message arrives, even when scrolled up.")
        } footer: {
            Text(sendWithReturn
                 ? "Return sends. Shift-Return starts a new line."
                 : "Return starts a new line. Command-Return sends.")
        }
    }
}

/// What this device is told about. On iPhone and iPad that includes the pushes your machines
/// send while the app is away, and the Live Activity.
/// The Notifications page's sections: the switch for this device, what it's told about, and
/// on iPhone and iPad the Live Activity and whether pushes arrive.
struct NotificationRows: View {
    @Bindable private var settings = NotifySettings.shared

    var body: some View {
        Section {
            Toggle(Self.mainSwitch, isOn: $settings.enabled)
        } footer: {
            Text(NotificationFooter.main)
        }
        Section("Notify Me") {
            Toggle("When a Session Needs You", isOn: $settings.needsYou)
            #if os(iOS)
            Picker("When a Session Finishes", selection: $settings.finished) {
                ForEach(NotifySettings.FinishedMode.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Not While You're Typing", isOn: $settings.quietWhileTyping)
            Picker("When Claude's Plan Reaches", selection: $settings.planUsage) {
                ForEach(NotifySettings.planUsageChoices, id: \.self) { Text($0 == 0 ? "Off" : "\($0)%").tag($0) }
            }
            #endif
            Toggle("Sound", isOn: $settings.sound)
        }
        .disabled(!settings.enabled)
        #if os(iOS)
        Section {
            Picker("Live Activity", selection: $settings.live) {
                ForEach(NotifySettings.LiveMode.allCases) { Text($0.title).tag($0) }
            }
            LiveActivityRow()
        } footer: {
            Text("Shows sessions that wait for you or work on the Lock Screen and in the Dynamic Island.")
        }
        Section {
            PushStatusRow()
        } footer: {
            Text(NotificationFooter.push)
        }
        #endif
    }
}

extension NotificationRows {
    /// The switch for everything on this device, named after it so it's clear what it covers.
    static var mainSwitch: String {
        #if os(macOS)
        "Notify on This Mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "Notify on This iPad" : "Notify on This iPhone"
        #endif
    }
}

#if os(iOS)
/// Brings back a Live Activity you swiped away or closed, or says why there can't be one.
private struct LiveActivityRow: View {
    @Environment(\.scenePhase) private var phase
    @State private var allowed = ActivityAuthorizationInfo().areActivitiesEnabled
    private let live = LiveStatus.shared

    var body: some View {
        Group {
            if !allowed {
                Button("Live Activities Are Off in iOS Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            } else if live.canShow {
                Button("Show Live Activity", systemImage: "rectangle.badge.plus") { live.show() }
            }
        }
        .onChange(of: phase) { allowed = ActivityAuthorizationInfo().areActivitiesEnabled }
    }
}

/// Whether pushes reach this device: iOS's permission first, since Apple delivers pushes to a
/// phone that has notifications off and the phone just shows none, then the registration.
private struct PushStatusRow: View {
    @Environment(\.scenePhase) private var phase
    private let push = Push.shared

    var body: some View {
        Group {
            switch push.permission {
            case .denied:
                LabeledContent("Push", value: "Off in iOS Settings")
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                }
                .foregroundStyle(.tint)
            case .notDetermined:
                LabeledContent("Push", value: "Not allowed yet")
                Button("Allow Notifications") { Task { await push.askPermission() } }
                    .foregroundStyle(.tint)
            default:
                LabeledContent("Push", value: registration)
            }
        }
        .task(id: phase) { await push.checkPermission() }
    }

    private var registration: String {
        switch push.status {
        case .starting: "Registering…"
        case .ready: "Ready"
        case .failed(let reason): reason
        }
    }
}
#endif

enum NotificationFooter {
    static let main = "Each session's menu can change this for that session."
    static let push = "Your machines push when Claude Code needs you while Swarm is closed, when a session finishes if you choose, and when a Claude plan window reaches the share you pick, once until it resets. Not While You're Typing skips a session someone typed in during the last 45 seconds. Setup is in the README."
}

#if os(macOS)
/// The editor folders open in, among those installed.
private struct EditorPicker: View {
    @AppStorage(DefaultsKey.codeEditor) private var saved = ""

    var body: some View {
        let installed = CodeEditor.installed
        if !installed.isEmpty {
            Picker("Open Folders In", selection: Binding(
                get: { CodeEditor.chosen?.rawValue ?? "" },
                set: { saved = $0 })) {
                ForEach(installed) { Text($0.title).tag($0.rawValue) }
            }
        }
    }
}
#endif

/// The devices with access to your hosts: this one, the others, any asking to join, and
/// the old shared key while it's left.
struct DeviceRows: View {
    @Environment(AppModel.self) private var model
    @State private var revoking: DeviceAccess.Device?
    @State private var confirmOldKey = false
    @State private var error: String?

    var body: some View {
        let access = model.access
        ForEach(access.requests) { r in
            LabeledContent {
                HStack {
                    Button("Deny", role: .destructive) { Task { await access.deny(r) } }
                    Button("Allow") { act { try await access.allow(r) } }
                        .primaryAction()
                }
                .controlSize(.small)
            } label: {
                Text(r.name)
                Text("Requested")
            }
        }
        ForEach(access.devices) { d in
            LabeledContent {
                if d.isThisDevice {
                    Text("This Device")
                } else {
                    Button("Revoke…", role: .destructive) { revoking = d }
                        #if os(macOS)
                        .controlSize(.small)
                        #endif
                }
            } label: {
                Text(d.name)
                Text(([d.date].compactMap { $0 } + [d.hosts.joined(separator: ", ")]).joined(separator: " · "))
            }
        }
        if access.devices.isEmpty {
            LabeledContent("This Device", value: access.isRefreshing ? "Checking…" : "No access yet")
        }
        if let line = access.publicLine {
            Button { Pasteboard.string = line } label: { Label("Copy This Device's Key", systemImage: "doc.on.doc").foregroundStyle(.tint) }
        }
        if model.keys.credential() != nil {
            Button(role: .destructive) { confirmOldKey = true } label: {
                Label("Remove Shared Key…", systemImage: "key.slash").foregroundStyle(Theme.destructive)
            }
        }
        if let error {
            Text(error).foregroundStyle(Theme.attention)
        }
        EmptyView()
            .task { await access.refresh() }
            .confirmationDialog("Revoke \(revoking?.name ?? "")?", isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }), presenting: revoking) { d in
                Button("Revoke", role: .destructive) { act { try await access.revoke(d) } }
            } message: { d in
                Text("Removes its key from \(d.hosts.joined(separator: ", ")).")
            }
            .confirmationDialog("Remove the shared key?", isPresented: $confirmOldKey) {
                Button("Remove Shared Key", role: .destructive) { act { try await access.removeOldKey() } }
            } message: {
                Text("Removes the shared key from your hosts and devices.")
            }
    }

    private func act(_ work: @escaping () async throws -> Void) {
        error = nil
        Task {
            do { try await work() } catch { self.error = error.localizedDescription }
        }
    }
}

/// Asks about a device waiting for access, from any window.
private struct DeviceRequestAlert: ViewModifier {
    let access: DeviceAccess

    func body(content: Content) -> some View {
        content.sheet(item: Binding(
            get: { access.nextRequest },
            set: { if $0 == nil, let r = access.nextRequest { access.dismissed.insert(r.id) } })) { r in
            DeviceRequestSheet(request: r, access: access).leadingSheet()
        }
    }
}

/// The question itself: which device, what allowing it means, and the three answers.
private struct DeviceRequestSheet: View {
    let request: DeviceAccess.Request
    let access: DeviceAccess
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var working = false
    @State private var height: CGFloat = 330

    private var symbol: String {
        let name = request.name.lowercased()
        if name.contains("ipad") { return "ipad" }
        if name.contains("iphone") { return "iphone" }
        return "laptopcomputer"
    }

    var body: some View {
        VStack(spacing: Space.l) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: 56, height: 56)
                .background(.fill.tertiary, in: Circle())
            VStack(spacing: Space.xs) {
                Text("Allow \(request.name)?").font(.headline)
                Text("It gets its own key, usable only from your tailnet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(request.fingerprint)
                    .font(Theme.mono(11))
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.center)
                if let error {
                    Text(error).font(.footnote).foregroundStyle(Theme.attention).multilineTextAlignment(.center)
                }
            }
            buttons
        }
        .padding(Space.xl)
        #if os(macOS)
        .frame(width: 340)
        #else
        // Measured, so a fold or a rotation that rewraps the text resizes the sheet with it.
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .presentationDetents([.height(height)])
        #endif
        .interactiveDismissDisabled(working)
    }

    @ViewBuilder private var buttons: some View {
        #if os(macOS)
        HStack {
            Button("Deny", role: .destructive, action: deny)
            Spacer()
            Button("Not Now") { access.dismissed.insert(request.id); dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Allow", action: allow)
                .primaryAction()
        }
        .controlSize(.large)
        .disabled(working)
        #else
        VStack(spacing: Space.s) {
            Button(action: allow) { Text("Allow").frame(maxWidth: .infinity) }
                .primaryAction()
            HStack(spacing: Space.s) {
                Button(role: .destructive, action: deny) { Text("Deny").frame(maxWidth: .infinity) }
                Button { access.dismissed.insert(request.id); dismiss() } label: { Text("Not Now").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.bordered)
        }
        .controlSize(.large)
        .disabled(working)
        #endif
    }

    private func allow() {
        working = true
        Task {
            do { try await access.allow(request); dismiss() } catch { self.error = error.localizedDescription }
            working = false
        }
    }

    private func deny() {
        Task { await access.deny(request); dismiss() }
    }
}

extension View {
    func deviceRequests(_ access: DeviceAccess) -> some View { modifier(DeviceRequestAlert(access: access)) }
}

/// Forget Host Keys and Reset Hosts; they confirm through `hostKeyConfirmations` on the holding view, so they work from a menu too.
struct HostKeyActions: View {
    @Binding var confirmForget: Bool
    @Binding var confirmReset: Bool

    var body: some View {
        Button(role: .destructive) { confirmForget = true } label: { Label("Forget Host Keys…", systemImage: "lock.rotation").foregroundStyle(Theme.destructive) }
        Button(role: .destructive) { confirmReset = true } label: { Label("Reset Hosts…", systemImage: "arrow.counterclockwise").foregroundStyle(Theme.destructive) }
    }
}

extension View {
    func hostKeyConfirmations(forget: Binding<Bool>, reset: Binding<Bool>, model: AppModel) -> some View {
        self
            .confirmationDialog("Forget all host keys?", isPresented: forget) {
                Button("Forget Host Keys", role: .destructive) { model.forgetHostKeys() }
            } message: {
                Text("Each host's key is trusted again on its next connect.")
            }
            .confirmationDialog("Reset hosts to defaults?", isPresented: reset) {
                Button("Reset Hosts", role: .destructive) { model.hosts.resetToDefaults() }
            } message: {
                Text("Replaces your hosts with the defaults.")
            }
    }
}

struct TerminalRows: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let prefs = model.prefs
        let palette = Theme.terminalPalette(dark: scheme == .dark)
        LabeledContent("Font", value: "\(MonoFont.shared.family), \(Int(prefs.fontSize)) pt")
        Text("❯ tmux attach -t swarm")
            .mono(prefs.fontSize)
            .foregroundStyle(Color(platformColor: palette.foreground))
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(platformColor: palette.background), in: .rounded(Radius.s))
            .overlay(RoundedRectangle.rounded(Radius.s).strokeBorder(.separator))
            .accessibilityLabel("Preview")
        #if os(iOS)
        Toggle("Key Bar", isOn: Binding(
            get: { prefs.showKeyBar },
            set: { prefs.showKeyBar = $0; model.terminals.showKeyBar = $0 }))
        #endif
    }
}

/// Settings on iPhone and iPad: a list of the pages, each its own form, in a sheet. The Mac's
/// Settings window shows the same pages in a sidebar.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var path: [SettingsPage] = Self.startPath

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(SettingsPage.allCases) { page in
                    NavigationLink(value: page) {
                        LabeledContent {
                            Text(summary(page))
                        } label: {
                            SettingsPageLabel(page: page)
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationDestination(for: SettingsPage.self) { page in
                SettingsPageView(page: page)
                    .navigationTitle(page.title)
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { ConfirmButton("Done") { dismiss() } }
            }
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private static var startPath: [SettingsPage] { DebugFlag.settings.value.flatMap(SettingsPage.init).map { [$0] } ?? [] }
    #else
    private static let startPath: [SettingsPage] = []
    #endif

    /// A word on what's inside, as the row's value.
    private func summary(_ page: SettingsPage) -> String {
        switch page {
        case .general: ""
        case .conversation: ""
        case .notifications: NotifySettings.shared.enabled ? "On" : "Off"
        case .hosts: model.hosts.hosts.count == 1 ? "1 host" : "\(model.hosts.hosts.count) hosts"
        case .devices: model.access.devices.isEmpty ? "" : (model.access.devices.count == 1 ? "1 device" : "\(model.access.devices.count) devices")
        case .terminal: "\(Int(model.prefs.fontSize)) pt"
        }
    }
}

/// One page of Settings on iPhone and iPad.
private struct SettingsPageView: View {
    let page: SettingsPage

    var body: some View {
        switch page {
        case .general:
            Form { Section { GeneralRows() } }
        case .conversation:
            Form { ConversationRows() }
        case .notifications:
            Form { NotificationRows() }
        case .hosts:
            HostsPage()
        case .devices:
            Form {
                Section {
                    DeviceRows()
                } footer: {
                    Text(SettingsFooter.devices)
                }
            }
        case .terminal:
            Form { Section { TerminalRows() } }
        }
    }
}

/// The hosts, to edit, reorder, add and remove, with the host key actions under them.
private struct HostsPage: View {
    @Environment(AppModel.self) private var model
    @State private var addingHost = false
    @State private var confirmForget = false
    @State private var confirmReset = false

    var body: some View {
        let hosts = model.hosts
        Form {
            Section {
                ForEach(hosts.hosts) { h in
                    NavigationLink { HostEditor(original: h) } label: { row(h) }
                        .swipeActions {
                            Button("Delete", role: .destructive) { model.removeHost(h) }
                                .tint(Theme.destructive)
                            if h.name != hosts.defaultHostName {
                                Button("Default") { hosts.defaultHostName = h.name }
                            }
                        }
                }
                .onMove { hosts.hosts.move(fromOffsets: $0, toOffset: $1) }
                Button { addingHost = true } label: { Label("Add Host", systemImage: "plus").foregroundStyle(.tint) }
            }

            Section {
                HostKeyActions(confirmForget: $confirmForget, confirmReset: $confirmReset)
            } footer: {
                Text(SettingsFooter.hostKeys)
            }
        }
        .sheet(isPresented: $addingHost) {
            NavigationStack { HostEditor(original: nil) }
        }
        .hostKeyConfirmations(forget: $confirmForget, reset: $confirmReset, model: model)
    }

    private func row(_ h: Host) -> some View {
        LabeledContent {
            if h.name == model.hosts.defaultHostName { Text("Default") }
        } label: {
            Text(h.name)
            Text(verbatim: "\(h.user)@\(h.address)")
        }
    }
}
