import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var store: WorkspaceStore
    let browsers: BrowserHub
    let usage: UsageMonitor
    let turns: TurnLog
    let sleep: SleepLock
    let performance: PerformanceMonitor
    let devices: DeviceHub
    let files: FilesHub
    let macs: RemoteMacs
    @State private var columns = NavigationSplitViewVisibility.automatic
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView(store: store, usage: usage, macs: macs)
                .navigationSplitViewColumnWidth(min: 216, ideal: 254, max: 360)
        } detail: {
            ZStack {
                // Proje görünümü Genel bakış açıkken de ağaçta kalır; yoksa terminallerin süreçleri sonlanırdı.
                if let project = store.selectedProject {
                    ProjectView(context: SideContext(store: store, browsers: browsers, turns: turns, devices: devices, files: files), usage: usage, sleep: sleep, performance: performance, project: project,
                                isSidebarHidden: columns == .detailOnly)
                        .opacity(store.coversProject ? 0 : 1)
                        .allowsHitTesting(!store.coversProject)
                        .accessibilityHidden(store.coversProject)
                } else if !store.coversProject {
                    LaunchView(store: store, project: nil)
                }
                if store.showsOverview {
                    OverviewView(store: store, usage: usage)
                        .background { Surface.panel.ignoresSafeArea() }
                }
                if let link = store.selectedRemote {
                    // Kimlik projeye bağlı: başka uzak projeye geçince seçili sekme ve açık panel öncekinden kalmaz.
                    RemoteProjectView(store: store, macs: macs, link: link).id(link.id)
                }
            }
            .navigationTitle(store.showsOverview ? String(localized: "Genel bakış") : store.selectedRemote?.name ?? store.selectedProject?.name ?? String(localized: "Kokpit"))
            .navigationSubtitle(store.showsOverview ? "" : store.selectedRemote.map { macs.name(of: $0.host) }
                                ?? store.selectedProject?.path.abbreviatingHome ?? "")
            // Projede uyku kilidi oturum başlığında durur; Genel bakışta, uzak projede ve proje seçili değilken araç çubuğunda.
            .toolbar {
                if store.coversProject || store.selectedProject == nil {
                    ToolbarItem(placement: .primaryAction) { SleepLockButton(lock: sleep) }
                }
            }
        }
        // Tam ekranda araç çubuğu ayrı ve opak bir pencerede çizilir; fare ekranın üstüne gidince menü çubuğuyla birlikte iner.
        .windowToolbarFullScreenVisibility(.onHover)
        // Eklenti eylemlerinin onayı ve formu: alt çubuktaki panelden ve komut paletinden gelenler.
        .extensionPrompts(Extensions.shared, origin: .main)
        .overlay {
            if store.isPaletteOpen { PaletteView(store: store, macs: macs) }
            if store.quickOpenQuery != nil, let project = store.selectedProject { QuickOpenView(store: store, files: files, project: project).id(project.id) }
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
        .onChange(of: store.sideWindows) { old, new in
            for window in new where !old.contains(window) { openWindow(id: "side", value: window) }
            for window in old where !new.contains(window) { dismissWindow(id: "side", value: window) }
        }
        // Göster/gizle kısayolu ana pencere kapatılmışsa onu bu yoldan yeniden açar.
        .onAppear { WindowVisibility.openMainWindow = { [openWindow] in openWindow(id: "main") } }
        .fileImporter(isPresented: $store.isPickingProject, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { store.addProject(at: url) }
        }
        .sheet(isPresented: $store.isNamingWorktree) {
            if let project = store.selectedProject { WorktreeSheet(store: store, project: project) }
        }
        .sheet(item: Binding { store.sessionEditingStartup.map(SessionReference.init) } set: { store.sessionEditingStartup = $0?.id }) { reference in
            StartupCommandSheet(store: store, sessionID: reference.id)
        }
        .sheet(item: Binding { store.sessionRenaming.map(SessionReference.init) } set: { store.sessionRenaming = $0?.id }) { reference in
            RenameSheet(store: store, sessionID: reference.id)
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

/// Sekmenin adı: kullanıcının verdiği ad kalıcıdır, boş bırakılırsa ad yeniden kendiliğinden belirlenir.
struct RenameSheet: View {
    let store: WorkspaceStore
    let sessionID: Session.ID
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var isFocused: Bool

    private var session: Session? { store.project(containing: sessionID)?.sessions.first { $0.id == sessionID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sekmeyi yeniden adlandır").font(.headline)
            Text("Verdiğin ad, sen değiştirene kadar kalır. Boş bırakırsan sekme otomatik adına döner.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Sekme adı", text: $name, prompt: Text("Otomatik ad"))
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(save)
            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) { dismiss() }
                Button("Kaydet", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear {
            name = session.map(store.title(for:)) ?? ""
            isFocused = true
        }
    }

    private func save() {
        store.rename(sessionID, to: name)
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
            TextField("Ad", text: $name, prompt: Text(effectiveName.isEmpty ? String(localized: "ör. odeme-akisi") : effectiveName))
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
    let context: SideContext
    let usage: UsageMonitor
    let sleep: SleepLock
    let performance: PerformanceMonitor
    let project: Project
    let isSidebarHidden: Bool
    @AppStorage("sidePanelShare") private var sideShare = 0.5
    @State private var availableHeight: CGFloat = 720
    /// Başlık, sekme çubuğu ve uyarıların toplam yüksekliği; ana terminal bunun altında başlar.
    @State private var topHeight: CGFloat = 95
    @AppStorage("historyHeight") private var historyHeight = 300.0
    /// Kapatılan geçiş önerileri (sekme ve neden başına); uygulama yeniden açılınca öneri yine görünür.
    @State private var dismissedAdvice: Set<String> = []
    @State private var branch = BranchWatcher(center: .shared)
    /// Bildirimlerin örtmeyeceği alt alan (commit iletisi ve düğmeleri).
    @State private var toastInset: CGFloat = 0
    /// Onay bekleyen hesap değişikliği ve uyarıdaki "bir daha sorma" kutusu.
    @State private var accountChange: Account.ID?
    @State private var skipsRestartWarning = false

    private var store: WorkspaceStore { context.store }
    private var browsers: BrowserHub { context.browsers }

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

    /// Etkin sekmenin çalışma kopyası: Claude'un o an çalıştığı worktree, yoksa sekmenin açıldığı klasör.
    private var activeDirectory: String { store.activeSession.map { store.gitDirectory(of: $0, in: project) } ?? project.path }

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
            GeometryReader { geometry in
                let total = geometry.size.width, height = geometry.size.height
                let isShrunk = store.side(of: project).isShrunk, isExpanded = store.isSideExpanded(project)
                let sideWidth = SideLayout.sideWidth(total: total, share: sideShare, isShrunk: isShrunk, isExpanded: isExpanded)
                // Panel genişleyince ana terminal eski boyutunda kalır; her açılıp kapanışta satırları yeniden dizilmesin.
                let mainWidth = isExpanded ? total - SideLayout.open(total: total, share: sideShare) : total - sideWidth
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        header
                        Divider()
                        TabBar(store: store, project: project)
                        banners
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topHeight = $0 }
                    .frame(width: mainWidth)
                    .opacity(isExpanded ? 0 : 1)
                    .allowsHitTesting(!isExpanded)
                    .accessibilityHidden(isExpanded)
                    if store.activeSession == nil, !isExpanded {
                        LaunchView(store: store, project: project)
                            .frame(width: mainWidth, height: max(height - topHeight, 0))
                            .offset(y: topHeight)
                    }
                    SidePanelView(context: context, project: project, leadingInset: headerInset)
                        // Alan içeriğe yetmezse alttan kırpılır; başlık hep görünür.
                        .frame(width: sideWidth, height: height, alignment: .top)
                        .clipped()
                        .offset(x: total - sideWidth)
                    terminals(main: CGRect(x: 0, y: topHeight, width: mainWidth, height: max(height - topHeight, 0)),
                              side: CGRect(x: total - sideWidth, y: SideLayout.headerHeight + 1, width: sideWidth,
                                           height: max(height - SideLayout.headerHeight - 1 - (isExpanded && store.activeSession?.kind == .claude ? 51 : 0), 0)),
                              isExpanded: isExpanded)
                    if !isExpanded {
                        SideHandle(share: $sideShare, total: total, isEnabled: !isShrunk)
                            .frame(height: height)
                            .offset(x: total - sideWidth)
                    }
                }
            }
            if project.showsHistory == true {
                HeightHandle(height: $historyHeight)
                GitTab(store: store, project: project, directory: activeDirectory, revision: branch.revision)
                    .id(project.id)
                    .frame(height: min(max(historyHeight, 160), max(160, availableHeight * 0.62)))
            }
            BottomBar(store: store, usage: usage, performance: performance, watcher: branch, project: project, directory: activeDirectory)
        }
        .onPreferenceChange(ToastInsetKey.self) { toastInset = $0 }
        .overlay(alignment: .bottomTrailing) {
            GitToastStack(center: center, directory: activeDirectory)
                .padding(.trailing, 14)
                .padding(.bottom, BottomBar.height + 12 + toastInset)
        }
        .modifier(GitWindows(center: center))
        .onChange(of: center.route, initial: true) { showRoute() }
        // Terminal zemini başlık çubuğunun altına kadar uzanır; başlık satırları onun yerinde çizilir.
        .background { Surface.terminal.ignoresSafeArea() }
        .modifier(ExtendsUnderToolbar())
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { availableHeight = $0 }
        .toolbarBackgroundVisibility(store.coversProject ? .automatic : .hidden, for: .windowToolbar)
        // Model ve token sayıları sekme seçilince ve Claude her tur bitirdiğinde yeniden okunur.
        .task(id: store.activeSession.map { "\($0.id)|\(store.status(of: $0.id))" }) {
            guard let session = store.activeSession, session.kind == .claude else { return }
            await usage.refreshSession(session, conversationID: store.conversationID(of: session),
                                       directory: store.directory(of: session, in: project),
                                       configDir: store.account(session.accountID).configDir)
        }
        .onChange(of: store.sideSession?.id, initial: true) { _, id in
            if let id { store.ensureStarted(id) }
        }
        .toolbar(removing: store.coversProject ? nil : .title)
        .task(id: "\(activeDirectory)|\(center.revision(in: activeDirectory))") { await branch.watch(activeDirectory) }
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
        // Ayrı görünümde durur: "Bir daha sorma" kutusu altındaki bütün sorulara geçerdi.
        .background {
            Color.clear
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
        }
    }

    private var center: GitCenter { branch.center }

    /// Bildirimdeki düğme Git alanını açar; işlem başka bir projede ya da worktree'deyse oraya geçer.
    private func showRoute() {
        guard let route = center.route else { return }
        let isHere = if case .commits = route.destination { center.isSameRepository(activeDirectory, route.directory) } else { center.isSameWorkTree(activeDirectory, route.directory) }
        if !isHere { store.showGit(in: route.directory) } else if project.showsHistory != true { store.toggleHistory() }
    }

    /// Kenar çubuğu kapalıyken pencere düğmeleri ve kenar çubuğu düğmesi başlığın soluna gelir.
    private var headerInset: CGFloat { isSidebarHidden ? 146 : 0 }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(project.name).font(.headline).lineLimit(1)
                    .help(activeDirectory)
                    .accessibilityAddTraits(.isHeader)
                if let head = branch.head {
                    WorkingCopyLine(head: head, isWorktree: GitService.isLinkedWorktree(activeDirectory), directory: activeDirectory) {
                        if project.showsHistory != true { store.toggleHistory() }
                    }
                } else {
                    Text(project.path.abbreviatingHome).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                        .help(project.path)
                }
            }
            Spacer(minLength: 4)
            SleepLockButton(lock: sleep, showsTitle: false)
                .buttonStyle(HeaderButtonStyle())
            accountMenu
            Button { store.isPaletteOpen = true } label: { Glyph("search", 15).accessibilityLabel("Komut paleti") }
                .buttonStyle(HeaderButtonStyle())
                .tip(String(localized: "Komut paleti"), shortcut: Shortcuts.shared.label(for: .commandPalette), String(localized: "Sekmelerde, projelerde ve geçmiş konuşmalarda arar; komut çalıştırır."))
        }
        .padding(.leading, 16 + headerInset)
        .padding(.trailing, 12)
        .frame(height: SideLayout.headerHeight)
        .background(Surface.panel)
    }

    private var accountMenu: some View {
        let account = store.account(for: project)
        return Menu {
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
            HStack(spacing: 6) {
                Glyph("account", 15).foregroundStyle(account.tint.color)
                Text(account.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 120).fixedSize()
            }
        }
        .menuStyle(.button)
        .buttonStyle(HeaderButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .tip(String(localized: "Hesap: \(account.name)"), String(localized: "Bu projenin kullandığı Claude hesabı. Değiştirince açık Claude sekmeleri de yeni hesapla yeniden başlayabilir."))
        .accessibilityLabel("Hesap: \(account.name)")
    }

    @ViewBuilder private var banners: some View {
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
            .background(Surface.waiting.opacity(0.12))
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
    }

    /// Localhost bağlantısını yan paneldeki tarayıcıda açar. Sayfa zaten açıksa o seçilir; değilse seçili sayfa boşsa
    /// orada, doluysa yeni sayfada açılır.
    private func openLocal(_ url: URL, in project: Project) {
        let tabs = browsers.tabs(for: project, store: store)
        if let open = tabs.tabs.first(where: { $0.currentURL == url.absoluteString }) {
            tabs.select(open.id)
        } else if let page = tabs.panelPage, page.currentURL == nil {
            tabs.select(page.id)
            page.open(url.absoluteString)
        } else {
            tabs.newTab(url: url.absoluteString)
        }
        store.openSideTab(.browser, for: project.id)
    }

    /// Bütün başlatılmış terminaller tek bir listede ve hep ağaçta durur: görünmeyenler gizlenir, yan yana görünümde
    /// yalnızca konumları değişir. Bir terminali başka bir kaba taşımak sürecini sonlandırırdı.
    private func terminals(main: CGRect, side: CGRect, isExpanded: Bool) -> some View {
            let aside = store.sideSession
            let focusesSide = aside != nil && (isExpanded || store.focusedSideSession == aside?.id)
            return ZStack(alignment: .topLeading) {
                ForEach(store.liveSessions) { live in
                    let isMain = live.session.id == store.activeSession?.id
                    let isSide = live.session.id == aside?.id
                    let isDetached = store.isDetached(.session(live.session.id), in: live.project.id)
                    let isShown = (isMain && !isExpanded || isSide) && store.view(of: live.session) == .terminal
                    let area = isSide ? side : main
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
                        onLocalLink: { openLocal($0, in: live.project) },
                        initialPrompt: store.initialPrompts[live.session.id],
                        onFileLink: { link in
                            if store.preferences.opensFilesInPanel {
                                context.files.open(link.path, line: link.line, in: live.project, store: store)
                            } else {
                                link.open(with: store.preferences.editor)
                            }
                        },
                        onExternalFileLink: { $0.open(with: store.preferences.editor) },
                        onPanelFileLink: { context.files.open($0.path, line: $0.line, in: live.project, store: store) },
                        editor: store.preferences.editor,
                        optionKey: store.preferences.optionKey,
                        // Palet ya da Genel bakış açıkken terminal klavye odağını almaz; kapanınca geri alır.
                        isActive: isShown && isSide == focusesSide && !store.isPaletteOpen && !store.coversProject,
                        isVisible: isShown || isDetached,
                        focusToken: store.focusToken,
                        pendingInput: store.inputRequests[live.session.id],
                        onInputConsumed: { store.consumeInput(for: live.session.id, $0.id) },
                        onTitle: { store.setLiveTitle($0, for: live.session.id) },
                        onExit: { store.markExited(live.session.id, $0) }
                    )
                    // Telefon ya da başka bir Mac bu sekmeyi izliyorsa terminal onun sütun ve satır sayısını alır; ikisi aynı ekranı görür.
                    .modifier(RemoteFitFrame(fit: store.appliedRemoteFit(for: live.session.id), isWatched: store.remoteFits[live.session.id] != nil,
                                             viewer: store.remoteViewers[live.session.id],
                                             setIgnored: { store.setRemoteFitIgnored($0, for: live.session.id) },
                                             cell: TerminalPane.cellSize(of: live.session.id),
                                             limit: CGSize(width: area.width - 24, height: area.height - 12)))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(width: area.width, height: area.height, alignment: .topLeading)
                    .background(isShown && isSide ? Surface.terminal : .clear)
                    .offset(x: area.minX, y: area.minY)
                    // Konuşma görünümünde terminal gizlenir ama ağaçta kalır: kaldırılsaydı sekmedeki süreç sonlanırdı.
                    .opacity(isShown ? 1 : 0)
                    .allowsHitTesting(isShown)
                    .accessibilityHidden(!isShown)
                }
                if let session = store.activeSession, !isExpanded { overlay(of: session, in: main, isFocused: !focusesSide) }
                if let aside { overlay(of: aside, in: side, isFocused: focusesSide) }
            }
    }

    /// Oturumun konuşma görünümü ve bittiğinde çıkan bildirimi.
    @ViewBuilder private func overlay(of session: Session, in area: CGRect, isFocused: Bool) -> some View {
        if store.view(of: session) == .chat {
            ConversationPane(store: store, session: session, isFocused: isFocused)
                .id(session.id)
                .frame(width: area.width, height: area.height)
                .offset(x: area.minX, y: area.minY)
        }
        if let exit = store.exits[session.id] {
            ExitOverlay(exit: exit, restart: { store.restart(session.id) }, close: { store.closeSession(session.id) })
                .frame(width: area.width, height: area.height)
                .offset(x: area.minX, y: area.minY)
        }
    }
}

