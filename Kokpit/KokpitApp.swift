import SwiftUI

@main
struct KokpitApp: App {
    @AppStorage(LiveLimits.preference) private var liveUsageEnabled = false
    @AppStorage("settingsTab") private var settingsTab = SettingsTab.general.rawValue
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var services = AppServices()
    private var store: WorkspaceStore { services.store }

    private var sideContext: SideContext {
        SideContext(store: store, browsers: services.browsers, turns: services.turns, devices: services.devices, files: services.files)
    }

    private var colorScheme: ColorScheme? {
        switch store.preferences.appearance {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// Etkin terminalin kendi arama çubuğunu açar; eylem ilk yanıtlayıcıya gider.
    private func find(_ action: NSFindPanelAction) {
        // Odak Dosyalar panelindeyse (arama alanı dahil) açık dosyada aranır.
        if let document = services.files.focused?.active, document.phase == .text {
            switch action {
            case .next: document.findNext()
            case .previous: document.findNext(-1)
            default: document.openFind()
            }
            return
        }
        let item = NSMenuItem()
        item.tag = Int(action.rawValue)
        NSApp.sendAction(#selector(NSTextView.performFindPanelAction(_:)), to: nil, from: item)
    }

    var body: some Scene {
        Window("Kokpit", id: "main") {
            ContentView(store: store, browsers: services.browsers, usage: services.usage, turns: services.turns, sleep: services.sleep, performance: services.performance, devices: services.devices, files: services.files)
                .environment(\.locale, AppLanguage.locale)
                .frame(minWidth: 760, minHeight: 440)
                .modifier(HelpLauncher())
                .onChange(of: liveUsageEnabled, initial: true) { _, live in
                    services.usage.start(store: store, live: live)
                }
                .background(QuitOnClose())
                .tint(Surface.accent)
                .preferredColorScheme(colorScheme)
                .onChange(of: store.waitingCount, initial: true) { _, count in
                    NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
                }
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .appInfo) {
                // Yalnızca imzalı sürümde; kaynaktan derlenen uygulama Git ile güncellenir.
                if services.updater.isAvailable {
                    Button("Güncellemeleri Denetle…") { services.updater.checkForUpdates() }
                        .disabled(!services.updater.canCheck)
                }
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Bul…") { find(.showFindPanel) }
                    .keyboardShortcut("f")
                Button("Sonrakini Bul") { find(.next) }
                    .keyboardShortcut("g")
                Button("Öncekini Bul") { find(.previous) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                Button("Bul ve Değiştir…") { services.files.current?.active?.openFind(replacing: true) }
                    .keyboardShortcut("f", modifiers: [.command, .option])
                    .disabled(services.files.isEmpty)
                Button("Projede Ara…") {
                    guard let project = store.selectedProject else { return }
                    let model = services.files.current ?? services.files.model(for: project, store: store)
                    if model.projectID == project.id, services.files.current == nil { store.openSideTab(.files, for: project.id) }
                    model.beginSearch()
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(store.selectedProject == nil)
                Button("Satıra Git…") { store.quickOpenQuery = ":" }
                    .keyboardShortcut("l")
                    .disabled(services.files.isEmpty)
                Button("Yorum Satırı Yap ya da Kaldır") { services.files.focused?.active?.editor?.toggleComment() }
                    .keyboardShortcut("/")
                    .disabled(services.files.isEmpty)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Kaydet") { services.files.current?.active?.save() }
                    .keyboardShortcut("s")
                    .disabled(services.files.isEmpty)
            }
            CommandGroup(after: .toolbar) {
                Group {
                    Button("Tarayıcı") { store.toggleSideTab(.browser) }
                        .keyboardShortcut("b")
                    Button("Değişiklikler") { store.toggleSideTab(.changes) }
                        .keyboardShortcut("d")
                    Button("Dosyalar") { store.toggleSideTab(.files) }
                        .keyboardShortcut("e")
                    Button("iOS Simülatörü") { store.toggleSideTab(.device(.ios)) }
                        .keyboardShortcut("i", modifiers: [.command, .shift])
                    Button("Android Emülatörü") { store.toggleSideTab(.device(.android)) }
                        .keyboardShortcut("a", modifiers: [.command, .shift])
                    Button("Tasarım") { store.toggleSideTab(.design) }
                        .keyboardShortcut("e", modifiers: [.command, .shift])
                    Button("Oturumu Yan Panele Al ya da Geri Getir") { store.toggleSideSession() }
                        .keyboardShortcut("\\")
                    Divider()
                    let side = store.selectedProject.map { store.side(of: $0) }
                    Button(side?.isShrunk == true ? "Yan Paneli Aç" : "Yan Paneli Küçült") { store.toggleSide() }
                        .keyboardShortcut("b", modifiers: [.command, .option])
                    Button(store.selectedProject.map { store.isSideExpanded($0) } == true ? "Oturumu Göster" : "Yan Paneli Genişlet") { store.toggleSideExpanded() }
                        .keyboardShortcut(.return, modifiers: [.command, .shift])
                    Button("Yan Sekmeyi Yeni Pencereye Taşı") {
                        guard let project = store.selectedProject, let chip = sideContext.chips(of: project).first(where: { sideContext.isActive($0, in: project) }) else { return }
                        sideContext.detach(chip, in: project)
                    }
                    .keyboardShortcut("o", modifiers: [.command, .option])
                    Divider()
                    Button("Git Alanı") { store.toggleHistory() }
                        .keyboardShortcut("y")
                }
                .disabled(store.selectedProject == nil)
                Divider()
                Button("Yazıyı Büyüt") { store.preferences.fontSize += 1 }
                    .keyboardShortcut("+")
                Button("Yazıyı Küçült") { store.preferences.fontSize -= 1 }
                    .keyboardShortcut("-")
                Divider()
                // Hesap sırası ⌘1…⌘9 ile eşleşir; seçili projenin yeni sekmeleri o hesapla açılır.
                ForEach(Array(store.accounts.prefix(9).enumerated()), id: \.element.id) { index, account in
                    Button("Hesap: \(account.name)") {
                        if let project = store.selectedProject { store.setAccount(account.id, for: project.id) }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                    .disabled(store.selectedProject == nil)
                }
            }
            CommandGroup(before: .appTermination) {
                // VS Code'daki "Reload Window" ile aynı kısayol; Ayarlar › Genel'den açılır.
                Button("Kokpit'i Yeniden Başlat") { Relaunch.request() }
                    .keyboardShortcut(store.preferences.relaunchShortcut ? KeyboardShortcut("p", modifiers: [.command, .shift]) : nil)
            }
            CommandGroup(replacing: .help) { HelpMenuButton() }
            CommandGroup(replacing: .newItem) {
                Button("Yeni Claude Sekmesi") { store.addSession(.claude) }
                    .keyboardShortcut("t")
                    .disabled(store.selectedProject == nil)
                Button("Yeni Terminal Sekmesi") { store.addSession(.shell) }
                    .keyboardShortcut("t", modifiers: [.command, .option])
                    .disabled(store.selectedProject == nil)
                Button("Yeni Görev (Ayrı Worktree)…") { store.isNamingWorktree = true }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                    .disabled(store.selectedProject == nil)
                Button("Dosya Aç…") { store.quickOpenQuery = store.quickOpenQuery == nil ? "" : nil }
                    .keyboardShortcut("p")
                    .disabled(store.selectedProject == nil || store.showsOverview)
                Button("Komut Paleti") { store.isPaletteOpen.toggle() }
                    .keyboardShortcut("k")
                Divider()
                Button("Proje Ekle…") { store.isPickingProject = true }
                    .keyboardShortcut("o")
            }
        }

        // Yan panelden ayrılan sekmeler. Uygulama kapanınca hepsi panele döner; bu yüzden pencereler geri yüklenmez.
        WindowGroup("Yan sekme", id: "side", for: WorkspaceStore.SideWindow.self) { $window in
            if let window {
                SideWindowView(context: sideContext, window: window)
                    .environment(\.locale, AppLanguage.locale)
                    .frame(minWidth: 360, minHeight: 320)
                    .tint(Surface.accent)
                    .preferredColorScheme(colorScheme)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 640, height: 780)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        Window("Kokpit Yardımı", id: "help") {
            HelpView()
                .environment(\.locale, AppLanguage.locale)
                .tint(Surface.accent)
                .preferredColorScheme(colorScheme)
        }
        .defaultSize(width: 920, height: 640)

        Settings {
            TabView(selection: $settingsTab) {
                Tab("Genel", image: SettingsTab.general.image, value: SettingsTab.general.rawValue) { GeneralSettingsView(store: store, updater: services.updater) }
                Tab("Yan panel", systemImage: SettingsTab.side.image, value: SettingsTab.side.rawValue) { SidePanelSettingsView(store: store) }
                Tab("Hesaplar", image: SettingsTab.accounts.image, value: SettingsTab.accounts.rawValue) { AccountsSettingsView(store: store) }
                Tab("İstemler", image: SettingsTab.prompts.image, value: SettingsTab.prompts.rawValue) { PromptsSettingsView(store: store) }
                Tab("Tarayıcı", image: SettingsTab.browser.image, value: SettingsTab.browser.rawValue) { BrowserSettingsView(store: store) }
                Tab("Telefon", image: SettingsTab.phone.image, value: SettingsTab.phone.rawValue) { RemoteSettingsView(store: store, remote: services.remote) }
            }
            .environment(\.locale, AppLanguage.locale)
            .tint(Surface.accent)
            .preferredColorScheme(colorScheme)
        }

        MenuBarExtra(isInserted: Binding { store.preferences.showsMenuBarIcon } set: { store.preferences.showsMenuBarIcon = $0 }) {
            MenuBarContent(store: store, usage: services.usage, sleep: services.sleep)
                .environment(\.locale, AppLanguage.locale)
        } label: {
            // Bekleyen oturum varsa sayısı simgenin yanında görünür.
            let waiting = store.waitingCount
            Image(waiting > 0 ? "kp-waiting" : "kp-cockpit")
            if waiting > 0 { Text("\(waiting)") }
        }
    }
}

/// Menü çubuğu simgesinin menüsü: bekleyen ve çalışan oturumlar, hesap limitleri.
private struct MenuBarContent: View {
    let store: WorkspaceStore
    let usage: UsageMonitor
    let sleep: SleepLock
    @Environment(\.openWindow) private var openWindow

    private func show(_ sessionID: Session.ID?) {
        openWindow(id: "main")
        NSApp.activate()
        if let sessionID { store.reveal(sessionID) }
    }

    var body: some View {
        let entries = store.statusEntries
        let waiting = entries.filter { if case .waiting = $0.status { true } else { false } }
        let working = entries.filter { $0.status == .working }
        if waiting.isEmpty && working.isEmpty {
            Text("Çalışan ya da bekleyen oturum yok")
        }
        if !waiting.isEmpty {
            Section("Seni bekliyor") {
                ForEach(waiting) { entry in
                    Button("\(entry.project.name) · \(store.title(for: entry.session))", systemImage: "exclamationmark.circle") { show(entry.session.id) }
                }
            }
        }
        if !working.isEmpty {
            Section("Çalışıyor") {
                ForEach(working) { entry in
                    Button("\(entry.project.name) · \(store.title(for: entry.session))", systemImage: "circle.dotted") { show(entry.session.id) }
                }
            }
        }
        Section("Yerel limit ölçümleri") {
            ForEach(store.accounts) { account in
                if let limit = usage.limits[account.id] {
                    let now = usage.refreshedAt
                    let parts = limit.all.compactMap { item -> String? in
                        guard let window = item.window, window.isCurrent(at: now) else { return nil }
                        return String(localized: "\(item.label) %\(window.percent)")
                    }
                    let stamp = limit.fetchedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: AppLanguage.locale))
                    Text("\(account.name) · " + (parts.isEmpty ? String(localized: "sıfırlandı") : parts.joined(separator: " · ")) + " (\(stamp))")
                } else {
                    Text("\(account.name) · ölçüm yok")
                }
            }
        }
        Section("Uyku kilidi (⌃⌥⌘U)") {
            Toggle("Mac'i hiç uyutma", isOn: Binding { sleep.isOn == true } set: { on in Task { await sleep.set(on) } })
                .disabled(sleep.isChanging || sleep.isOn == nil)
            if let failure = sleep.failure { Text(failure) }
        }
        Divider()
        Button("Kokpit'i Göster") { show(nil) }
        Button("Kokpit'ten Çık") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
