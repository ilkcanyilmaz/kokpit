import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    let store: WorkspaceStore
    let usage: UsageMonitor
    let macs: RemoteMacs
    @Environment(\.openWindow) private var openWindow
    @State private var projectToRemove: Project?
    /// Listede sekmeleriyle birlikte çizilmiş projeler. İlk sekmesi açılan proje düz satırdan gruba dönüşür; seçim aynı çizimde yeni
    /// sekmeye geçerse liste o satırı iki kez çizer ve vurgulu olanı ekranda unutur. Seçim bu yüzden grup çizildikten sonra geçer.
    @State private var groupedProjects: Set<Project.ID> = []

    private enum Item: Hashable {
        case overview
        case project(Project.ID)
        case session(Project.ID, Session.ID)
        case remote(RemoteProjectLink.ID)
        case remoteSession(RemoteProjectLink.ID, UUID)
    }

    private var selection: Binding<Item?> {
        Binding {
            if store.showsOverview { return .overview }
            if let id = store.selectedRemoteID {
                if !store.collapsedRemotes.contains(id), let session = store.remoteSessionSelection[id] { return .remoteSession(id, session) }
                return .remote(id)
            }
            guard let project = store.selectedProject else { return nil }
            // Sekmeleri gizli projede seçili sekmenin satırı yoktur; vurgu proje satırında durur.
            if project.isCollapsed != true, groupedProjects.contains(project.id), let sessionID = project.selectedSessionID { return .session(project.id, sessionID) }
            return .project(project.id)
        } set: { item in
            switch item {
            case .overview: store.showsOverview = true
            case .project(let id): store.selectProject(id)
            case .session(let projectID, let sessionID): store.selectSession(sessionID, in: projectID)
            case .remote(let id): store.selectedRemoteID = id
            case .remoteSession(let id, let session):
                store.remoteSessionSelection[id] = session
                store.selectedRemoteID = id
            case nil: break
            }
        }
    }

    var body: some View {
        // Alt bölümün yüksekliği veri gelince değişir. Liste, yeniden yerleşirken başlık çubuğunun altındaki alanı da
        // kendine katıp pencereden taşabildiği için içerik, kendisine verilen yüksekliğe sabitlenir.
        GeometryReader { geometry in
            content(availableHeight: geometry.size.height).frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    private func content(availableHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            projects
            SidebarUsage(store: store, usage: usage, maxHeight: max(183, availableHeight * 0.48))
            HStack {
                SettingsLink {
                    Label { Text("Ayarlar") } icon: { Glyph("settings", 15) }
                }
                .help("Ayarlar (⌘,)")
                Spacer()
                Button { openWindow(id: "help") } label: {
                    Image(systemName: "questionmark.circle").frame(width: 24, height: 24)
                }
                .accessibilityLabel("Kokpit Yardımı")
                .help("Kokpit Yardımı (⌘?)")
            }
            .font(.callout)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 18)
            .padding(.bottom, 10)
        }
    }

    private var projects: some View {
        List(selection: selection) {
            Label { Text("Genel bakış") } icon: { Glyph("overview", 17).foregroundStyle(Surface.accent) }
                .fontWeight(.medium)
                .badge(store.waitingCount)
                .tag(Item.overview)
            Section {
                ForEach(store.projects) { project in
                    if project.sessions.isEmpty {
                        projectRow(project)
                    } else {
                        DisclosureGroup(isExpanded: Binding { project.isCollapsed != true } set: { store.setCollapsed(!$0, for: project.id) }) {
                            ForEach(project.sessions) { session in
                                sessionRow(session, in: project)
                            }
                            .onMove { rows, offset in store.arrangeSessions(of: project.id) { $0.moveRows(rows, to: offset) } }
                        } label: {
                            projectRow(project)
                        }
                    }
                }
                .onMove { rows, offset in store.arrangeProjects { $0.moveRows(rows, to: offset) } }
                ForEach(store.remoteProjects) { link in
                    remoteProject(link)
                }
            } header: {
                HStack {
                    Text("Projeler").foregroundStyle(.secondary)
                    Spacer()
                    if macs.isEnabled, !macs.connections.isEmpty {
                        Menu {
                            Button(Shortcuts.shared.titled(String(localized: "Klasör seç…"), .addProject)) { store.isPickingProject = true }
                            ForEach(macs.connections, id: \.host) { connection in
                                remoteMenu(connection)
                            }
                        } label: {
                            Glyph("add", 15).frame(width: 24, height: 22).contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("Proje ekle")
                        .accessibilityLabel("Proje ekle")
                    } else {
                        Button {
                            store.isPickingProject = true
                        } label: {
                            Glyph("add", 15).frame(width: 24, height: 22).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .help(Shortcuts.shared.titled(String(localized: "Proje ekle"), .addProject))
                        .accessibilityLabel("Proje ekle")
                    }
                }
            }
        }
        .onChange(of: store.projects.filter { !$0.sessions.isEmpty }.map(\.id), initial: true) { _, ids in groupedProjects = Set(ids) }
        .environment(\.defaultMinListRowHeight, 30)
        .scrollContentBackground(.hidden)
        .confirmationDialog(
            "\(projectToRemove?.name ?? "") listeden kaldırılsın mı?",
            isPresented: Binding { projectToRemove != nil } set: { if !$0 { projectToRemove = nil } },
            presenting: projectToRemove
        ) { project in
            Button("Listeden kaldır", role: .destructive) { store.removeProject(project.id) }
        } message: { project in
            Text("Açık \(project.sessions.count) sekme kapanır ve içlerinde çalışan süreçler sonlanır. Klasördeki dosyalara dokunulmaz.")
        }
    }

    // MARK: Uzak projeler

    /// Mac'teki projeler; işaretli olanlar kenar çubuğunda durur.
    private func remoteMenu(_ connection: RemoteMacConnection) -> some View {
        Menu("\(connection.name)") {
            if connection.isConnected {
                if connection.snapshot.projects.isEmpty { Text("Projesi yok") }
                ForEach(connection.snapshot.projects) { project in
                    let link = RemoteProjectLink(host: connection.host, projectID: project.id, name: project.name, path: project.path)
                    Toggle(project.name, isOn: Binding { store.isRemoteProjectAdded(link.id) } set: { _ in store.toggleRemoteProject(link) })
                }
            } else {
                Text("Bağlı değil")
            }
        }
    }

    @ViewBuilder
    private func remoteProject(_ link: RemoteProjectLink) -> some View {
        let connection = macs.connection(for: link.host)
        // Bağlantı yeniden kurulurken son bilinen sekmeler kalır; uzak proje ekranı da son halini gösterir.
        let isAvailable = connection?.isConnected == true || connection?.isReconnecting == true
        let project = isAvailable ? connection?.snapshot.projects.first { $0.id == link.projectID } : nil
        let sessions = project?.sessions.filter(\.isRunning) ?? []
        if sessions.isEmpty {
            remoteRow(link, connection: connection, sessions: sessions)
        } else {
            DisclosureGroup(isExpanded: Binding { !store.collapsedRemotes.contains(link.id) } set: { expanded in
                if expanded { store.collapsedRemotes.remove(link.id) } else { store.collapsedRemotes.insert(link.id) }
            }) {
                // Yerel sekme satırlarıyla aynı düzen: solda sekme türü, sağda durum. Durum simgesi solda olsaydı boşta
                // (simgesiz) sekmenin adı sola kayardı.
                ForEach(sessions) { session in
                    HStack {
                        Label {
                            Text(session.title.isEmpty ? (session.isClaude ? "Claude" : "Terminal") : session.title).lineLimit(1)
                        } icon: {
                            Glyph((session.isClaude ? Session.Kind.claude : .shell).glyph, 15).foregroundStyle(.secondary)
                        }
                        Spacer()
                        StatusIcon(status: session.sessionStatus)
                    }
                    .tag(Item.remoteSession(link.id, session.id))
                }
            } label: {
                remoteRow(link, connection: connection, sessions: sessions)
            }
        }
    }

    private func remoteRow(_ link: RemoteProjectLink, connection: RemoteMacConnection?, sessions: [RemoteSession]) -> some View {
        HStack {
            Label {
                Text(link.name).lineLimit(1).truncationMode(.middle)
            } icon: {
                Image(systemName: "desktopcomputer").foregroundStyle(link.id == store.selectedRemoteID ? Surface.accent : Color.secondary)
            }
            .fontWeight(.medium)
            Spacer()
            Text(connection?.name ?? link.host)
                .font(.caption).lineLimit(1).truncationMode(.tail).frame(maxWidth: 90, alignment: .trailing)
                .foregroundStyle(connection?.isConnected == true ? Color.secondary : Surface.waiting)
            if store.collapsedRemotes.contains(link.id), !sessions.isEmpty {
                StatusIcon(status: SessionStatus.summary(of: sessions.map(\.sessionStatus)))
            }
        }
        .tag(Item.remote(link.id))
        .help(connection?.isConnected == true ? String(localized: "\(link.path)\n\(connection?.name ?? link.host) üzerinde çalışır")
                                                : String(localized: "\(link.path)\n\(connection?.name ?? link.host) üzerinde çalışır · şu an bağlı değil"))
        .contextMenu {
            if let connection, connection.isConnected {
                Button("Claude oturumu aç") { connection.newSession(in: link.projectID, kind: "claude"); store.selectedRemoteID = link.id }
                Button("Terminal aç") { connection.newSession(in: link.projectID, kind: "shell"); store.selectedRemoteID = link.id }
                Divider()
            }
            Button("Listeden kaldır") { store.toggleRemoteProject(link) }
        }
    }

    private func projectRow(_ project: Project) -> some View {
        HStack {
            Label {
                Text(project.name).lineLimit(1).truncationMode(.middle)
            } icon: {
                Glyph("folder", 17).foregroundStyle(project.id == store.selectedProject?.id ? Surface.accent : Color.secondary)
            }
                .fontWeight(.medium)
            Spacer()
            if store.accounts.count > 1 {
                let account = store.account(for: project)
                Text(account.name)
                    .font(.caption)
                    .foregroundStyle(account.tint.color)
                    .lineLimit(1)
            }
            if project.isPinned == true { pin }
            // Sekmeler gizliyken durumları kaybolmasın: en önemlisi proje satırında görünür.
            if project.isCollapsed == true {
                StatusIcon(status: store.status(of: project))
            }
        }
        .tag(Item.project(project.id))
        .help(store.accounts.count > 1 ? String(localized: "\(project.path)\nVarsayılan hesap: \(store.account(for: project).name)") : project.path)
        .accessibilityValue(project.isCollapsed == true ? "\(project.sessions.count) sekme gizli" : "")
        .contextMenu {
            Button("Claude oturumu aç") { store.addSession(.claude, to: project.id) }
            Button("Terminal aç") { store.addSession(.shell, to: project.id) }
            if !project.sessions.isEmpty {
                Divider()
                Button(project.isCollapsed == true ? "Sekmeleri göster" : "Sekmeleri gizle") {
                    store.setCollapsed(project.isCollapsed != true, for: project.id)
                }
            }
            Divider()
            arrangeMenu(project.id, in: store.projects) { store.arrangeProjects($0) }
            Divider()
            Button("Projeyi listeden kaldır…", role: .destructive) { projectToRemove = project }
        }
    }

    private func sessionRow(_ session: Session, in project: Project) -> some View {
        let account = store.account(session.accountID)
        let title = store.title(for: session)
        let differentAccount = account.id != store.account(for: project).id
        return HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    // Başlık değişince metin güncellenmez, yenisiyle değiştirilir: seçili satırda liste eski metni silmeden
                    // yenisini üstüne çizebiliyor (iki başlık üst üste). Dışarıdan gelen animasyon da uygulanmaz.
                    Text(title).lineLimit(1)
                        .id(title)
                        .transaction { $0.animation = nil }
                    if differentAccount {
                        HStack(spacing: 5) {
                            Circle().fill(account.tint.color).frame(width: 6, height: 6)
                                .accessibilityHidden(true)
                            Text(account.name)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(account.tint.color)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        .accessibilityLabel("Sekme hesabı: \(account.name)")
                    }
                }
                .padding(.vertical, differentAccount ? 3 : 0)
            } icon: {
                Glyph(session.kind.glyph, 15).foregroundStyle(.secondary)
            }
            Spacer()
            if let branch = session.branch {
                Glyph("branch", 13)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(branch)
                    .accessibilityLabel("Ayrı çalışma kopyası, dal \(branch)")
            }
            if session.isPinned == true { pin }
            StatusIcon(status: store.status(of: session.id))
        }
        .tag(Item.session(project.id, session.id))
        .help(store.accounts.count > 1 ? String(localized: "\(title)\nSekme hesabı: \(account.name)") : title)
        .contextMenu {
            Button("Yeniden adlandır…") { store.sessionRenaming = session.id }
            Divider()
            arrangeMenu(session.id, in: project.sessions) { store.arrangeSessions(of: project.id, $0) }
            Divider()
            Button("Sekmeyi kapat") { store.requestClose(session.id) }
        }
    }

    private var pin: some View {
        Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(.secondary)
            .help("Sabitlendi").accessibilityLabel("Sabitlendi")
    }

    /// Sağ tık menüsünün sabitleme ve sıra düğmeleri; proje ve sekme satırlarında ortaktır.
    @ViewBuilder
    private func arrangeMenu<Row: Pinnable>(_ id: Row.ID, in rows: [Row], arrange: @escaping ((inout [Row]) -> Void) -> Void) -> some View {
        let isPinned = rows.first { $0.id == id }?.isPinned == true
        Button(isPinned ? "Sabitlemeyi kaldır" : "Sabitle") { arrange { $0.setPinned(!isPinned, id: id) } }
        Button("Yukarı taşı") { arrange { $0.step(id, by: -1) } }.disabled(!rows.canStep(id, by: -1))
        Button("Aşağı taşı") { arrange { $0.step(id, by: 1) } }.disabled(!rows.canStep(id, by: 1))
    }
}

