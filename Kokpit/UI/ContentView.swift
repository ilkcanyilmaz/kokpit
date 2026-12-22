import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var store: WorkspaceStore
    let browsers: BrowserHub
    let usage: UsageMonitor
    let turns: TurnLog
    let sleep: SleepLock

    var body: some View {
        NavigationSplitView {
            SidebarView(store: store, usage: usage)
                .navigationSplitViewColumnWidth(min: 216, ideal: 254, max: 360)
        } detail: {
            ZStack {
                // Proje görünümü Genel bakış açıkken de ağaçta kalır; yoksa terminallerin süreçleri sonlanırdı.
                if let project = store.selectedProject {
                    ProjectView(store: store, browsers: browsers, usage: usage, turns: turns, project: project)
                        .opacity(store.showsOverview ? 0 : 1)
                        .allowsHitTesting(!store.showsOverview)
                        .accessibilityHidden(store.showsOverview)
                } else if !store.showsOverview {
                    LaunchView(store: store, project: nil)
                }
                if store.showsOverview {
                    OverviewView(store: store, usage: usage)
                        .background { Surface.panel.ignoresSafeArea() }
                }
            }
            .navigationTitle(store.showsOverview ? "Genel bakış" : store.selectedProject?.name ?? "Kokpit")
            .navigationSubtitle(store.showsOverview ? "" : store.selectedProject?.path.abbreviatingHome ?? "")
            // Uyku kilidi projeden bağımsızdır; Genel bakışta ve proje seçili değilken de görünür.
            .toolbar {
                ToolbarItem(placement: .primaryAction) { SleepLockButton(lock: sleep) }
            }
        }
        .overlay {
            if store.isPaletteOpen { PaletteView(store: store) }
        }
        // Limitte duran sekmeler sıfırlanınca kendiliğinden sürer; hangi proje açık olursa olsun pencere boyunca çalışır.
        .task {
            while !Task.isCancelled {
                await AutoResume.tick(store: store, usage: usage)
                try? await Task.sleep(for: .seconds(20))
            }
        }
        .task {
            while !Task.isCancelled {
                store.refreshSuggestions()
                await store.refreshInterruptions()
                await store.refreshQuestions()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: store.projects.map(\.id)) { _, ids in browsers.prune(keeping: ids) }
        .fileImporter(isPresented: $store.isPickingProject, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { store.addProject(at: url) }
        }
        .sheet(isPresented: $store.isNamingWorktree) {
            if let project = store.selectedProject { WorktreeSheet(store: store, project: project) }
        }
        .sheet(item: Binding { store.sessionEditingStartup.map(SessionReference.init) } set: { store.sessionEditingStartup = $0?.id }) { reference in
            StartupCommandSheet(store: store, sessionID: reference.id)
        }
        .confirmationDialog(
            "Sekme kapatılsın mı?",
            isPresented: Binding { store.sessionPendingClose != nil } set: { if !$0 { store.sessionPendingClose = nil } },
            presenting: store.sessionPendingClose
        ) { id in
            Button("Sekmeyi kapat", role: .destructive) { store.closeSession(id) }
        } message: { id in
            Text(store.closeWarning(for: id) ?? "")
        }
        .alert("İşlem tamamlanamadı", isPresented: Binding { store.errorMessage != nil } set: { if !$0 { store.errorMessage = nil } }) {
            Button("Tamam") {}
        } message: {
            Text(store.errorMessage ?? "")
        }
    }
}

private struct SessionReference: Identifiable {
    let id: Session.ID
}

/// Terminal sekmesinin açılış komutu: sekme her başladığında (uygulama açılışı dahil) kendiliğinden çalışır.
private struct StartupCommandSheet: View {
    let store: WorkspaceStore
    let sessionID: Session.ID
    @Environment(\.dismiss) private var dismiss
    @State private var command = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Açılış komutu").font(.headline)
            Text("Bu terminal sekmesi her başladığında komut kendiliğinden çalıştırılır: uygulamayı açtığında geliştirme sunucun da ayağa kalkar. Boş bırakırsan hiçbir şey çalışmaz.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Komut", text: $command, prompt: Text("npm run dev"))
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
                .onSubmit(save)
            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) { dismiss() }
                Button("Kaydet", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear { command = store.startupCommand(of: sessionID) }
    }

    private func save() {
        store.setStartupCommand(command, for: sessionID)
        dismiss()
    }
}

private struct WorktreeSheet: View {
    let store: WorkspaceStore
    let project: Project
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var prompt = ""
    @State private var isWorking = false
    @State private var failure: String?

