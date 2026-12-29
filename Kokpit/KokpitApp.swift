import SwiftUI

@main
struct KokpitApp: App {
    @AppStorage(LiveLimits.preference) private var liveUsageEnabled = false
    @AppStorage("settingsTab") private var settingsTab = SettingsTab.general.rawValue
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var services = AppServices()
    private var store: WorkspaceStore { services.store }
    private var shortcuts: Shortcuts { services.shortcuts }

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

    /// Seçili yerel proje yok ya da uzak bir projenin arkasında kalmış: komutlar görünmeyen projeyi değiştirmesin.
    private var hidesLocalProject: Bool { store.selectedProject == nil || store.selectedRemote != nil }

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
            ContentView(store: store, browsers: services.browsers, usage: services.usage, turns: services.turns, sleep: services.sleep, performance: services.performance, devices: services.devices, files: services.files, macs: services.macs)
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
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .find))
                Button("Sonrakini Bul") { find(.next) }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .findNext))
                Button("Öncekini Bul") { find(.previous) }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .findPrevious))
                Button("Bul ve Değiştir…") { services.files.current?.active?.openFind(replacing: true) }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .findAndReplace))
                    .disabled(services.files.isEmpty)
                Button("Projede Ara…") {
                    guard let project = store.selectedProject else { return }
                    let model = services.files.current ?? services.files.model(for: project, store: store)
                    if model.projectID == project.id, services.files.current == nil { store.openSideTab(.files, for: project.id) }
                    model.beginSearch()
                }
                .keyboardShortcut(shortcuts.keyboardShortcut(for: .searchProject))
                .disabled(hidesLocalProject)
                Button("Satıra Git…") { store.quickOpenQuery = ":" }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .goToLine))
                    .disabled(services.files.isEmpty || store.selectedRemote != nil)
                Button("Yorum Satırı Yap ya da Kaldır") { services.files.focused?.active?.editor?.toggleComment() }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .toggleComment))
                    .disabled(services.files.isEmpty)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Kaydet") { services.files.current?.active?.save() }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .save))
                    .disabled(services.files.isEmpty)
            }
            CommandGroup(after: .toolbar) {
                Button("Tarayıcı") { store.toggleSideTab(.browser) }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .toggleBrowser))
                    .disabled(hidesLocalProject)
                Button("Değişiklikler") {
                    // Uzak projenin kendi Değişiklikler paneli var.
                    if let link = store.selectedRemote { store.toggleRemoteChanges(link.id) } else { store.toggleSideTab(.changes) }
                }
                .keyboardShortcut(shortcuts.keyboardShortcut(for: .toggleChanges))
                .disabled(store.selectedRemote.map { services.macs.connection(for: $0.host)?.supportsChanges != true } ?? (store.selectedProject == nil))
                Group {
                    Button("Dosyalar") { store.toggleSideTab(.files) }
                        .keyboardShortcut(shortcuts.keyboardShortcut(for: .toggleFiles))
                    Button("iOS Simülatörü") { store.toggleSideTab(.device(.ios)) }
                        .keyboardShortcut(shortcuts.keyboardShortcut(for: .toggleIOSSimulator))
                    Button("Android Emülatörü") { store.toggleSideTab(.device(.android)) }
                        .keyboardShortcut(shortcuts.keyboardShortcut(for: .toggleAndroidEmulator))
                    Button("Tasarım") { store.toggleSideTab(.design) }
                        .keyboardShortcut(shortcuts.keyboardShortcut(for: .toggleDesign))
                    Button("Oturumu Yan Panele Al ya da Geri Getir") { store.toggleSideSession() }
                        .keyboardShortcut(shortcuts.keyboardShortcut(for: .toggleSideSession))
                    Divider()
                    let side = store.selectedProject.map { store.side(of: $0) }
                    Button(side?.isShrunk == true ? "Yan Paneli Aç" : "Yan Paneli Küçült") { store.toggleSide() }
                        .keyboardShortcut(shortcuts.keyboardShortcut(for: .toggleSidePanel))
                    Button(store.selectedProject.map { store.isSideExpanded($0) } == true ? "Oturumu Göster" : "Yan Paneli Genişlet") { store.toggleSideExpanded() }
                        .keyboardShortcut(shortcuts.keyboardShortcut(for: .expandSidePanel))
                    Button("Yan Sekmeyi Yeni Pencereye Taşı") {
                        guard let project = store.selectedProject, let chip = sideContext.chips(of: project).first(where: { sideContext.isActive($0, in: project) }) else { return }
                        sideContext.detach(chip, in: project)
                    }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .detachSideTab))
                    Divider()
                    Button("Git Alanı") { store.toggleHistory() }
                        .keyboardShortcut(shortcuts.keyboardShortcut(for: .toggleGit))
                }
                .disabled(hidesLocalProject)
                Divider()
                Button("Yazıyı Büyüt") { store.preferences.fontSize += 1 }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .increaseFontSize))
                Button("Yazıyı Küçült") { store.preferences.fontSize -= 1 }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .decreaseFontSize))
                Divider()
                // Hesap sırası ⌘1…⌘9 ile eşleşir; seçili projenin yeni sekmeleri o hesapla açılır.
                ForEach(Array(store.accounts.prefix(9).enumerated()), id: \.element.id) { index, account in
                    Button("Hesap: \(account.name)") {
                        if let project = store.selectedProject { store.setAccount(account.id, for: project.id) }
                    }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .switchAccountByNumber, key: "\(index + 1)"))
                    .disabled(hidesLocalProject)
                }
            }
            CommandGroup(before: .appTermination) {
                // Başlangıçta kısayolu yok; Ayarlar › Kısayollar'dan verilir (VS Code'daki "Reload Window" gibi ⇧⌘P).
                Button("Kokpit'i Yeniden Başlat") { Relaunch.request() }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .relaunch))
            }
            CommandGroup(replacing: .help) { HelpMenuButton(shortcut: shortcuts.keyboardShortcut(for: .help)) }
            CommandGroup(replacing: .newItem) {
                Button("Yeni Claude Sekmesi") { services.macs.openSession(.claude) }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .newClaudeTab))
                    .disabled(store.selectedProject == nil && store.selectedRemote == nil)
                Button("Yeni Terminal Sekmesi") { services.macs.openSession(.shell) }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .newTerminalTab))
                    .disabled(store.selectedProject == nil && store.selectedRemote == nil)
                Button("Yeni Görev (Ayrı Worktree)…") { store.isNamingWorktree = true }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .newTask))
                    .disabled(hidesLocalProject)
                Button("Dosya Aç…") { store.quickOpenQuery = store.quickOpenQuery == nil ? "" : nil }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .openFile))
                    .disabled(store.selectedProject == nil || store.coversProject)
                Button("Komut Paleti") { store.isPaletteOpen.toggle() }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .commandPalette))
                Divider()
                Button("Proje Ekle…") { store.isPickingProject = true }
                    .keyboardShortcut(shortcuts.keyboardShortcut(for: .addProject))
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
                Tab("Uzaktan erişim", image: SettingsTab.phone.image, value: SettingsTab.phone.rawValue) { RemoteSettingsView(store: store, remote: services.remote, macs: services.macs) }
                Tab("Kısayollar", systemImage: SettingsTab.shortcuts.image, value: SettingsTab.shortcuts.rawValue) { ShortcutsSettingsView(shortcuts: shortcuts, hotkey: services.hotkey) }
                Tab("Eklentiler", systemImage: SettingsTab.extensions.image, value: SettingsTab.extensions.rawValue) { ExtensionsSettingsView(extensions: services.extensions) }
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