/// Oturum durumu simgesi. Durumlar yalnızca renkle değil biçimle de ayrışır; boşta hiçbir şey çizilmez.
struct StatusIcon: View {
    let status: SessionStatus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch status {
        case .idle:
            EmptyView()
        case .working:
            SpinningSymbol(name: "circle.dotted", pointSize: 14, color: Surface.working, spins: !reduceMotion)
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Çalışıyor")
        case .waiting:
            Glyph("waiting", 16)
                .foregroundStyle(Surface.waiting)
                .accessibilityLabel("Seni bekliyor")
        case .done:
            Glyph("done", 16)
                .foregroundStyle(Surface.done)
                .accessibilityLabel("Bitti")
        }
    }
}

extension Account.Tint {
    var color: Color { Surface.accountColor(rawValue) }

    var label: String {
        switch self {
        case .purple: String(localized: "Mor")
        case .teal: String(localized: "Camgöbeği")
        case .orange: String(localized: "Turuncu")
        case .pink: String(localized: "Pembe")
        case .blue: String(localized: "Mavi")
        case .green: String(localized: "Yeşil")
        case .red: String(localized: "Kırmızı")
        case .yellow: String(localized: "Sarı")
        case .lime: String(localized: "Limon yeşili")
        case .slate: String(localized: "Arduvaz")
        }
    }
}

