import SwiftUI

/// The Mac's Settings window, laid out like System Settings: the pages in a sidebar, the
/// chosen one beside it. iPhone and iPad list the same pages.
struct SettingsWindow: View {
    @SceneStorage("settings.page") private var page: SettingsPage = .general

    var body: some View {
        NavigationSplitView {
            List(SettingsPage.allCases, selection: Binding(get: { page }, set: { if let p = $0 { page = p } })) { p in
                SettingsPageLabel(page: p).tag(p)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail
                .navigationTitle(page.title)
        }
        .frame(minWidth: 700, idealWidth: 760, minHeight: 460, idealHeight: 540)
    }

    @ViewBuilder private var detail: some View {
        switch page {
        case .general:
            Form { Section { GeneralRows() } }
                .formStyle(.grouped)
        case .conversation:
            Form { ConversationRows() }
                .formStyle(.grouped)
        case .notifications:
            Form { NotificationRows() }
                .formStyle(.grouped)
        case .hosts:
            HostsPane()
        case .devices:
            DevicesPane()
        case .terminal:
            Form { Section { TerminalRows() } }
                .formStyle(.grouped)
        }
    }
}

private struct DevicesPane: View {
    var body: some View {
        Form {
            Section {
                DeviceRows()
            } footer: {
                Text(SettingsFooter.devices)
            }
        }
        .formStyle(.grouped)
    }
}

/// The host list with add and remove on the left, the selected host's fields on the right.
private struct HostsPane: View {
    @Environment(AppModel.self) private var model
    @State private var selection: String?
    @State private var draft: HostDraft?
    @State private var adding = false
    @State private var confirmForget = false
    @State private var confirmReset = false

    private var original: Host? { selection.flatMap(model.hosts.host(named:)) }

    var body: some View {
        HStack(spacing: 0) {
            list
                .frame(width: 170)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .hostKeyConfirmations(forget: $confirmForget, reset: $confirmReset, model: model)
        .onChange(of: selection, initial: true) { _, name in
            if let h = name.flatMap(model.hosts.host(named:)) {
                adding = false
                draft = HostDraft(h)
            } else if !adding {
                draft = nil
            }
        }
    }

    private var list: some View {
        List(selection: $selection) {
            ForEach(model.hosts.hosts) { h in
                LabeledContent {
                    if h.name == model.hosts.defaultHostName { Text("Default") }
                } label: {
                    Text(h.name)
                    Text(verbatim: h.address)
                }
                .tag(h.name)
            }
            .onMove { model.hosts.hosts.move(fromOffsets: $0, toOffset: $1) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: Space.xs) {
                    Button("Add Host", systemImage: "plus") {
                        adding = true
                        selection = nil
                        draft = HostDraft()
                    }
                    Button("Remove Host", systemImage: "minus") {
                        if let original { model.removeHost(original) }
                        selection = nil
                    }
                    .disabled(original == nil)
                    Spacer()
                    Menu("More", systemImage: "ellipsis") {
                        HostKeyActions(confirmForget: $confirmForget, confirmReset: $confirmReset)
                    }
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help(SettingsFooter.hostKeys)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .menuStyle(.button)
                .padding(Space.s)
            }
            .background(.bar)
        }
    }

    @ViewBuilder private var detail: some View {
        if let draft {
            let binding = Binding { self.draft ?? draft } set: { self.draft = $0 }
            let valid = draft.isValid(among: model.hosts.hosts, replacing: original?.name)
            let changed = adding || original.map { HostDraft($0) != draft } == true
            Form {
                HostFields(draft: binding)
            }
            .formStyle(.grouped)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack {
                    if let original {
                        if original.name == model.hosts.defaultHostName {
                            Text("Default").foregroundStyle(.secondary)
                        } else {
                            Button("Make Default") { model.hosts.defaultHostName = original.name }
                        }
                    }
                    Spacer()
                    Button(adding ? "Cancel" : "Revert") {
                        if adding { adding = false; self.draft = nil } else { self.draft = original.map(HostDraft.init) }
                    }
                    .disabled(!changed)
                    Button(adding ? "Add" : "Save") { save(draft) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!changed || !valid)
                }
                .padding([.horizontal, .bottom], Space.l)
            }
        } else {
            EmptyState("No host", symbol: "server.rack")
        }
    }

    private func save(_ draft: HostDraft) {
        let host = draft.host
        model.saveHost(host, replacing: adding ? nil : original)
        adding = false
        selection = host.name
        self.draft = HostDraft(host)
    }
}

/// The Appearance pickers in the View menu: app, all terminals, and the active session's terminal.
struct AppearanceCommands: Commands {
    let model: AppModel
    @AppStorage(Appearance.key) private var appearance: Appearance = .system

    var body: some Commands {
        @Bindable var prefs = model.prefs
        CommandGroup(before: .toolbar) {
            Picker("Appearance", selection: $appearance) {
                ForEach(Appearance.allCases) { Text($0.title).tag($0) }
            }
            Picker("Terminal Appearance", selection: $prefs.terminalAppearance) {
                ForEach(TerminalAppearance.allCases) { Text($0.title).tag($0) }
            }
            if let id = model.keyWindow?.selectedID {
                let name = model.session(id: id)?.name ?? model.shell(id: id)?.name
                Picker(name.map { "Terminal (\($0))" } ?? "This Terminal", selection: Binding(
                    get: { model.prefs.terminalAppearanceOverride(for: id) },
                    set: { model.prefs.setTerminalAppearance($0, for: id) }
                )) {
                    ForEach(TerminalAppearance.allCases) { Text($0.sessionTitle).tag($0) }
                }
            }
            Divider()
        }
    }
}