    /// Ad boş bırakılırsa istemin ilk sözcüklerinden üretilir.
    private var effectiveName: String { TaskName.derive(name: name, prompt: prompt) }
    private var slug: String { AccountProvisioner.slug(effectiveName) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Yeni görev").font(.headline)
            Text("\(project.name) deposunda ayrı bir çalışma kopyası (worktree) ve yeni bir dal açılır. Claude o klasörde çalışır; proje klasöründeki dosyalara dokunmaz. Bitince Değişiklikler panelinden inceleyip ana dala birleştirir ya da worktree'yi silersin.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("İstem", text: $prompt, prompt: Text("Claude'a ne yaptırmak istiyorsun? (isteğe bağlı)"), axis: .vertical)
                .lineLimit(3...8)
                .textFieldStyle(.roundedBorder)
            Text(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                 ? "Boş bırakırsan sekme açılır, istemi kendin yazarsın."
                 : "İstem, sekme açılınca Claude'a kendiliğinden gönderilir. Yeni klasör için güven sorusu çıkarsa önce onu yanıtlarsın.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Ad", text: $name, prompt: Text(effectiveName.isEmpty ? "ör. odeme-akisi" : effectiveName))
                .textFieldStyle(.roundedBorder)
                .onSubmit(create)
            if !slug.isEmpty {
                Text("Dal: claude/\(slug)\nKlasör: \(project.name)-worktrees/\(slug)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            if let failure {
                Text("Oluşturulamadı: \(failure)\nBaşka bir ad dene ya da klasörün bir git deposu olduğunu kontrol et.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                // Klasör oluşturulurken vazgeçilemez: işlem yine biter ve sekme açılırdı.
                Button("Vazgeç", role: .cancel) { dismiss() }
                    .disabled(isWorking)
                Button("Oluştur", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(slug.isEmpty || isWorking)
            }
        }
        .padding(20)
        .frame(width: 520)
        .interactiveDismissDisabled(isWorking)
    }

    private func create() {
        guard !slug.isEmpty, !isWorking else { return }
        isWorking = true
        failure = nil
        let name = effectiveName
        let prompt = prompt
        Task {
            do throws(GitFailure) {
                let worktree = try await GitService.addWorktree(named: name, repository: project.path)
                store.addSession(.claude, to: project.id, worktreePath: worktree.path, branch: worktree.branch, initialPrompt: prompt)
                dismiss()
            } catch {
                failure = error.message
            }
            isWorking = false
        }
    }
}

private struct ProjectView: View {
    let store: WorkspaceStore
    let browsers: BrowserHub
    let usage: UsageMonitor
    let turns: TurnLog
    let project: Project
    @AppStorage("sidePanelWidth") private var panelWidth = 520.0
    /// Panel genişletilmeden önceki genişlik.
    @AppStorage("sidePanelNarrowWidth") private var narrowPanelWidth = 520.0
    private static let expandedPanelWidth = 10_000.0
    @State private var availableHeight: CGFloat = 720
    @AppStorage("historyHeight") private var historyHeight = 300.0
    /// Kapatılan geçiş önerileri (sekme ve neden başına); uygulama yeniden açılınca öneri yine görünür.
    @State private var dismissedAdvice: Set<String> = []
    @State private var branch = BranchWatcher()
    /// Onay bekleyen hesap değişikliği ve uyarıdaki "bir daha sorma" kutusu.
    @State private var accountChange: Account.ID?
    @State private var skipsRestartWarning = false

    /// Projenin hesabını değiştirir. Başka hesapla açık Claude sekmesi varsa onları da geçirir; önce (kapatılmadıysa) sorar.
    /// - `always`: kullanıcı açık sekmeleri geçirmeyi menüden kendisi istedi; ayar kapalı olsa da geçirilir.
    private func chooseAccount(_ accountID: Account.ID, always: Bool = false) {
        guard always || store.preferences.switchRestartsSessions, !store.sessionsToMove(in: project.id, to: accountID).isEmpty else {
            store.setAccount(accountID, for: project.id)
            return
        }
        if store.preferences.confirmSwitchRestart {
            skipsRestartWarning = false
            accountChange = accountID
        } else {
            store.moveProject(project.id, to: accountID, fresh: store.preferences.switchStartsFresh)
        }
    }

    /// Etkin sekmenin klasörü: ayrı çalışma kopyasındaki sekmede o kopya, yoksa proje klasörü.
    private var activeDirectory: String { store.activeSession.map { store.directory(of: $0, in: project) } ?? project.path }

    /// Eşik uyarısını kapatmak, sonradan gelen gerçek limit hatasını gizlemez.
    private static func adviceKey(_ session: Session, _ reason: SwitchAdvice.Reason) -> String {
        "\(session.id)|\(reason.isHit ? "hit" : "near")"
    }

    /// Etkin Claude sekmesinin hesabı limitine yaklaştıysa ya da Claude limit hatası verdiyse, başka hesapla devam etme önerisi.
    private var advice: (session: Session, suggestion: SwitchAdvice.Suggestion)? {
        guard store.preferences.suggestSwitch, let session = store.activeSession, session.kind == .claude,
              let suggestion = SwitchAdvice.suggestion(
                active: store.account(session.accountID).id, accounts: store.accounts, limits: usage.limits,
                identities: usage.identities, threshold: store.preferences.switchThreshold,
                hit: usage.limitHits[session.id], now: usage.refreshedAt
              ), !dismissedAdvice.contains(Self.adviceKey(session, suggestion.reason)) else { return nil }
        return (session, suggestion)
    }

    var body: some View {
        VStack(spacing: 0) {
            TabBar(store: store, project: project)
            if let session = store.activeSession, case .waiting(let message) = store.status(of: session.id) {
                HStack(spacing: 8) {
                    StatusIcon(status: .waiting(message))
                    Text(message.map { "Bu oturum yanıtını bekliyor: \($0)" } ?? "Bu oturum yanıtını bekliyor.")
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .font(.callout)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Surface.waiting.opacity(0.12), in: .rect(cornerRadius: 8))
                .padding(.top, 6)
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            }
            if let session = store.activeSession, let target = store.pendingSwitches[session.id] {
                PendingSwitchBanner(store: store, session: session, target: store.account(target))
            }
            if let advice {
                SwitchBanner(store: store, session: advice.session, suggestion: advice.suggestion, now: usage.refreshedAt,
                             resumeDue: AutoResume.due(for: advice.session, store: store, usage: usage)) {
                    // Geçildi: eski sekmede öneri bir daha çıkmaz.
                    dismissedAdvice.formUnion(["\(advice.session.id)|hit", "\(advice.session.id)|near"])
                } onDismiss: {
                    dismissedAdvice.insert(Self.adviceKey(advice.session, advice.suggestion.reason))
                }
            }
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    terminals
                    if let panel = project.sidePanel {
                        ResizeHandle(width: $panelWidth)
                        Group {
                            switch panel {
                            case .browser:
                                BrowserPane(store: store, tabs: browsers.tabs(for: project, account: store.account(for: project)) { urls, selected in
                                    store.setBrowserTabs(urls, selected: selected, for: project.id)
                                }, isExpanded: panelWidth >= Self.expandedPanelWidth) {
                                    if panelWidth >= Self.expandedPanelWidth {
                                        panelWidth = narrowPanelWidth
                                    } else {
                                        narrowPanelWidth = panelWidth
                                        panelWidth = Self.expandedPanelWidth
                                    }
                                } onClose: {
                                    store.togglePanel(.browser)
                                }
                            case .changes:
                                ChangesTab(store: store, turns: turns, project: project, session: store.activeSession)
                            case .design:
                                DesignPane(store: store, directory: store.activeSession.map { store.directory(of: $0, in: project) } ?? project.path)
                            }
                        }
                        .id(project.id)
                        .frame(width: min(max(panelWidth, 320), max(geometry.size.width - 280, 320)))
                        // Yan panel, terminal zemininin üstünde duran yuvarlak köşeli bir içerik kartıdır.
                        .clipShape(RoundedRectangle(cornerRadius: Surface.panelRadius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Surface.panelRadius, style: .continuous).strokeBorder(.separator))
                        .padding(.trailing, 10)
                        .padding(.bottom, 6)
                    }
                }
            }
            if project.showsHistory == true {
                HeightHandle(height: $historyHeight)
                GitTab(store: store, directory: store.activeSession.map { store.directory(of: $0, in: project) } ?? project.path,
                            isWorking: store.activeSession.map { store.status(of: $0.id) == .working } ?? false)
                    .id(project.id)
                    .frame(height: min(max(historyHeight, 160), max(160, availableHeight * 0.62)))
                    .clipShape(RoundedRectangle(cornerRadius: Surface.panelRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Surface.panelRadius, style: .continuous).strokeBorder(.separator))
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }
            let account = store.activeSession.map { store.account($0.accountID) }
            StatusBar(
                session: store.activeSession,
                account: account,
                identity: account.flatMap { usage.identities[$0.id] },
                stats: store.activeSession.flatMap { usage.sessions[$0.id] },
                choice: store.activeSession.flatMap { store.choices[$0.id] },
                defaults: account.flatMap { usage.defaults[$0.id] },
                canChange: store.activeSession.map { store.canSendCommand(to: $0.id) } ?? false,
                setModel: { model in if let session = store.activeSession { store.setModel(model, for: session.id) } },
                setEffort: { effort in if let session = store.activeSession { store.setEffort(effort, for: session.id) } },
                directory: store.activeSession.map { store.directory(of: $0, in: project) } ?? project.path
            )
        }
        // Terminal zemini başlık çubuğunun ve kenar çubuğunun altına kadar uzanır; denetimler onun üstünde yüzer.
        .background { Surface.terminal.ignoresSafeArea() }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { availableHeight = $0 }
        .toolbarBackgroundVisibility(store.showsOverview ? .automatic : .hidden, for: .windowToolbar)
        // Model ve token sayıları sekme seçilince ve Claude her tur bitirdiğinde yeniden okunur.
        .task(id: store.activeSession.map { "\($0.id)|\(store.status(of: $0.id))" }) {
            guard let session = store.activeSession, session.kind == .claude else { return }
            await usage.refreshSession(session, conversationID: store.conversationID(of: session),
                                       directory: store.directory(of: session, in: project),
                                       configDir: store.account(session.accountID).configDir)
        }
        .onChange(of: store.splitSession?.id, initial: true) { _, id in
            if let id { store.ensureStarted(id) }
        }
        .toolbar(removing: store.showsOverview ? nil : .title)
        .task(id: activeDirectory) { await branch.watch(activeDirectory) }
        // Claude limit hatasıyla durduysa ölçümü beklemeden görülür: etkin sekmenin kaydının sonuna birkaç saniyede bir bakılır.
        .task(id: "\(store.activeSession?.id.uuidString ?? "")|\(store.preferences.suggestSwitch)") {
            guard store.preferences.suggestSwitch else { return }
            while !Task.isCancelled {
                if let session = store.activeSession, session.kind == .claude {
                    await usage.refreshLimitHit(session, conversationID: store.conversationID(of: session),
                                                directory: store.directory(of: session, in: project),
                                                configDir: store.account(session.accountID).configDir)
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .alert("Açık sekmeler de \(store.account(accountChange).name) hesabına geçsin mi?",
               isPresented: Binding { accountChange != nil } set: { if !$0 { accountChange = nil } }, presenting: accountChange) { target in
            Button("Konuşmayı taşı") {
                if skipsRestartWarning {
                    store.preferences.confirmSwitchRestart = false
                    store.preferences.switchStartsFresh = false
                }
                store.moveProject(project.id, to: target)
            }
            Button("Yeni konuşma başlat") {
                if skipsRestartWarning {
                    store.preferences.confirmSwitchRestart = false
                    store.preferences.switchStartsFresh = true
                }
                store.moveProject(project.id, to: target, fresh: true)
            }
            Button("Yalnızca yeni sekmeler") {
                if skipsRestartWarning { store.preferences.switchRestartsSessions = false }
                store.setAccount(target, for: project.id)
            }
            Button("Vazgeç", role: .cancel) {}
        } message: { target in
            let moving = store.sessionsToMove(in: project.id, to: target)
            Text(SwitchBanner.restartWarning(target: store.account(target).name, count: moving.count,
                                             busy: moving.count { !store.canContinueElsewhere($0.id) }))
        }
        .dialogSuppressionToggle("Bir daha sorma; hep böyle yap", isSuppressed: $skipsRestartWarning)
        .alert("Dala geçilemedi", isPresented: Binding { branch.failure != nil } set: { if !$0 { branch.failure = nil } }) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(branch.failure ?? "")
        }
        .toolbar {
            if !store.showsOverview {
                // Başlık elle çizilir ki dal göstergesi adın solunda değil sağında dursun.
                ToolbarItem(placement: .navigation) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(project.name).font(.headline).lineLimit(1)
                        Text(project.path.abbreviatingHome).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                    .frame(maxWidth: 240, alignment: .leading)
                    .padding(.horizontal, 6)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                }
                .sharedBackgroundVisibility(.hidden)
                if let head = branch.head {
                    ToolbarItem(placement: .navigation) {
                        BranchIndicator(watcher: branch, head: head, directory: activeDirectory,
                                        isWorking: store.activeSession.map { store.status(of: $0.id) == .working } ?? false) {
                            if project.showsHistory != true { store.toggleHistory() }
                        }
                    }
                }
                ToolbarSpacer(.flexible)
                ToolbarItemGroup(placement: .primaryAction) {
                    SplitMenu(store: store, project: project)
                    Toggle(isOn: Binding { project.sidePanel == .browser } set: { _ in store.togglePanel(.browser) }) {
                        Label("Tarayıcı", image: "kp-browser")
                    }
                    .tip("Tarayıcı", shortcut: "⌘B", "Yan panelde yerleşik tarayıcıyı açar; Claude da sayfaları burada gezip deneyebilir.")
                    Toggle(isOn: Binding { project.sidePanel == .changes } set: { _ in store.togglePanel(.changes) }) {
                        Label("Değişiklikler", image: "kp-changes")
                    }
                    .tip("Değişiklikler", shortcut: "⌘D", "Değişen dosyaları ve farklarını gösterir; buradan commit edebilir ya da son turu geri alabilirsin.")
                    Toggle(isOn: Binding { project.sidePanel == .design } set: { _ in store.togglePanel(.design) }) {
                        Label("Tasarım", image: "kp-design")
                    }
                    .tip("Tasarım", shortcut: "⇧⌘E", "Projedeki tasarım dosyalarını önizler; Claude'dan yeni tasarım ya da değişiklik istersin.")
                    Toggle(isOn: Binding { project.showsHistory == true } set: { _ in store.toggleHistory() }) {
                        Label("Git geçmişi", image: "kp-history")
                    }
                    .tip("Git geçmişi", shortcut: "⌘Y", "Altta dalları ve commit'leri gösterir; çekme, gönderme ve birleştirme de buradadır.")
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    let account = store.account(for: project)
                    Menu {
                        Picker("Projenin hesabı", selection: Binding { account.id } set: { chooseAccount($0) }) {
                            ForEach(store.accounts) { Text($0.name).tag($0.id) }
                        }
                        .pickerStyle(.inline)
                        let behind = store.sessionsToMove(in: project.id, to: account.id).count
                        if behind > 0 {
                            Button("Başka hesapla açık \(behind) sekmeyi de \(account.name) hesabına geçir") { chooseAccount(account.id, always: true) }
                        }
                        Divider()
                        SettingsLink { Text("Hesapları yönet…") }
                    } label: {
                        Label {
                            Text(account.name)
                        } icon: {
                            Glyph("account", 17).foregroundStyle(account.tint.color)
                        }
                        .labelStyle(.titleAndIcon)
                    }
                    .tip("Hesap: \(account.name)", "Bu projenin kullandığı Claude hesabı. Değiştirince açık Claude sekmeleri de yeni hesapla yeniden başlayabilir.")
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    Button { store.isPaletteOpen = true } label: { Label("Komut Paleti", image: "kp-search") }
                        .tip("Komut paleti", shortcut: "⌘K", "Sekmelerde, projelerde ve geçmiş konuşmalarda arar; komut çalıştırır.")
                }
            }
        }
    }

    /// Bütün başlatılmış terminaller tek bir listede ve hep ağaçta durur: görünmeyenler gizlenir, yan yana görünümde
    /// yalnızca konumları değişir. Bir terminali başka bir kaba taşımak sürecini sonlandırırdı.
    private var terminals: some View {
        GeometryReader { geometry in
            let split = store.splitSession
            let half = max((geometry.size.width - 1) / 2, 0)
            let width = split == nil ? geometry.size.width : half
            ZStack(alignment: .topLeading) {
                ForEach(store.liveSessions) { live in
                    let isActive = live.session.id == store.activeSession?.id
                    let isSplit = live.session.id == split?.id
                    let directory = store.directory(of: live.session, in: live.project)
                    TerminalPane(
                        sessionID: live.session.id,
                        kind: live.session.kind,
                        hook: store.hookContext,
                        directory: directory,
                        configDir: store.account(live.session.accountID).configDir,
                        launch: ClaudeLaunch.decide(sessionID: live.session.id, conversationID: live.session.conversationID,
                                                    isNew: store.newConversations.contains(live.session.id)) { id in
                            HistoryReader.exists(id: id, projectPath: directory,
                                                 configDir: store.account(live.session.accountID).configDir,
                                                 home: FileManager.default.homeDirectoryForCurrentUser)
                        },
                        mcpConfigPath: live.session.kind == .claude ? store.mcpConfigPath?(live.session.id) : nil,
                        fontSize: store.preferences.fontSize,
                        startupCommand: live.session.startupCommand,
                        keepScrollback: store.preferences.keepScrollback,
                        usesMetal: store.preferences.metalRenderer,
                        promptSuggestions: store.preferences.promptSuggestions,
                        onLocalLink: { url in
                            store.setSidePanel(.browser, for: live.project.id)
                            let tabs = browsers.tabs(for: live.project, account: store.account(for: live.project)) {
                                store.setBrowserTabs($0, selected: $1, for: live.project.id)
                            }
                            // Sayfa zaten bir sekmede açıksa o seçilir; değilse seçili sekme boşsa orada, doluysa yeni sekmede açılır.
                            if let open = tabs.tabs.first(where: { $0.currentURL == url.absoluteString }) {
                                tabs.select(open.id)
                            } else if tabs.selected.currentURL == nil {
                                tabs.selected.open(url.absoluteString)
                            } else {
                                tabs.newTab(url: url.absoluteString)
                            }
                        },
                        initialPrompt: store.initialPrompts[live.session.id],
                        onFileLink: { $0.open(with: store.preferences.editor) },
                        // Palet ya da Genel bakış açıkken terminal klavye odağını almaz; kapanınca geri alır.
                        isActive: isActive && !store.isPaletteOpen && !store.showsOverview && store.view(of: live.session) == .terminal,
                        isVisible: (isActive || isSplit) && store.view(of: live.session) == .terminal,
                        focusToken: store.focusToken,
                        pendingInput: store.inputRequests[live.session.id],
                        onInputConsumed: { store.consumeInput(for: live.session.id, $0.id) },
                        onTitle: { store.setLiveTitle($0, for: live.session.id) },
                        onExit: { store.markExited(live.session.id, $0) }
                    )
                    // Telefon bu sekmeyi izliyorsa terminal telefonun sütun ve satır sayısına daralır; ikisi aynı ekranı görür.
                    .modifier(RemoteFitFrame(fit: store.appliedRemoteFit(for: live.session.id), isWatched: store.remoteFits[live.session.id] != nil,
                                             setIgnored: { store.setRemoteFitIgnored($0, for: live.session.id) },
                                             cell: TerminalPane.cellSize(of: live.session.id),
                                             limit: CGSize(width: width - 24, height: geometry.size.height - 12)))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(width: width, height: geometry.size.height, alignment: .topLeading)
                    .offset(x: isSplit ? half + 1 : 0)
                    // Konuşma görünümünde terminal gizlenir ama ağaçta kalır: kaldırılsaydı sekmedeki süreç sonlanırdı.
                    .opacity((isActive || isSplit) && store.view(of: live.session) == .terminal ? 1 : 0)
                    .allowsHitTesting((isActive || isSplit) && store.view(of: live.session) == .terminal)
                    .accessibilityHidden(!((isActive || isSplit) && store.view(of: live.session) == .terminal))
                }
                ForEach(store.liveSessions.filter { ($0.session.id == store.activeSession?.id || $0.session.id == split?.id) && store.view(of: $0.session) == .chat }) { live in
                    ConversationPane(store: store, session: live.session, isFocused: live.session.id == store.activeSession?.id)
                        .frame(width: width, height: geometry.size.height)
                        .offset(x: split != nil && live.session.id != store.activeSession?.id ? half + 1 : 0)
                }
                if split != nil {
                    Rectangle().fill(.separator).frame(width: 1, height: geometry.size.height).offset(x: half)
                }
                if let session = store.activeSession, let exit = store.exits[session.id] {
                    ExitOverlay(exit: exit, restart: { store.restart(session.id) }, close: { store.closeSession(session.id) })
                        .frame(width: width, height: geometry.size.height)
                }
                if project.sessions.isEmpty {
                    LaunchView(store: store, project: project)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                }
            }
        }
        .frame(minWidth: 200)
    }
}

/// Yan panelin genişliğini sürükleyerek değiştirir.
/// Yan yana görünüm düğmesi. Tıklayınca açar ya da kapatır; basılı tutunca yana hangi sekmenin geleceği seçilir.
struct SplitMenu: View {
    let store: WorkspaceStore
    let project: Project

    /// Menü satırı: sekmenin adı ve boşta değilse durumu.
    static func title(_ name: String, status: SessionStatus) -> String {
        switch status {
        case .idle: name
        case .working: "\(name) · çalışıyor"
        case .waiting: "\(name) · yanıt bekliyor"
        case .done: "\(name) · bitti"
        }
    }

    static func help(sessionCount: Int, isSplit: Bool) -> String {
        if sessionCount < 2 { return "Yan yana göstermek için ikinci bir sekme aç (+)" }
        return isSplit ? "Yan yana görünümü kapatır. Yandaki sekmeyi değiştirmek için basılı tut." : "İki sekmeyi aynı anda gösterir. Hangi sekmenin yana geleceğini seçmek için basılı tut."
    }

    var body: some View {
        let split = store.splitSession
        Menu {
            Section("Yanda gösterilecek sekme") {
                ForEach(project.sessions.filter { $0.id != project.selectedSessionID }) { session in
                    Toggle(Self.title(store.title(for: session), status: store.status(of: session.id)),
                           isOn: Binding { split?.id == session.id } set: { isOn in
                               if isOn { store.showInSplit(session.id) } else { store.toggleSplit() }
                           })
                }
            }
            if let split {
                Divider()
                Button("Sekmelerin yerini değiştir", systemImage: "arrow.left.arrow.right") { store.selectSession(split.id, in: project.id) }
                Button("Yan yana görünümü kapat", systemImage: "rectangle") { store.toggleSplit() }
            }
        } label: {
            Label("Yan yana", image: "kp-split")
                .foregroundStyle(split == nil ? Color.primary : Surface.accent)
        } primaryAction: {
            store.toggleSplit()
        }
        .menuIndicator(.hidden)
        .disabled(project.sessions.count < 2)
        .tip("Yan yana", shortcut: "⌘\\", Self.help(sessionCount: project.sessions.count, isSplit: split != nil))
        .accessibilityValue(split == nil ? "kapalı" : "açık")
    }
}

private struct ResizeHandle: View {
    @Binding var width: Double
    @State private var start: Double?
    @State private var isHovering = false

    var body: some View {
        Color.clear
            .frame(width: 10)
            .overlay {
                Capsule().fill(.tertiary).frame(width: 3, height: 36).opacity(isHovering ? 1 : 0)
                Color.clear
                    .frame(width: 10)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let base = start ?? width
                                start = base
                                width = min(max(base - value.translation.width, 320), 1200)
                            }
                            .onEnded { _ in start = nil }
                    )
                    .onHover { isInside in
                        isHovering = isInside
                        if isInside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
            }
            .accessibilityHidden(true)
    }
}

/// Seçim değişince etkin sekmeyi görünür tut. Yeni sekme menüsü kaydırma alanının dışında kalır.
private struct TabBar: View {
    let store: WorkspaceStore
    let project: Project
    @State private var hovered: Session.ID?
    @State private var recent: [RecentConversation] = []
    @State private var refreshTick = 0