extension Session.Kind {
    var symbol: String {
        switch self {
        case .claude: "sparkle"
        case .shell: "terminal"
        }
    }
}

/// Sol alttaki kullanım bölümü: hesap başına bütün limitler ve elle yenileme düğmesi.
private struct SidebarUsage: View {
    let store: WorkspaceStore
    let usage: UsageMonitor

    let maxHeight: CGFloat

    /// Kalan süreler her yenilemede güncellenir.
    private var now: Date { usage.refreshedAt }

    @AppStorage(LiveLimits.preference) private var liveUsageEnabled = false
    @AppStorage("usageShowsAllAccounts") private var showsAll = false

    private var showsAccountNames: Bool { store.accounts.count > 1 }

    /// Etkin hesap: açık sekmenin hesabı; sekme yoksa seçili projenin, o da yoksa ilk hesap.
    private var activeAccount: Account? {
        if let session = store.activeSession, !store.coversProject { return store.account(session.accountID) }
        if let project = store.selectedProject { return store.account(for: project) }
        return store.accounts.first
    }

    /// Etkin hesap hep en üsttedir; diğerleri yalnızca bölüm genişletilince görünür.
    private var visibleAccounts: [Account] {
        guard let active = activeAccount else { return store.accounts }
        return [active] + (showsAll ? store.accounts.filter { $0.id != active.id } : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Label { Text("Limitler") } icon: { Glyph("usage", 15).foregroundStyle(Surface.accent) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                if usage.isRefreshing || usage.isPolling {
                    ProgressView().controlSize(.mini)
                }
                Button {
                    usage.refreshNow()
                } label: {
                    Glyph("refresh", 14).frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(usage.isRefreshing || usage.isPolling)
                .help(liveUsageEnabled ? "Claude Code üzerinden limitleri şimdi sorgula" : "Claude Code’un yerel limit kaydını tekrar oku")
                .accessibilityLabel("Limitleri yenile")
            }
            ScrollView {
                accountList
            }
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, height in
                if height > 0 { listHeight = height }
            }
            .frame(height: min(listHeight, maxHeight - (showsAccountNames ? 96 : 64)))
            if store.accounts.count > 1 {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { showsAll.toggle() }
                } label: {
                    HStack {
                        Text(showsAll ? "Yalnızca etkin hesap" : "Tüm hesaplar (\(store.accounts.count))")
                        Spacer()
                        Image(systemName: showsAll ? "chevron.up" : "chevron.down")
                    }.frame(height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .padding(12)
        .card()
        .padding(10)
    }

    @State private var listHeight: CGFloat = 118

    private var accountList: some View {
        VStack(spacing: 12) {
            ForEach(visibleAccounts) { account in
                VStack(alignment: .leading, spacing: 8) {
                    let snapshot = usage.limits[account.id]
                    let current = snapshot?.peak(at: now) != nil
                    if showsAccountNames || current {
                        HStack(spacing: 6) {
                            if showsAccountNames {
                                Circle().fill(account.tint.color).frame(width: 7, height: 7).accessibilityHidden(true)
                                Text(account.name).fontWeight(.medium).foregroundStyle(.primary).lineLimit(1).help(account.name)
                            }
                            if current, let date = snapshot?.fetchedAt {
                                if showsAccountNames { Spacer(minLength: 0) }
                                let time = date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated).locale(AppLanguage.locale))
                                Text(showsAccountNames ? time : String(localized: "Son ölçüm · \(time)"))
                                    .font(.caption).lineLimit(1)
                                    .help(String(localized: "Son ölçüm · \(date.formatted(date: .abbreviated, time: .shortened))"))
                                    .accessibilityLabel("Son ölçüm, \(time)")
                            }
                        }
                    }
                    if liveUsageEnabled, let message = usage.liveFailures[account.id]?.message {
                        Text(message).foregroundStyle(Surface.waiting)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if current, let limit = snapshot {
                        ForEach(limit.all, id: \.label) { item in
                            row(account, item.label, item.window)
                        }
                    } else if usage.identities[account.id] == nil {
                        plain(String(localized: "Giriş yok"), "—")
                            .help("Bu hesabın klasöründe Claude Code girişi bulunamadı. Bu hesapla bir Claude sekmesi açıp /login çalıştır.")
                    } else {
                        Text("Limit bilgisi yok").foregroundStyle(.secondary)
                        plain(String(localized: "Bugün"), usage.today[account.id].map { "\($0.processed.compactTokens) token" } ?? "…")
                            .help("Bu hesap için limit ölçümü alınamadı. Bugün bu Mac'te işlenen token sayısı gösteriliyor; limit yüzdesi değildir.")
                    }
                }
            }
            if usage.offersLiveCheck(for: visibleAccounts, isOn: liveUsageEnabled) { liveOffer }
        }
        .frame(maxWidth: .infinity)
    }

    /// Ayar bütün hesaplar içindir; kaç hesabın ölçümü eksik olursa olsun bir kez gösterilir.
    private var liveOffer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Canlı limit sorgusu kapalı. Açarsan Kokpit limitleri yaklaşık 5 dakikada bir Claude Code üzerinden internetten alır.")
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Button("Canlı sorguyu aç") { liveUsageEnabled = true }
                .controlSize(.small)
                .help("Sonra Ayarlar → Hesaplar bölümünden kapatabilirsin.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func plain(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).lineLimit(1)
            Spacer()
            Text(value).lineLimit(1)
        }
    }

    @ViewBuilder private func row(_ account: Account, _ label: String, _ window: LimitWindow?) -> some View {
        let title = label.prefix(1).uppercased() + label.dropFirst()
        if let window, window.isCurrent(at: now) {
            let remaining = window.resetsAt.map { UsageFormat.duration($0.timeIntervalSince(now)) }
            let resets = window.resetsAt.map { UsageFormat.resets(in: $0.timeIntervalSince(now)) }
            VStack(spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).lineLimit(1)
                    Spacer()
                    if let remaining { Text(remaining).foregroundStyle(.tertiary).lineLimit(1) }
                    Text("%\(window.percent)").fontWeight(.semibold).foregroundStyle(.primary)
                }
                ProgressView(value: Double(min(max(window.percent, 0), 100)), total: 100)
                    .controlSize(.small)
                    .tint(window.percent >= 90 ? Surface.waiting : account.tint.color)
            }
            .help([String(localized: "\(title) limitin doluluğu"), resets].compactMap(\.self).joined(separator: "; "))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(account.name), \(label) limit")
            .accessibilityValue([String(localized: "yüzde \(window.percent)"), resets].compactMap(\.self).joined(separator: ", "))
        } else {
            // Pencere sıfırlandıysa eski yüzde bir şey söylemez.
            let expired = window != nil && window?.resetsAt == nil
            plain(title, window == nil ? "—" : expired ? String(localized: "eski ölçüm") : String(localized: "sıfırlandı"))
                .help(window == nil ? "Bu limit için ölçüm yok."
                      : expired ? "Son ölçümde bu pencere henüz başlamamıştı ve ölçüm bir pencere boyundan eski; şimdiki doluluk bilinmiyor. Claude Code yeni bir ölçüm kaydedince güncellenir."
                      : "Bu pencere son ölçümden sonra sıfırlandı. Claude Code yeni bir ölçüm kaydedince güncellenir.")
        }
    }
}