/// Oturum başlığındaki düğmeler: araç çubuğu düğmeleri gibi, yuvarlak zeminli.
/// Proje adının altındaki satır: etkin sekmenin branch'i ve repo'nun ana klasöründe mi, ayrı bir worktree'de mi olduğu.
private struct WorkingCopyLine: View {
    let head: HeadLabel
    let isWorktree: Bool
    let directory: String
    let openGit: () -> Void

    var body: some View {
        Button(action: openGit) {
            HStack(spacing: 4) {
                Group { if head.isDetached { Image(systemName: "number") } else { Glyph("branch", 11) } }.accessibilityHidden(true)
                Text(head.name).lineLimit(1).truncationMode(.middle)
                Text(verbatim: "·").accessibilityHidden(true)
                Text(isWorktree ? "Worktree" : "Ana klasör")
                    .fontWeight(isWorktree ? .semibold : .regular)
                    .foregroundStyle(isWorktree ? Surface.accent : Color.secondary)
                    .fixedSize()
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(directory.abbreviatingHome)\nGit alanını açmak için tıkla.")
    }
}

private struct HeaderButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .padding(.horizontal, 9)
            .frame(minWidth: 30, minHeight: 30)
            .background(Surface.raised.opacity(configuration.isPressed ? 0.6 : 1), in: .capsule)
            .contentShape(.capsule)
    }
}

