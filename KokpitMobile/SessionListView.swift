import SwiftUI

struct SessionListView: View {
    let fleet: MacFleet
    /// Ekranda gösterilen Mac'in bağlantısı.
    let client: RemoteClient
    @State private var addsMac = false
    @State private var confirmsUnpair = false
    @State private var confirmsSleep = false
    @State private var showsTailnet = false
    @State private var showsUsage = false
    @State private var accountChange: AccountChange?
    @State private var query = ""
    @State private var searching = false
    @State private var filter: RemoteSession.Status?

    private var projects: [RemoteProject] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return client.snapshot.projects.compactMap { project in
            let matches = term.isEmpty || project.name.localizedStandardContains(term)
            var result = project
            result.sessions = project.sessions.filter { session in
                guard filter == nil || (session.isRunning && session.status == filter) else { return false }
                return matches || session.title.localizedStandardContains(term)
                    || client.snapshot.account(session.accountID)?.name.localizedStandardContains(term) == true
                    || session.model.map(ModelName.label)?.localizedStandardContains(term) == true
            }
            return result.sessions.isEmpty && (!matches || filter != nil) ? nil : result
        }
    }

    var body: some View {
        NavigationStack {
            List { rows }
            .listSectionSpacing(8)
            .contentMargins(.top, 8, for: .scrollContent)
            .scrollContentBackground(.hidden).background(Surface.panel)
            .searchable(text: $query, isPresented: $searching, prompt: "Proje, sekme, hesap veya model")
            .navigationTitle("Kokpit")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { SessionView(client: client, sessionID: $0) }
            .toolbar { controls }
            .accountChangeAlert($accountChange, client: client)
            .sheet(isPresented: $showsUsage) { UsageView(client: client) }
            .alert("Kokpit", isPresented: Binding { client.notice != nil } set: { if !$0 { client.notice = nil } }) {
                Button("Tamam") { client.notice = nil }
            } message: { Text(client.notice ?? "") }
            .sheet(isPresented: $showsTailnet) {
                NavigationStack {
                    TailnetView(fleet: fleet)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Bitti") { showsTailnet = false } } }
                }
            }
            .confirmationDialog("Mac uyutulsun mu?", isPresented: $confirmsSleep, titleVisibility: .visible) {
                Button("Uyut", role: .destructive) { client.send(.sleepNow) }
                Button("Vazgeç", role: .cancel) {}
            } message: {
                Text("Mac uyurken telefondan bağlanamazsın ve Claude oturumları duraklar. Mac'i uyandırınca bağlantı kendiliğinden kurulur.")
            }
            .sheet(isPresented: $addsMac) { PairingView(fleet: fleet, isAdding: true) }
            .confirmationDialog("Eşleştirme kaldırılsın mı?", isPresented: $confirmsUnpair, titleVisibility: .visible) {
                Button("Kaldır", role: .destructive) { fleet.remove(client) }
                Button("Vazgeç", role: .cancel) {}
            } message: {
                Text("Bu telefon \(macName) Mac'ine bağlanamaz; yeniden bağlanmak için kodu yeniden taraman gerekir. Diğer Mac'ler etkilenmez.")
            }
        }
    }

    @ToolbarContentBuilder
    private var controls: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Menu {
                Section("Mac'ler") {
                    ForEach(fleet.clients, id: \.pairing?.host) { other in
                        Button {
                            fleet.select(other)
                        } label: {
                            if other === client { Label(name(of: other), systemImage: "checkmark") } else { Text(name(of: other)) }
                            Text(other.phase == .connected ? "Bağlı" : "Bağlı değil")
                        }
                    }
                }
                if !client.isDemo {
                    Button("Mac ekle…", systemImage: "plus") { addsMac = true }
                }
            } label: {
                HStack(spacing: 7) {
                    Glyph("cockpit", 25).foregroundStyle(Surface.accent)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 4) {
                            Text(client.snapshot.macName.isEmpty ? "Kokpit" : client.snapshot.macName).font(.headline)
                            Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(Surface.muted)
                        }
                        Text(connectionStatus)
                            .font(.caption).foregroundStyle(client.phase == .connected ? Surface.done : Surface.waiting)
                    }.lineLimit(1)
                }
                .foregroundStyle(Color.primary)
                .accessibilityElement(children: .combine)
            }
            .accessibilityLabel("Mac seç: \(macName)")
        }
        if client.snapshot.accounts.contains(where: { !$0.limits.isEmpty }) {
            ToolbarItem(placement: .topBarLeading) {
                Button { showsUsage = true } label: { Glyph("usage", 22) }
                    .accessibilityLabel("Hesap limitleri")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if let power = client.snapshot.power, client.phase == .connected {
                    Section("Mac") {
                        Toggle(isOn: Binding { power.keepAwake == true } set: { client.send(.setKeepAwake(on: $0)) }) {
                            Label("Hep uyanık", systemImage: "cup.and.saucer")
                            Text(power.isChanging ? "Değiştiriliyor…" : power.keepAwake == nil ? "Durum okunamadı" : "Mac boşta da kapak kapalıyken de uyumaz")
                        }
                        .disabled(power.keepAwake == nil || power.isChanging)
                        Button { confirmsSleep = true } label: {
                            Label("Mac'i uyut…", systemImage: "moon.zzz")
                            if power.keepAwake == true { Text("Önce Hep uyanık'ı kapat") }
                        }
                        .disabled(power.keepAwake == true || power.isChanging)
                    }
                }
                if client.isDemo {
                    Button("Demodan çık", systemImage: "xmark.circle") { fleet.remove(client) }
                } else {
                    Button("Yeniden bağlan", image: .kpRefresh) { client.connect() }
                    Button("Tailscale", image: .kpNetwork) { showsTailnet = true }
                    Button("Eşleştirmeyi kaldır…", systemImage: "iphone.slash", role: .destructive) { confirmsUnpair = true }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("Mac ve bağlantı seçenekleri")
        }
    }

    private var macName: String { name(of: client) }

    private func name(of client: RemoteClient) -> String {
        if !client.snapshot.macName.isEmpty { return client.snapshot.macName }
        return client.isDemo ? "Demo" : client.pairing?.host ?? "Mac"
    }

    private var connectionStatus: String {
        if client.isDemo { return String(localized: "Demo · Mac'e bağlı değil") }
        guard client.phase == .connected else { return String(localized: "Bağlı değil") }
        return client.snapshot.power?.keepAwake == true ? String(localized: "Bağlı · Hep uyanık") : String(localized: "Bağlı")
    }

    @ViewBuilder
    private var rows: some View {
        connectionSection
        rejectedSection
        if !client.snapshot.projects.isEmpty {
            filters.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            ForEach(projects) { project in
                Section {
                    if project.sessions.isEmpty {
                        Text("Açık sekme yok").foregroundStyle(Surface.muted)
                    }
                    ForEach(project.sessions) { session in
                        NavigationLink(value: session.id) {
                            SessionRow(session: session, account: client.snapshot.account(session.accountID),
                                       pendingAccount: client.snapshot.account(session.pendingAccountID))
                        }
                    }
                } header: {
                    HStack(spacing: 8) {
                        Glyph("folder", 19).foregroundStyle(Surface.accent)
                        Text(project.name).font(.headline).foregroundStyle(Color.primary)
                        Spacer()
                        if client.canSwitchAccounts, let account = client.snapshot.account(project.accountID) {
                            Menu {
                                AccountButtons(client: client, project: project, change: $accountChange)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(account.name).lineLimit(1)
                                    Image(systemName: "chevron.down").font(.caption2.bold())
                                }
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Surface.accountColor(account.tint))
                                .frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .accessibilityLabel("\(project.name) projesinin hesabı: \(account.name)")
                            .disabled(client.phase != .connected)
                        }
                        Menu {
                            Button("Claude oturumu", image: .kpAgent) { client.send(.newSession(project: project.id, kind: "claude")) }
                            Button("Terminal", image: .kpTerminal) { client.send(.newSession(project: project.id, kind: "shell")) }
                        } label: {
                            Glyph("add", 20).frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("\(project.name) projesinde yeni sekme")
                        .disabled(client.phase != .connected)
                    }
                    .textCase(nil).listRowInsets(EdgeInsets())
                }
                .listRowBackground(Surface.raised)
            }
            if projects.isEmpty {
                ContentUnavailableView {
                    Label("Eşleşen sekme yok", image: "kp-search")
                } actions: {
                    Button("Tümünü göster") { filter = nil; searching = false; query = "" }
                }
                .listRowBackground(Color.clear)
            }
        } else if client.phase == .connected {
            ContentUnavailableView("Proje yok", image: "kp-folder", description: Text("Mac’te Kokpit’e bir proje ekle."))
                .listRowBackground(Color.clear)
        }
    }

    /// Mac'in ekleyemediği görseller: hedef sekme burada seçilir ya da görsel silinir.
    @ViewBuilder
    private var rejectedSection: some View {
        let items = fleet.rejected.filter { $0.host == client.pairing?.host }
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    Menu {
                        ForEach(client.snapshot.projects) { project in
                            Section(project.name) {
                                ForEach(project.sessions.filter(\.isRunning)) { session in
                                    Button(session.title) { fleet.resend(item, to: session.id) }
                                }
                            }
                        }
                        Button("Görseli sil", systemImage: "trash", role: .destructive) { fleet.discard(item) }
                    } label: {
                        Label(item.name, systemImage: "photo.badge.exclamationmark").lineLimit(1)
                    }
                    .disabled(client.phase != .connected)
                }
            } header: {
                Text("Eklenemeyen görseller").textCase(nil)
            } footer: {
                Text("Gönderdiğin sekme kapanmış. Dokunup başka bir sekme seç ya da görseli sil.")
            }
            .listRowBackground(Surface.raised)
        }
    }

    private var filters: some View {
        let sessions = client.snapshot.projects.flatMap(\.sessions)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterButton("Tümü", nil, sessions.count)
                filterButton("Bekleyen", .waiting, sessions.filter { $0.isRunning && $0.status == .waiting }.count)
                filterButton("Çalışan", .working, sessions.filter { $0.isRunning && $0.status == .working }.count)
                filterButton("Biten", .done, sessions.filter { $0.isRunning && $0.status == .done }.count)
            }
        }
    }

    private func filterButton(_ title: LocalizedStringKey, _ status: RemoteSession.Status?, _ count: Int) -> some View {
        let active = status == filter
        return Button { filter = active ? nil : status } label: {
            HStack(spacing: 4) {
                Text(title)
                Text("\(count)").monospacedDigit()
                    .foregroundStyle(active ? Surface.terminal : status == .waiting && count > 0 ? Surface.waiting : Surface.muted)
            }
            .font(.footnote.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 8)
            .foregroundStyle(active ? Surface.terminal : Color.primary)
            .background(active ? Surface.accent : Surface.raised, in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder
    private var connectionSection: some View {
        switch client.phase {
        case .connected:
            EmptyView()
        case .idle, .connecting, .failed:
            if client.tailnet.isEnabled, !client.tailnet.isRunning {
                Section {
                    Label(TailnetView.summary(client.tailnet), image: .kpNetwork).foregroundStyle(Surface.muted)
                    Button("Tailscale ayarlarını aç") { showsTailnet = true }
                } footer: {
                    Text("Mac'e, Kokpit'in içindeki Tailscale ağa katılınca bağlanılır.")
                }
            } else if let problem = client.problem {
                Section {
                    Label(problem.title, systemImage: problem.symbol).foregroundStyle(Surface.waiting)
                    Text(problem.advice).font(.footnote).foregroundStyle(Surface.muted)
                    Button("Şimdi yeniden dene") { client.connect() }
                    if problem == .keyMismatch {
                        Button("Eşleştirmeyi kaldır ve yeniden eşleş", role: .destructive) { confirmsUnpair = true }
                    }
                } footer: {
                    Text("Kendiliğinden yeniden denenir; sorun geçince bağlantı kurulur.")
                }
            } else {
                Section { Label("Mac'e bağlanılıyor…", systemImage: "antenna.radiowaves.left.and.right").foregroundStyle(Surface.muted) }
            }
        case .denied(let reason):
            Section {
                Label(reason, systemImage: "lock.slash").foregroundStyle(.red)
                Button("Eşleştirmeyi kaldır ve yeniden eşleş", role: .destructive) { confirmsUnpair = true }
            }
        }
    }
}

struct SessionRow: View {
    let session: RemoteSession
    let account: RemoteAccount?
    /// Tur bitince geçilecek hesap.
    var pendingAccount: RemoteAccount?

    var body: some View {
        HStack(spacing: 12) {
            Glyph(session.isClaude ? "agent" : "terminal", 23)
                .foregroundStyle(session.statusColor)
                .frame(width: 38, height: 38)
                .background(session.statusColor.opacity(0.1), in: .rect(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 5) {
                Text(session.title).font(.body.weight(.medium)).lineLimit(2)
                Text(subtitle).font(.footnote).foregroundStyle(Surface.muted).lineLimit(2)
                if session.status != .idle || !session.isRunning {
                    Text(session.statusLabel).font(.caption.weight(.semibold)).foregroundStyle(session.statusColor)
                }
                if let pendingAccount {
                    Label("Tur bitince: \(pendingAccount.name)", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption).foregroundStyle(Surface.accountColor(pendingAccount.tint))
                }
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(session.title), \(session.isClaude ? "Claude" : "Terminal"), \(subtitle), \(session.statusLabel)")
        .accessibilityValue(pendingAccount.map { Text("Tur bitince: \($0.name)") } ?? Text(verbatim: ""))
    }

    private var subtitle: String {
        if session.isRunning && session.status == .waiting,
           let message = session.prompt?.text ?? session.waitingText, !message.isEmpty { return message }
        guard session.isClaude else { return "Terminal" }
        return [account?.name ?? "Claude", session.model.map(ModelName.label)].compactMap { $0 }.joined(separator: " · ")
    }
}

extension RemoteSession {
    var statusLabel: String {
        guard isRunning else { return String(localized: "Kapalı") }
        switch status {
        case .idle: return String(localized: "Hazır")
        case .working: return String(localized: "Çalışıyor")
        case .waiting: return String(localized: "Yanıt bekliyor")
        case .done: return String(localized: "Tamamlandı")
        }
    }

    var statusColor: Color {
        guard isRunning else { return .secondary }
        switch status {
        case .idle: return Surface.accent
        case .working: return Surface.working
        case .waiting: return Surface.waiting
        case .done: return Surface.done
        }
    }
}

private struct UsageView: View {
    let client: RemoteClient
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(client.snapshot.accounts.filter { !$0.limits.isEmpty }) { account in
                    Section {
                        ForEach(account.limits) { limit in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(limit.label)
                                    Spacer()
                                    Text("%\(limit.percent)").monospacedDigit().bold()
                                }
                                ProgressView(value: Double(max(0, min(limit.percent, 100))), total: 100)
                                    .tint(limit.percent >= 90 ? Surface.waiting : Surface.accent)
                                    .accessibilityHidden(true)
                                if let date = limit.resetsAt {
                                    Text("Yenilenme · \(date.formatted(.dateTime.day().month().hour().minute().locale(AppLanguage.locale)))")
                                        .font(.footnote).foregroundStyle(Surface.muted)
                                }
                            }.padding(.vertical, 6).accessibilityElement(children: .combine)
                        }
                    } header: {
                        Label(account.name, image: "kp-account").font(.headline).textCase(nil)
                            .foregroundStyle(Surface.accountColor(account.tint))
                    } footer: {
                        if let date = account.limitsFetchedAt {
                            Text("Mac’teki ölçüm · \(date.formatted(.dateTime.day().month().hour().minute().locale(AppLanguage.locale)))")
                        }
                    }
                    .listRowBackground(Surface.raised)
                }
            }
            .scrollContentBackground(.hidden).background(Surface.panel)
            .navigationTitle("Hesap limitleri").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Bitti") { dismiss() } }
        }
    }
}