    var body: some View {
        HStack(spacing: 8) {
            if !project.sessions.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) { tabs }
                        .onChange(of: project.selectedSessionID, initial: true) { _, id in
                            if let id { proxy.scrollTo(id) }
                        }
                }
            }
            Button { store.addSession(.claude) } label: {
                Glyph("add", 15).frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("Claude oturumu aç (⌘T)")
            .accessibilityLabel("Claude oturumu aç")
            Menu {
                Button("Claude oturumu", systemImage: "sparkle") { store.addSession(.claude) }
                Button("Terminal", systemImage: "terminal") { store.addSession(.shell) }
                Button("Yeni görev (ayrı worktree)…", systemImage: "arrow.triangle.branch") { store.isNamingWorktree = true }
                Menu("Önceki oturumlar", systemImage: "clock.arrow.circlepath") { recentMenu }
                let others = store.accounts.filter { $0.id != store.account(for: project).id }
                if !others.isEmpty {
                    Section("Başka hesapla") {
                        ForEach(others) { other in
                            Button("Claude oturumu · \(other.name)") { store.addSession(.claude, account: other.id) }
                        }
                    }
                }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 26).contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.leading, -6)
            .help("Terminal, görev, önceki oturum veya başka hesapla oturum aç")
            .accessibilityLabel("Yeni sekme seçenekleri")
            .task(id: "\(project.id)|\(project.path)|\(project.sessions.map(\.id))|\(store.accounts.map(\.id))|\(store.account(for: project).id)|\(refreshTick)") {
                await loadRecent()
            }
            .onChange(of: project.id) { recent = [] }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                refreshTick += 1
            }
            if project.sessions.isEmpty { Spacer(minLength: 0) }
            if let session = store.activeSession, session.kind == .claude {
                Picker("Görünüm", selection: Binding { store.view(of: session) } set: { store.setView($0, for: session.id) }) {
                    ForEach(SessionViewMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Terminal: Claude Code'un kendi ekranı. Konuşma: istemler ve yanıtlar düz metin olarak. Seçim bu sekme için hatırlanır.")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 42)
        .background(Surface.panel)
        .overlay(alignment: .bottom) { Divider() }
    }

    @ViewBuilder private var recentMenu: some View {
        if recent.isEmpty {
            Text("Bu projede kayıtlı konuşma yok")
        } else {
            let showsAccount = store.accounts.count > 1
            ForEach(recent) { item in
                Button(item.menuTitle(showsAccount: showsAccount)) {
                    store.addSession(.claude, account: item.account, conversationID: item.conversationID)
                }
            }
        }
        Divider()
        Button("Tüm geçmişte ara…", systemImage: "magnifyingglass") { store.isPaletteOpen = true }
    }

    private func loadRecent() async {
        let accounts = store.accounts
        let path = project.path
        let preferred = store.account(for: project).id
        let open = Set(store.projects.flatMap(\.sessions).map { store.conversationID(of: $0) })
        let home = FileManager.default.homeDirectoryForCurrentUser
        let found = await Task.detached {
            HistoryReader.recent(projectPath: path, accounts: accounts, excluding: open, preferred: preferred, home: home)
        }.value
        // Okuma sürerken proje ya da sekmeler değiştiyse sonuç atılır; yoksa eski projenin listesi yenisinin yerine geçebilir.
        guard !Task.isCancelled else { return }
        recent = found
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(project.sessions) { tab($0).id($0.id) }
        }
        .padding(3)
    }

    private func tab(_ session: Session) -> some View {
        let isActive = session.id == project.selectedSessionID
        let account = store.account(session.accountID)
        let title = store.title(for: session)
        return HStack(spacing: 6) {
            if store.accounts.count > 1 {
                Circle().fill(account.tint.color).frame(width: 7, height: 7)
                    .accessibilityLabel("\(account.name) hesabı")
            }
            Button {
                store.selectSession(session.id, in: project.id)
            } label: {
                Label { Text(title).contentTransition(.identity).animation(nil, value: title) } icon: { Glyph(session.kind.glyph, 15).foregroundStyle(.secondary) }
                    .lineLimit(1)
                    .frame(maxWidth: 208, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isActive ? .isSelected : [])
            if let branch = session.branch {
                Glyph("branch", 13)
                    .font(.caption)
                    .help("Ayrı çalışma kopyası · \(branch)")
                    .accessibilityLabel("Ayrı çalışma kopyası, dal \(branch)")
            }
            StatusIcon(status: store.status(of: session.id))
            Button {
                store.requestClose(session.id)
            } label: {
                Glyph("close", 12)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
                    .background(.quaternary.opacity(hovered == session.id ? 1 : 0), in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            // Kapatma düğmesi yalnızca etkin ya da üzerine gelinen sekmede görünür; yeri hep ayrılır.
            .opacity(isActive || hovered == session.id ? 1 : 0)
            .help("Sekmeyi kapat (⌘W)")
            .accessibilityLabel("\(title) sekmesini kapat")
        }
        .font(.callout)
        .fontWeight(isActive ? .medium : .regular)
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(height: 32)
        .foregroundStyle(isActive ? .primary : .secondary)
        .background(isActive ? Surface.raised : Color.primary.opacity(hovered == session.id ? 0.07 : 0), in: .rect(cornerRadius: 7))
        .overlay(alignment: .bottom) {
            if isActive { Capsule().fill(Surface.accent).frame(height: 2).padding(.horizontal, 8) }
        }
        .help(store.accounts.count > 1 ? "\(title)\nSekme hesabı: \(account.name)" : title)
        .contentShape(Rectangle())
        .onTapGesture { store.selectSession(session.id, in: project.id) }
        .onHover { hovered = $0 ? session.id : (hovered == session.id ? nil : hovered) }
        .contextMenu {
            if !isActive {
                Button("Yanda göster") { store.showInSplit(session.id) }
            }
            if session.kind == .shell {
                Button(session.startupCommand == nil ? "Açılış komutu ekle…" : "Açılış komutunu düzenle…") { store.sessionEditingStartup = session.id }
            } else {
                let current = store.account(session.accountID).id
                let others = store.accounts.filter { $0.id != current }
                if !others.isEmpty {
                    Menu("Başka hesapla devam et") {
                        ForEach(others) { other in
                            Button(other.name) { store.continueSession(session.id, with: other.id) }
                        }
                    }
                    // Tur sürerken kopyalanan konuşma yarım kalır.
                    .disabled(!store.canContinueElsewhere(session.id))
                }
                Toggle("Limit sıfırlanınca kendiliğinden devam et", isOn: Binding { store.resumesAfterLimit(session.id) } set: {
                    store.setResumeAfterLimit($0, for: session.id)
                })
                // Ayar açıkken bütün Claude sekmeleri devam eder; tek tek kapatılmaz.
                .disabled(store.preferences.resumeAfterLimit)
            }
            Divider()
            Button("Sekmeyi kapat") { store.requestClose(session.id) }
        }
    }
}

private struct ExitOverlay: View {
    let exit: WorkspaceStore.Exit
    let restart: () -> Void
    let close: () -> Void

    private var message: String {
        switch exit {
        case .code(let code): "Süreç bitti (çıkış kodu \(code))."
        case .unknown: "Süreç bitti."
        case .failedToStart: "Süreç başlatılamadı. Proje klasörü yerinde mi?"
        }
    }

    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 12) {
                Image(systemName: "stop.circle").foregroundStyle(.secondary)
                Text(message)
                Spacer()
                Button("Sekmeyi kapat", action: close)
                Button("Yeniden başlat", action: restart).buttonStyle(.borderedProminent)
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .frame(height: 44)
            .glassEffect(.regular, in: .capsule)
            .padding(12)
        }
    }
}

private struct StatusBar: View {
    let session: Session?
    let account: Account?
    let identity: AccountIdentity?
    let stats: SessionStats?
    let choice: SessionChoice?
    let defaults: SessionChoice?
    let canChange: Bool
    let setModel: (String) -> Void
    let setEffort: (String) -> Void
    let directory: String

    /// Öncelik: kullanıcının az önce seçtiği, sonra Claude'un son yanıtında kullanılan, sonra hesabın varsayılanı.
    private var model: String? { choice?.model ?? stats?.model ?? defaults?.model }
    private var effort: String? { choice?.effort ?? stats?.effort ?? defaults?.effort }
    private var lockedHelp: String { "Claude bu sekmede giriş satırındayken değiştirilebilir: açılırken, çalışırken ya da yanıt beklerken değil." }

    private var rule: some View { Divider().frame(height: 14).accessibilityHidden(true) }

    /// Bilgi çubuğunda komutlar öncelikli, uzun yollar gerektiğinde kısalır.
    var body: some View {
        HStack(spacing: 10) {
            if let account {
                HStack(spacing: 6) {
                    Circle().fill(account.tint.color).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(account.name).fontWeight(.medium).foregroundStyle(.primary).lineLimit(1).help(account.name)
                    // Giriş yapılan hesap Claude Code'un kendi kaydından okunur; kayıt yoksa bunu söyler.
                    if let email = identity?.email {
                        Text(([email] + [identity?.plan].compactMap { $0 }).joined(separator: " · ")).lineLimit(1).truncationMode(.middle).help(email).layoutPriority(-0.5)
                    } else {
                        Text("giriş yapılmamış").help("Bu hesabın klasöründe Claude Code girişi bulunamadı. Sekmede /login çalıştır.")
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(account.name) hesabı, \(identity?.email ?? "giriş yapılmamış")")
            }
            if let session {
                rule
                if session.kind == .claude {
                    Menu {
                        Picker("Model", selection: Binding { model.map(alias) ?? "" } set: { setModel($0) }) {
                            ForEach(ClaudeOption.models, id: \.self) { Text(ClaudeOption.modelLabel($0)).tag($0) }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label { Text(model.map(ClaudeOption.modelLabel) ?? "Model") } icon: { Glyph("agent", 15) }
                            .labelStyle(.titleAndIcon)
                    }
                    .menuStyle(.borderlessButton)
                    .tint(canChange ? Surface.accent : .secondary)
                    .fixedSize()
                    .disabled(!canChange)
                    .help(canChange ? "Modeli değiştir: sekmeye /model komutunu gönderir" : lockedHelp)
                    .accessibilityLabel("Model")
                    Menu {
                        Picker("Efor", selection: Binding { effort ?? "" } set: { setEffort($0) }) {
                            ForEach(ClaudeOption.efforts, id: \.self) { Text(ClaudeOption.effortLabel($0).capitalized(with: Locale(identifier: "tr"))).tag($0) }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label { Text(effort.map { "Efor: \(ClaudeOption.effortLabel($0))" } ?? "Efor") } icon: { Glyph("gauge", 15) }
                            .labelStyle(.titleAndIcon)
                    }
                    .menuStyle(.borderlessButton)
                    .tint(canChange ? Surface.accent : .secondary)
                    .fixedSize()
                    .disabled(!canChange)
                    .help(canChange ? "Eforu değiştir: sekmeye /effort komutunu gönderir" : lockedHelp)
                    .accessibilityLabel("Efor")
                } else {
                    Label("Terminal", image: "kp-terminal")
                }
            }
            Spacer(minLength: 8)
            if let branch = session?.branch {
                Label(branch, image: "kp-branch").lineLimit(1)
                rule
            }
            Text(directory.abbreviatingHome)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.head)
                .help(directory)
                .layoutPriority(-1)
            if session?.kind == .claude, let stats {
                rule
                Text("bağlam \(stats.context.compactTokens)")
                    .help("Son yanıtta modele giden token sayısı")
                rule
                Text("oturum \(stats.total.processed.compactTokens) token")
                    .help("Bu konuşmada işlenen toplam token: \(stats.total.output.compactTokens) çıktı; önbellekten okunanlar sayılmaz")
            }
        }
        .monospacedDigit()
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .frame(height: 34)
        .lineLimit(1)
        .background(Surface.panel)
        .overlay(alignment: .top) { Divider() }
    }

    /// "claude-opus-5-5" → "opus"; menüde seçili satırı işaretlemek için.
    private func alias(_ model: String) -> String {
        ClaudeOption.models.first { model.lowercased().contains($0) } ?? model
    }
}

/// Yeni görevin adı: kullanıcının yazdığı, yoksa istemin ilk sözcükleri.
enum TaskName {
    static func derive(name: String, prompt: String, words: Int = 4) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return prompt.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(words).joined(separator: " ")
    }
}

/// Telefonun izlediği sekmeyi telefonun boyutuna daraltır ve nedenini yanında söyler.
private struct RemoteFitFrame: ViewModifier {
    let fit: TerminalFit?
    /// Telefon sekmeyi izliyor; `fit` yoksa Mac boyutu seçilmiştir.
    let isWatched: Bool
    let setIgnored: (Bool) -> Void
    let cell: CGSize?
    let limit: CGSize

    /// Görünümün yapısı iki durumda da aynıdır: yapı değişseydi terminal görünümü yeniden kurulur ve sekmedeki süreç sonlanırdı.
    func body(content: Content) -> some View {
        let size: CGSize? = if let fit, let cell {
            CGSize(width: min(TerminalPane.size(for: fit, cell: cell).width, limit.width),
                   height: min(TerminalPane.size(for: fit, cell: cell).height, limit.height))
        } else {
            nil
        }
        content
            .frame(width: size?.width, height: size?.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .bottomTrailing) {
                if isWatched {
                    HStack(spacing: 8) {
                        Label(fit != nil ? "Telefon bu sekmeyi izliyor; terminal telefonun boyutunda." : "Telefon bu sekmeyi izliyor; terminal Mac boyutunda.",
                              systemImage: "iphone")
                            .foregroundStyle(.secondary)
                        Button(fit != nil ? "Mac boyutuna dön" : "Telefon boyutuna dön") { setIgnored(fit != nil) }
                            .controlSize(.small)
                            .help(fit != nil ? "Terminali pencereye yayar; telefonda satırlar küçülür ya da kayar." : "Terminali telefonun sütun ve satır sayısına daraltır.")
                    }
                    .font(.caption)
                    .padding(8)
                }
            }
    }
}