/// Ana alan ile yan panel arasındaki çizgi; sürükleyince panelin payı değişir, çift tıklayınca yarıya döner.
private struct SideHandle: View {
    @Binding var share: Double
    let total: CGFloat
    let isEnabled: Bool
    @State private var start: Double?

    var body: some View {
        Rectangle().fill(.separator).frame(width: 1)
            .overlay {
                if isEnabled {
                    Color.clear
                        .frame(width: 9)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                .onChanged { value in
                                    let base = start ?? SideLayout.open(total: total, share: share)
                                    start = base
                                    guard total > 0 else { return }
                                    share = SideLayout.open(total: total, share: (base - value.translation.width) / total) / total
                                }
                                .onEnded { _ in start = nil }
                        )
                        .onTapGesture(count: 2) { share = 0.5 }
                        .onHover { isInside in
                            if isInside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                        }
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

    /// Yan panele alınan oturumlar kendi sekmesinde, yandadır.
    private var sessions: [Session] { store.mainSessions(of: project) }

    var body: some View {
        HStack(spacing: 8) {
            if !sessions.isEmpty {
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
            .help(Shortcuts.shared.titled(String(localized: "Claude oturumu aç"), .newClaudeTab))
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
            if sessions.isEmpty { Spacer(minLength: 0) }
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
        let reading = Task.detached(priority: .utility) {
            HistoryReader.recent(projectPath: path, accounts: accounts, excluding: open, preferred: preferred, home: home)
        }
        // Başka projeye geçilince süren okuma da durur; art arda geçişlerde taramalar üst üste binmez.
        let found = await withTaskCancellationHandler { await reading.value } onCancel: { reading.cancel() }
        // Okuma sürerken proje ya da sekmeler değiştiyse sonuç atılır; yoksa eski projenin listesi yenisinin yerine geçebilir.
        guard !Task.isCancelled else { return }
        recent = found
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(sessions) { tab($0).id($0.id) }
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
        .help(store.accounts.count > 1 ? String(localized: "\(title)\nSekme hesabı: \(account.name)") : title)
        .contentShape(Rectangle())
        .onTapGesture { store.selectSession(session.id, in: project.id) }
        .onHover { hovered = $0 ? session.id : (hovered == session.id ? nil : hovered) }
        .contextMenu {
            Button("Yeniden adlandır…") { store.sessionRenaming = session.id }
            if sessions.count > 1 {
                Button("Yan panele al") { store.moveToSide(session.id) }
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

struct ExitOverlay: View {
    let exit: WorkspaceStore.Exit
    let restart: () -> Void
    let close: () -> Void

    private var message: String {
        switch exit {
        case .code(let code): String(localized: "Süreç bitti (çıkış kodu \(code)).")
        case .unknown: String(localized: "Süreç bitti.")
        case .failedToStart: String(localized: "Süreç başlatılamadı. Proje klasörü yerinde mi?")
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

/// Yeni görevin adı: kullanıcının yazdığı, yoksa istemin ilk sözcükleri.
enum TaskName {
    static func derive(name: String, prompt: String, words: Int = 4) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return prompt.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(words).joined(separator: " ")
    }
}

/// İzlenen sekmeyi izleyenin (telefon, başka Mac) sütun ve satır sayısına getirir ve nedenini yanında söyler.
struct RemoteFitFrame: ViewModifier {
    let fit: TerminalFit?
    /// Telefon ya da başka bir Mac sekmeyi izliyor; `fit` yoksa bu Mac'in boyutu seçilmiştir.
    let isWatched: Bool
    /// İzleyen cihazın adı.
    let viewer: String?
    let setIgnored: (Bool) -> Void
    let cell: CGSize?
    /// Pencerede terminale ayrılan alan.
    let limit: CGSize

    /// Terminal görünümünün boyutu. Pencereye sığdırılmaz: başka bir Mac tam ekranda izlerken bu Mac'in penceresi daha
    /// küçük olabilir ve terminal büyümezdi. Pencereyi taşan kısım burada kırpılır (bkz. `alignment`); izleyen tam ekranı görür.
    static func terminalSize(fit: TerminalFit?, cell: CGSize?) -> CGSize? {
        guard let fit, let cell else { return nil }
        return TerminalPane.size(for: fit, cell: cell)
    }

    /// Terminal pencereye sığmıyorsa alt kenarı görünür kalır: istem ve son çıktı oradadır, kırpılan eski satırlardır.
    static func alignment(size: CGSize?, limit: CGSize) -> Alignment {
        guard let size, size.height > limit.height else { return .topLeading }
        return .bottomLeading
    }

    /// İzleyen telefon da olabilir başka bir Mac de; adı biliniyorsa söylenir.
    static func watchText(viewer: String?, fitsViewer: Bool) -> String {
        switch (viewer.flatMap { $0.isEmpty ? nil : $0 }, fitsViewer) {
        case (let name?, true): String(localized: "\(name) bu sekmeyi izliyor; terminal onun boyutunda.")
        case (let name?, false): String(localized: "\(name) bu sekmeyi izliyor; terminal bu Mac'in boyutunda.")
        case (nil, true): String(localized: "Bu sekme başka bir cihazdan izleniyor; terminal onun boyutunda.")
        case (nil, false): String(localized: "Bu sekme başka bir cihazdan izleniyor; terminal bu Mac'in boyutunda.")
        }
    }

    /// Görünümün yapısı iki durumda da aynıdır: yapı değişseydi terminal görünümü yeniden kurulur ve sekmedeki süreç sonlanırdı.
    func body(content: Content) -> some View {
        let size = Self.terminalSize(fit: fit, cell: cell)
        content
            .frame(width: size?.width, height: size?.height)
            .frame(width: max(limit.width, 0), height: max(limit.height, 0), alignment: Self.alignment(size: size, limit: limit))
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                if isWatched {
                    HStack(spacing: 8) {
                        Label(Self.watchText(viewer: viewer, fitsViewer: fit != nil), systemImage: "eye")
                            .foregroundStyle(.secondary)
                        Button(fit != nil ? "Bu Mac'in boyutuna dön" : "İzleyenin boyutuna dön") { setIgnored(fit != nil) }
                            .controlSize(.small)
                            .help(fit != nil ? "Terminali pencereye yayar; izleyen cihazda satırlar küçülür, kayar ya da boş kalır." : "Terminali izleyen cihazın sütun ve satır sayısına getirir.")
                    }
                    .font(.caption)
                    .padding(8)
                }
            }
    }
}
