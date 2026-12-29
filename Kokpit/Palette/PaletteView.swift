import AppKit
import SwiftUI

struct PaletteView: View {
    let store: WorkspaceStore
    let macs: RemoteMacs
    @Environment(\.openSettings) private var openSettings
    /// Geliştirme yardımı: `-query "metin"` paleti o sorguyla açar.
    @State private var query: String = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-query"), arguments.indices.contains(index + 1) else { return "" }
        return arguments[index + 1]
    }()
    /// Seçili satırın kimliği; sonradan yüklenen satırlar araya girince seçim başka satıra kaymaz. Boşsa ilk satır.
    @State private var selectedID: PaletteItem.ID?
    @State private var history: [PaletteItem] = []
    @State private var found: [PaletteItem] = []
    @State private var hoveredID: PaletteItem.ID?
    @State private var isSearching = false
    @FocusState private var isFocused: Bool

    private let home = FileManager.default.homeDirectoryForCurrentUser

    private var items: [PaletteItem] {
        // Arama sonuçları başlığa göre süzülmez: eşleşme konuşmanın içindedir.
        PaletteItem.filter(sessionItems + history + commandItems + promptItems, query: query) + found
    }

    var body: some View {
        let items = items
        let selected = index(in: items)
        ZStack(alignment: .top) {
            Color.black.opacity(0.36)
                .ignoresSafeArea()
                .onTapGesture(perform: close)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Glyph("search", 21)
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("Proje, sekme, komut veya konuşma ara…", text: $query)
                        .textFieldStyle(.plain)
                        .padding(.trailing, 30)
                        .font(.title2)
                        .focused($isFocused)
                        .onSubmit { run(items) }
                        .onKeyPress(.downArrow) { move(1, in: items) }
                        .onKeyPress(.upArrow) { move(-1, in: items) }
                        .onKeyPress(.escape) { close(); return .handled }
                }
                .overlay(alignment: .trailing) {
                    if !query.isEmpty {
                        Button { query = ""; isFocused = true } label: {
                            Glyph("close", 14).frame(width: 24, height: 24)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Aramayı temizle")
                    }
                }
                .padding(.horizontal, 18)
                .frame(height: 54)
                Divider().padding(.horizontal, 12)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                if index == 0 || items[index - 1].group != item.group {
                                    Text(item.group.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 10)
                                        .padding(.top, 10)
                                        .padding(.bottom, 2)
                                }
                                Button {
                                    selectedID = item.id
                                    run(items)
                                } label: {
                                    row(item, isSelected: index == selected)
                                }
                                .buttonStyle(.plain)
                                .onHover { inside in hoveredID = inside ? item.id : (hoveredID == item.id ? nil : hoveredID) }
                                .id(item.id)
                            }
                            if isSearching {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("Konuşmalarda aranıyor…").foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.top, 10)
                            }
                            if items.isEmpty, !isSearching {
                                Text("Eşleşen bir şey yok.")
                                    .foregroundStyle(.secondary)
                                    .padding(14)
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 420)
                    .defaultScrollAnchor(.top)
                    .onChange(of: selected) { _, index in
                        if items.indices.contains(index) { proxy.scrollTo(items[index].id) }
                    }
                    // Geçmiş sonradan yüklenince liste başa döner; yoksa araya giren satırlar görünümü aşağı iter.
                    .onChange(of: history.count) {
                        if let first = self.items.first { proxy.scrollTo(first.id, anchor: .top) }
                    }
                }
                Divider().padding(.horizontal, 12)
                HStack(spacing: 14) {
                    key("↑↓", String(localized: "gez"))
                    key("↵", String(localized: "aç"))
                    key("esc", String(localized: "kapat"))
                    Spacer()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
            }
            .frame(maxWidth: 660)
            // Palet içeriğin üstünde yüzen bir denetim katmanıdır: gerçek sistem camı, sahte bulanıklık değil.
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .padding(.vertical, 30)
            .padding(.horizontal, 16)
        }
        .onAppear {
            // Terminal AppKit görünümüdür ve ⌘K'ya basılırken ilk yanıtlayıcıdır. Alan pencereye yerleşmeden gelen odak isteği
            // boşa gider ve yazılanlar terminalde kalır: terminal odağı bırakır, alan bir sonraki turda odaklanır.
            NSApp.keyWindow?.makeFirstResponder(nil)
            DispatchQueue.main.async { isFocused = true }
        }
        .onChange(of: query) {
            selectedID = nil
            // Önceki aramanın sonuçları yeni sorguya aitmiş gibi görünmesin.
            found = []
        }
        .task { await loadHistory() }
        // Yazma durunca bütün projelerin konuşma kayıtlarında tam metin aranır.
        .task(id: query) { await search() }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= ConversationSearch.minimumLength else {
            found = []
            isSearching = false
            return
        }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        isSearching = true
        let accounts = store.accounts
        let open = Set(store.projects.flatMap(\.sessions).map { store.conversationID(of: $0) })
        let home = home
        var results: [(hit: SearchHit, account: Account.ID)] = []
        for account in accounts {
            let hits = await ConversationSearch.search(text, configDir: account.configDir, home: home)
            guard !Task.isCancelled else { return }
            results += hits.filter { !open.contains($0.conversationID) && FileManager.default.fileExists(atPath: $0.directory) }
                .map { (hit: $0, account: account.id) }
        }
        // Paylaşılan klasördeki kayıt, konuşmanın klasörüne bağlı hesapla bir kez gösterilir.
        let items = ConversationSearch.distinct(results) { store.account(forPath: $0.directory).id }.map { hit, accountID in
            let account = store.account(accountID)
            return PaletteItem(id: "f-\(account.id)-\(hit.id)", group: .search, title: hit.title,
                               subtitle: URL(filePath: hit.directory).lastPathComponent + (accounts.count > 1 ? " · \(account.name)" : "") + (hit.snippet.isEmpty ? "" : " · …\(hit.snippet)…"),
                               hint: String(localized: "devam et"), date: hit.modified,
                               action: .resumeAt(path: hit.directory, conversationID: hit.conversationID, account: account.id))
        }
        found = items.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        isSearching = false
    }

    private func key(_ symbol: String, _ label: String) -> some View {
        HStack(spacing: 5) {
            Text(symbol)
                .fontWeight(.medium)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(label)
        }
    }

    private func symbol(for action: PaletteItem.Action) -> String {
        switch action {
        case .reveal(let id): store.projects.lazy.compactMap { $0.sessions.first { $0.id == id } }.first?.kind.glyph ?? "terminal"
        case .resume: "history"
        case .resumeAt: "search"
        case .newSession(let kind): kind.glyph
        case .overview: "overview"
        case .addProject: "folder-add"
        case .setAccount: "account"
        case .settings: "settings"
        case .insertPrompt: "prompts"
        case .toggleSideTab(let tab): tab.glyph
        case .quickOpen: "files"
        case .newWorktree: "branch"
        case .toggleSideSession: "split"
        case .relaunch: "refresh"
        case .extensionCommand: "agent"
        }
    }

    private func row(_ item: PaletteItem, isSelected: Bool) -> some View {
        let secondary = Color.secondary
        return HStack(spacing: 10) {
            Glyph(symbol(for: item.action), 17)
                .frame(width: 22)
                .foregroundStyle(isSelected ? Surface.accent : secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle).font(.caption).foregroundStyle(secondary).lineLimit(1)
                }
            }
            Spacer()
            if let date = item.date {
                Text(date, format: .relative(presentation: .named)).font(.caption).foregroundStyle(secondary)
            }
            if !item.hint.isEmpty {
                Text(item.hint).font(.caption).foregroundStyle(secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.primary)
        .background(isSelected ? Surface.accent.opacity(0.16) : Color.primary.opacity(hoveredID == item.id ? 0.07 : 0),
                    in: .rect(cornerRadius: 8))
        .overlay(alignment: .leading) {
            if isSelected { Capsule().fill(Surface.accent).frame(width: 3).padding(.vertical, 7) }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Öğeler

    private var sessionItems: [PaletteItem] {
        store.projects.flatMap { project in
            project.sessions.map { session in
                let status: String = switch store.status(of: session.id) {
                case .idle: ""
                case .working: String(localized: " · çalışıyor")
                case .waiting: String(localized: " · seni bekliyor")
                case .done: String(localized: " · bitti")
                }
                return PaletteItem(id: "s-\(session.id)", group: .sessions, title: store.title(for: session),
                                   subtitle: project.name + status, hint: String(localized: "sekmeye geç"), action: .reveal(session.id))
            }
        }
    }

    private var commandItems: [PaletteItem] {
        var items: [PaletteItem] = []
        if let link = store.selectedRemote {
            // Ekranda uzak proje var: arkadaki yerel projenin komutları yerine o Mac'te sekme açanlar listelenir.
            let place = "\(link.name) · \(macs.name(of: link.host))"
            items.append(PaletteItem(id: "c-claude", group: .commands, title: String(localized: "Yeni Claude sekmesi"), subtitle: place, hint: Shortcuts.shared.hint(for: .newClaudeTab), action: .newSession(.claude)))
            items.append(PaletteItem(id: "c-shell", group: .commands, title: String(localized: "Yeni terminal sekmesi"), subtitle: place, hint: Shortcuts.shared.hint(for: .newTerminalTab), action: .newSession(.shell)))
        } else if let project = store.selectedProject {
            items.append(PaletteItem(id: "c-claude", group: .commands, title: String(localized: "Yeni Claude sekmesi"), subtitle: project.name, hint: Shortcuts.shared.hint(for: .newClaudeTab), action: .newSession(.claude)))
            items.append(PaletteItem(id: "c-shell", group: .commands, title: String(localized: "Yeni terminal sekmesi"), subtitle: project.name, hint: Shortcuts.shared.hint(for: .newTerminalTab), action: .newSession(.shell)))
            items.append(PaletteItem(id: "c-worktree", group: .commands, title: String(localized: "Yeni görev"), subtitle: String(localized: "ayrı worktree ve dal açar, istemi Claude'a gönderir"), hint: Shortcuts.shared.hint(for: .newTask), action: .newWorktree))
            items.append(PaletteItem(id: "c-open-file", group: .commands, title: String(localized: "Dosya aç…"), subtitle: String(localized: "\(project.name) içinde adıyla ara"), hint: Shortcuts.shared.hint(for: .openFile), action: .quickOpen))
            let visible = store.visibleSideTab(of: project)?.choice
            for tab in SideTab.choices {
                items.append(PaletteItem(id: "c-\(tab.rawValue)", group: .commands, title: visible == tab ? String(localized: "\(tab.title): yan paneli küçült") : String(localized: "\(tab.title): yan panelde aç"),
                                         subtitle: project.name, hint: tab.shortcut ?? "", action: .toggleSideTab(tab)))
            }
            if store.sideSession != nil || store.mainSessions(of: project).count > 1 {
                items.append(PaletteItem(id: "c-split", group: .commands, title: store.sideSession == nil ? String(localized: "Oturumu yan panele al") : String(localized: "Yandaki oturumu ana alana al"),
                                         subtitle: project.name, hint: Shortcuts.shared.hint(for: .toggleSideSession), action: .toggleSideSession))
            }
            let current = store.account(for: project).id
            for account in store.accounts where account.id != current {
                items.append(PaletteItem(id: "c-acc-\(account.id)", group: .commands, title: String(localized: "Hesap değiştir: \(account.name)"),
                                         subtitle: String(localized: "\(project.name) projesinde yeni sekmeler için"), action: .setAccount(account.id)))
            }
        }
        items.append(PaletteItem(id: "c-overview", group: .commands, title: String(localized: "Genel bakış"), action: .overview))
        items.append(PaletteItem(id: "c-project", group: .commands, title: String(localized: "Proje ekle…"), hint: Shortcuts.shared.hint(for: .addProject), action: .addProject))
        items.append(PaletteItem(id: "c-settings", group: .commands, title: String(localized: "Ayarlar…"), subtitle: String(localized: "Hesaplar ve kayıtlı istemler"), hint: "⌘,", action: .settings))
        items.append(PaletteItem(id: "c-relaunch", group: .commands, title: String(localized: "Kokpit'i yeniden başlat"),
                                 subtitle: String(localized: "Sekmeler yeniden açılır, Claude konuşmaları kaldığı yerden sürer"), hint: Shortcuts.shared.hint(for: .relaunch), action: .relaunch))
        for runner in Extensions.shared.active {
            for listed in runner.commands.listed {
                let command = listed.item
                items.append(PaletteItem(id: "x-\(runner.id)-\(listed.id)", group: .commands, title: "\(runner.manifest.name): \(command.title)",
                                         subtitle: String(localized: "eklenti"), action: .extensionCommand(extension: runner.id, command: command.id)))
            }
        }
        return items
    }

    private var promptItems: [PaletteItem] {
        guard store.activeSession != nil, !store.coversProject else { return [] }
        return store.prompts.map {
            PaletteItem(id: "p-\($0.id)", group: .prompts, title: $0.title, subtitle: $0.text, hint: String(localized: "etkin sekmeye yazar"), action: .insertPrompt($0.text))
        }
    }

    private func loadHistory() async {
        guard let project = store.selectedProject else { return }
        let accounts = store.accounts
        let preferred = store.account(for: project).id
        let open = Set(store.projects.flatMap(\.sessions).map { store.conversationID(of: $0) })
        let home = home
        let found = await Task.detached {
            HistoryReader.recent(projectPath: project.path, accounts: accounts, excluding: open, preferred: preferred, home: home, limit: .max)
                .map { conversation in
                    PaletteItem(id: "h-\(conversation.account)-\(conversation.conversationID)", group: .history, title: conversation.title,
                                subtitle: accounts.count > 1 ? "\(project.name) · \(conversation.accountName)" : project.name,
                                hint: String(localized: "devam et"), date: conversation.modified,
                                action: .resume(conversationID: conversation.conversationID, account: conversation.account))
                }
        }.value
        history = found
    }

    // MARK: Eylemler

    private func index(in items: [PaletteItem]) -> Int {
        selectedID.flatMap { id in items.firstIndex { $0.id == id } } ?? 0
    }

    private func move(_ delta: Int, in items: [PaletteItem]) -> KeyPress.Result {
        guard !items.isEmpty else { return .handled }
        selectedID = items[min(max(index(in: items) + delta, 0), items.count - 1)].id
        return .handled
    }

    private func close() {
        store.isPaletteOpen = false
    }

    private func run(_ items: [PaletteItem]) {
        let selected = index(in: items)
        guard items.indices.contains(selected) else { return }
        close()
        switch items[selected].action {
        case .reveal(let id): store.reveal(id)
        case .resume(let conversationID, let account): store.addSession(.claude, account: account, conversationID: conversationID)
        case .resumeAt(let path, let conversationID, let account): store.resumeConversation(conversationID, at: path, account: account)
        case .newSession(let kind): macs.openSession(kind)
        case .overview: store.showsOverview = true
        case .addProject: store.isPickingProject = true
        case .setAccount(let id): if let project = store.selectedProject { store.setAccount(id, for: project.id) }
        case .settings: openSettings()
        case .insertPrompt(let text): store.requestInput(text)
        case .toggleSideTab(let tab): store.toggleSideTab(tab)
        case .quickOpen:
            // Palet kapanınca odağı terminal alır; pencere ondan sonra açılır ki arama alanı odağı alsın.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [store] in store.quickOpenQuery = "" }
        case .newWorktree: store.isNamingWorktree = true
        case .toggleSideSession: store.toggleSideSession()
        // Palet kapandıktan sonra çalışır; çıkış uyarısı paletin üstünde açılmasın.
        case .relaunch: DispatchQueue.main.async { Relaunch.request() }
        // Onay ya da form isterse palet kapandıktan sonra açılır.
        case .extensionCommand(let id, let command):
            DispatchQueue.main.async {
                let extensions = Extensions.shared
                guard let action = extensions.runners[id]?.commands.first(where: { $0.id == command }) else { return }
                extensions.perform(action, in: id, origin: .main)
            }
        }
    }
}
