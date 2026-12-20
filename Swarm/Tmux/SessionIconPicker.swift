import SwiftUI

/// A session's tag: its color, applied at once, and its SF Symbol: a few suggested, every
/// symbol by Apple's categories, or any of them by search.
struct SessionIconPicker: View {
    let name: String
    let current: String?
    @State var tag: SessionTag?
    var onTag: (SessionTag?) -> Void
    var onPick: (String?) -> Void
    @State private var query = ""
    /// The category browsed; nil for the suggested few.
    @State private var category: String?
    @FocusState private var searching: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tag").font(.headline)
                    Text(name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: Space.l)
                searchField.frame(width: 200)
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.l)
            .padding(.bottom, Space.m)
            colors.padding(.horizontal, Space.l).padding(.bottom, Space.s)
            if query.isEmpty { chips.padding(.bottom, Space.s) }
            grid
            HStack {
                if current != nil {
                    Button("Remove Icon", role: .destructive) { pick(nil) }
                }
                Spacer()
                Button("Done") { dismiss() }
                    .primaryAction()
                    .keyboardShortcut(.cancelAction)
            }
            .controlSize(.large)
            .padding(Space.l)
        }
        .frame(width: 520, height: 560)
        .onAppear { searching = true }
        #else
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    if query.isEmpty {
                        label("Color")
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.xs), count: 8), spacing: Space.s) {
                            swatches
                        }
                        .padding(.bottom, Space.s)
                        label("Icon")
                        chips.padding(.horizontal, -Space.l)
                    }
                    icons
                }
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.s)
            }
            .scrollEdgeEffectStyle(.soft, for: .vertical)
            .overlay { if shown.isEmpty { EmptyState.search(query) } }
            .searchable(text: $query, prompt: "Symbols")
            .navigationTitle("Tag")
            .navigationSubtitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if current != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Remove Icon", systemImage: "trash", role: .destructive) { pick(nil) }
                            .tint(Theme.destructive)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    ConfirmButton("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        #endif
    }

    private var searchField: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Symbol name", text: $query)
                .textFieldStyle(.plain)
                .focused($searching)
                .onSubmit { if let first = shown.first { pick(first) } }
            if !query.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, Space.s)
        .padding(.vertical, Space.xs + 1)
        .background(.fill.tertiary, in: Capsule())
    }

    /// No color, then each tag's; a pick applies at once and tints the grid.
    private var colors: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 28, maximum: 28), spacing: Space.xxs)], alignment: .leading, spacing: Space.xs) {
            swatches
        }
    }

    @ViewBuilder private var swatches: some View {
        ColorSwatch(color: nil, selected: tag == nil) { setTag(nil) }
            .accessibilityLabel("No color")
        ForEach(SessionTag.allCases) { t in
            ColorSwatch(color: t.color, selected: tag == t) { setTag(t) }
                .accessibilityLabel(t.label)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
    }

    private var icons: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.cell), spacing: Space.xs)], spacing: Space.xs) {
            ForEach(shown, id: \.self) { symbol in
                SymbolCell(symbol: symbol, selected: symbol == current, tint: tag?.color) { pick(symbol) }
            }
        }
    }

    private func setTag(_ t: SessionTag?) {
        tag = t
        onTag(t)
    }

    private var grid: some View {
        ScrollView {
            icons
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.s)
        }
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .overlay {
            if shown.isEmpty {
                EmptyState.search(query)
            }
        }
    }

    /// With a search, every symbol whose name or Apple's search words match, names that start
    /// with it first, and the search itself when it names a symbol; otherwise the category
    /// browsed, or the suggested few.
    private var shown: [String] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = SymbolCatalog.shared
        guard !q.isEmpty else {
            guard let category else { return Self.symbols }
            return all.symbols.filter { $0.categories.contains(category) }.map(\.name)
        }
        let words = q.split(separator: " ").map(String.init)
        var starts: [String] = [], rest: [String] = []
        for s in all.symbols where words.allSatisfy({ s.name.contains($0) || s.keywords.contains($0) }) {
            if s.name.hasPrefix(q) { starts.append(s.name) } else { rest.append(s.name) }
        }
        let matches = Array((starts + rest).prefix(600))
        return Self.exists(q) && !matches.contains(q) ? [q] + matches : matches
    }

    /// Suggested, then Apple's categories, as a row of chips.
    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.xs) {
                chip("Suggested", "star", nil)
                ForEach(SymbolCatalog.shared.categories, id: \.key) { c in
                    chip(SymbolCatalog.title(c.key), c.icon, c.key)
                }
            }
            .padding(.horizontal, Space.l)
        }
        .scrollClipDisabled()
    }

    private func chip(_ title: String, _ icon: String, _ key: String?) -> some View {
        let on = category == key
        return Button { category = key } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(on ? .semibold : .regular))
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.xs + 1)
                .foregroundStyle(on ? AnyShapeStyle(Theme.onAccent) : AnyShapeStyle(.primary))
                .background(on ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.fill.tertiary), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func pick(_ symbol: String?) {
        onPick(symbol)
        dismiss()
    }

    private static func exists(_ symbol: String) -> Bool {
        #if os(macOS)
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil
        #else
        UIImage(systemName: symbol) != nil
        #endif
    }

    private static let cell: CGFloat = 44

    static let symbols = [
        "star", "heart", "flag", "bookmark", "bolt", "flame", "sparkles", "wand.and.stars",
        "hammer", "wrench.and.screwdriver", "screwdriver", "gearshape", "cpu", "memorychip",
        "terminal", "chevron.left.forwardslash.chevron.right", "curlybraces", "function", "number",
        "ant", "ladybug", "tortoise", "hare", "bird", "leaf", "tree", "cloud", "sun.max", "moon",
        "server.rack", "externaldrive", "internaldrive", "network", "globe", "antenna.radiowaves.left.and.right",
        "iphone", "ipad", "laptopcomputer", "desktopcomputer", "applewatch", "display", "printer",
        "doc.text", "folder", "tray.full", "archivebox", "books.vertical", "book", "newspaper", "pencil",
        "paintbrush", "paintpalette", "photo", "camera", "film", "music.note", "waveform", "mic",
        "chart.bar", "chart.line.uptrend.xyaxis", "chart.pie", "tablecells", "list.bullet", "checklist",
        "cube", "shippingbox", "cart", "creditcard", "dollarsign", "briefcase", "building.2", "house",
        "person", "person.2", "bubble.left.and.bubble.right", "envelope", "bell", "megaphone",
        "lock", "key", "shield", "eye", "magnifyingglass", "map", "location", "airplane", "car",
        "brain", "lightbulb", "graduationcap", "testtube.2", "atom", "puzzlepiece", "gamecontroller", "trophy",
    ]
}

