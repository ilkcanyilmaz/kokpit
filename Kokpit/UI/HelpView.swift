import SwiftUI

/// Yardım penceresindeki bir konu: kısa giriş, başlıklı madde grupları ve varsa kısayollar.
struct HelpTopic: Identifiable, Hashable, Sendable {
    struct Section: Hashable, Sendable {
        var title: String
        var items: [String]

        init(title: LocalizedStringResource, items: [LocalizedStringResource]) {
            self.title = String(localized: title)
            self.items = items.map { String(localized: $0) }
        }
    }

    struct Shortcut: Hashable, Sendable {
        var keys: String
        var action: String
        /// Kısayolu değiştirilebilen komut; tabloda o anki kısayolu gösterilir.
        var binding: ShortcutAction?

        init(keys: String, action: LocalizedStringResource) {
            self.keys = keys
            self.action = String(localized: action)
        }

        init(_ binding: ShortcutAction, action: LocalizedStringResource? = nil) {
            self.binding = binding
            keys = binding.defaultCombo?.label ?? ""
            self.action = action.map { String(localized: $0) } ?? binding.title
        }

        @MainActor var currentKeys: String {
            guard let binding else { return keys }
            return Shortcuts.shared.label(for: binding) ?? "—"
        }
    }

    var id: String
    var title: String
    var symbol: String
    var intro: String
    var sections: [Section] = []
    var shortcuts: [Shortcut] = []

    init(id: String, title: LocalizedStringResource, symbol: String, intro: LocalizedStringResource, sections: [Section] = [], shortcuts: [Shortcut] = []) {
        self.id = id
        self.title = String(localized: title)
        self.symbol = symbol
        self.intro = String(localized: intro)
        self.sections = sections
        self.shortcuts = shortcuts
    }

    /// Aramada bakılan bütün metin.
    var searchText: String {
        ([title, intro] + sections.flatMap { [$0.title] + $0.items } + shortcuts.flatMap { [$0.keys, $0.action] })
            .joined(separator: " ")
    }

    func matches(_ query: String) -> Bool {
        let words = query.split(separator: " ")
        return words.allSatisfy { searchText.localizedStandardContains($0) }
    }
}

private extension HelpTopic {
    @MainActor @ViewBuilder func icon(size: CGFloat) -> some View {
        let glyph: String? = switch id {
        case "baslangic": "cockpit"
        case "sekmeler": "folder"
        case "hesaplar": "accounts"
        case "kullanim": "usage"
        case "genel-bakis": "overview"
        case "gorevler": "branch"
        case "degisiklikler": "changes"
        case "telefon": "phone"
        case "gecmis": "history"
        case "tasarim": "design"
        case "tarayici": "browser"
        case "terminal": "terminal"
        case "palet": "search"
        case "ayarlar": "settings"
        default: nil
        }
        if let glyph { Glyph(glyph, size) } else { Image(systemName: symbol) }
    }
}

struct HelpView: View {
    @State private var selection: HelpTopic.ID? = HelpContent.topics.first?.id
    @State private var query = ""

    private var visible: [HelpTopic] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? HelpContent.topics : HelpContent.topics.filter { $0.matches(trimmed) }
    }

    var body: some View {
        NavigationSplitView {
            List(visible, selection: $selection) { topic in
                Label { Text(topic.title) } icon: { topic.icon(size: 17).foregroundStyle(Surface.accent) }
            }
            .navigationSplitViewColumnWidth(min: 250, ideal: 270)
            .searchable(text: $query, placement: .sidebar, prompt: "Yardımda ara")
        } detail: {
            if let topic = visible.first(where: { $0.id == selection }) ?? visible.first {
                HelpTopicView(topic: topic)
            } else {
                ContentUnavailableView.search(text: query)
            }
        }
        .frame(minWidth: 760, minHeight: 480)
    }
}

private struct HelpTopicView: View {
    let topic: HelpTopic

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Label { Text(topic.title) } icon: { topic.icon(size: 30).foregroundStyle(Surface.accent) }
                        .font(.largeTitle.bold())
                    Text(topic.intro)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                ForEach(topic.sections, id: \.self) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.title).font(.headline)
                        ForEach(section.items, id: \.self) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("•").foregroundStyle(.tertiary)
                                Text((try? AttributedString(markdown: item)) ?? AttributedString(item))
                            }
                        }
                    }
                }
                if !topic.shortcuts.isEmpty {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 8) {
                        ForEach(topic.shortcuts, id: \.self) { shortcut in
                            GridRow {
                                Text(verbatim: shortcut.currentKeys)
                                    .font(.body.monospaced())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(.quaternary, in: .rect(cornerRadius: 6))
                                    .gridColumnAlignment(.trailing)
                                Text(shortcut.action)
                            }
                        }
                    }
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: 640, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Surface.terminal)
        .id(topic.id)
        .navigationTitle(topic.title)
    }
}

/// Yardım menüsündeki komut; pencere açmak için ortam değerine ihtiyaç duyduğu için ayrı bir görünüm.
struct HelpMenuButton: View {
    let shortcut: KeyboardShortcut?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Kokpit Yardımı") { openWindow(id: "help") }
            .keyboardShortcut(shortcut)
    }
}

/// Geliştirme argümanı `-help`: yardım penceresini açılışta gösterir (ekran görüntüsü almak için).
struct HelpLauncher: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.task {
            if CommandLine.arguments.contains("-help") { openWindow(id: "help") }
        }
    }
}