/// One symbol in the grid: a soft square on hover, ringed in the tag's color when current.
private struct SymbolCell: View {
    let symbol: String
    let selected: Bool
    var tint: Color?
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint ?? Color.primary)
                .frame(width: 44, height: 44)
                .background {
                    RoundedRectangle.rounded(Radius.m)
                        .fill(selected ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.fill.tertiary.opacity(hovering ? 1 : 0)))
                }
                .overlay {
                    if selected {
                        RoundedRectangle.rounded(Radius.m)
                            .strokeBorder((tint ?? Color.primary).opacity(0.7), lineWidth: 1.5)
                    }
                }
                .contentShape(RoundedRectangle.rounded(Radius.m))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(symbol)
        .accessibilityLabel(symbol)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A tag color to pick, ringed when chosen; without a color, a slashed circle.
private struct ColorSwatch: View {
    #if os(macOS)
    static let size: CGFloat = 20
    #else
    static let size: CGFloat = 28
    #endif
    let color: Color?
    let selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let color {
                    Circle().fill(color)
                } else {
                    Image(systemName: "circle.slash").font(.system(size: Self.size, weight: .light)).foregroundStyle(.secondary)
                }
            }
            .frame(width: Self.size, height: Self.size)
            .padding(3)
            .overlay { Circle().strokeBorder(selected ? Color.primary.opacity(0.5) : .clear, lineWidth: 1.5) }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Every SF Symbol a session can use, from Symbols.json (scripts/symbols.py), loaded once.
final class SymbolCatalog: Sendable {
    struct Symbol: Sendable {
        let name: String
        let categories: [String]
        let keywords: String
    }
    struct Category: Sendable {
        let key: String
        let icon: String
    }

    static let shared = SymbolCatalog()
    let symbols: [Symbol]
    let categories: [Category]

    private init() {
        struct File: Decodable {
            struct S: Decodable { let n: String; let c: [String]?; let k: String? }
            struct C: Decodable { let key: String; let icon: String }
            let symbols: [S]
            let categories: [C]
        }
        guard let url = Bundle.main.url(forResource: "Symbols", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else {
            symbols = []; categories = []
            return
        }
        symbols = file.symbols.map { Symbol(name: $0.n, categories: $0.c ?? [], keywords: ($0.k ?? "").lowercased()) }
        categories = file.categories.map { Category(key: $0.key, icon: $0.icon) }
    }

    static func title(_ key: String) -> String {
        [
            "draw": "Draw", "communication": "Communication", "weather": "Weather", "maps": "Maps",
            "objectsandtools": "Objects & Tools", "devices": "Devices", "cameraandphotos": "Camera & Photos",
            "gaming": "Gaming", "connectivity": "Connectivity", "transportation": "Transport",
            "automotive": "Automotive", "accessibility": "Accessibility", "privacyandsecurity": "Privacy & Security",
            "human": "Human", "home": "Home", "fitness": "Fitness", "nature": "Nature", "editing": "Editing",
            "textformatting": "Text", "media": "Media", "keyboard": "Keyboard", "commerce": "Commerce",
            "time": "Time", "health": "Health", "shapes": "Shapes", "arrows": "Arrows", "indices": "Indices",
            "math": "Math",
        ][key] ?? key.capitalized
    }
}
