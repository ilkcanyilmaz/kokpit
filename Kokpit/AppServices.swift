import AppKit
import OSLog

/// Uygulamanın tek kez kurulan parçaları: durum deposu, hook köprüsü, bildirimler.
@MainActor
final class AppServices {
    let store: WorkspaceStore
    let browsers = BrowserHub()
    let devices = DeviceHub()
    let files = FilesHub()
    let usage = UsageMonitor()
    let turns = TurnLog()
    let sleep = SleepLock()
    /// Komutların kısayolları (Ayarlar › Kısayollar ve `~/.config/kokpit/kokpit.json`).
    let shortcuts = Shortcuts.shared
    /// Kokpit'i her uygulamadan gösterip gizleyen kısayol.
    let hotkey = GlobalHotkey()
    /// `~/.config/kokpit/extensions` altındaki eklentiler; yalnızca açılanlar çalışır.
    let extensions = Extensions.shared
    let updater = Updater()
    let remote: RemoteAccess
    let performance: PerformanceMonitor
    /// Bu Mac'in bağlandığı başka Mac'lerdeki Kokpit'ler.
    let macs: RemoteMacs
    private var scrollbackTimer: Timer?
    private var termination: (any DispatchSourceSignal)?
    private let bridge: HookBridge?
    private var mcp: MCPServer?
    private var keyMonitor: Any?
    private let notifier = Notifier()
    private var observers: [any NSObjectProtocol] = []

    init() {
        let store = WorkspaceStore(fileURL: WorkspaceStore.defaultFileURL)
        self.store = store
        GitCenter.shared.isClaudeWorking = { [weak store] in store?.isClaudeWorking(in: $0) ?? false }
        GitCenter.shared.openWorktree = { [weak store] in store?.openWorktree($0) }
        sleep.start()
        performance = PerformanceMonitor(store: store, workspace: WorkspaceStore.defaultFileURL)
        performance.start()
        let turns = turns
        let directory = RuntimeDirectory.make(beside: WorkspaceStore.defaultFileURL)
        let shared = RuntimeDirectory.claimShared(beside: WorkspaceStore.defaultFileURL, fallback: directory)
        remote = RemoteAccess(store: store, usage: usage, workspace: WorkspaceStore.defaultFileURL, temporary: directory, sleepLock: sleep)
        let remote = remote
        macs = RemoteMacs(store: store, workspace: WorkspaceStore.defaultFileURL)
        do {
            let bridge = try HookBridge(directory: shared)
            bridge.onEvent = { event in
                store.apply(event)
                // Claude başlığı ilk iletiden kısa süre sonra yazar; tur bitince de güncellemiş olabilir.
                switch event.name {
                case .userPromptSubmit:
                    Self.refreshSummary(of: event.sessionID, in: store, after: .seconds(8))
                    // Tur başlamadan önceki dosyalar: "bu turda ne değişti" ve geri alma için.
                    if store.preferences.recordsClaudeTurns,
                       let project = store.project(containing: event.sessionID),
                       let session = project.sessions.first(where: { $0.id == event.sessionID }) {
                        let directory = store.gitDirectory(of: session, in: project)
                        Task { await turns.record(sessionID: event.sessionID, directory: directory) }
                    }
                case .sessionStart, .stop, .stopFailure: Self.refreshSummary(of: event.sessionID, in: store, after: .milliseconds(300))
                default: break
                }
            }
            store.hookContext = bridge.context
            self.bridge = bridge
        } catch {
            // Köprü kurulamazsa oturumlar yine çalışır; yalnızca durum rozetleri ve bildirimler olmaz.
            Logger(subsystem: "app.kokpit", category: "hooks").error("Hook köprüsü kurulamadı: \(error.localizedDescription, privacy: .public)")
            bridge = nil
        }

        store.onForget = { [weak self] id in
            self?.mcp?.revoke(id)
            turns.forget(id)
            remote.forget(id)
            self?.devices.forget(id)
        }
        // Claude'un dahili tarayıcıyı kullanabilmesi için yerel MCP sunucusu. Kurulamazsa tarayıcı yalnızca elle kullanılır.
        let browsers = browsers
        let devices = devices
        let files = files
        do {
            let server = try MCPServer(directory: shared, restoring: Set(store.claudeSessions.map(\.session.id))) { sessionID, accountID, name, arguments in
                guard let project = store.browserProject(for: sessionID, authorizedAccount: accountID) else {
                    return .failure("Tarayıcıya erişmek için proje ve Claude sekmesi aynı hesapta açık olmalı.")
                }
                if DeviceHub.toolNames.contains(name) {
                    return await devices.runTool(name, arguments: arguments, sessionID: sessionID, in: project.id, store: store)
                }
                if name == "show_file" {
                    let session = project.sessions.first { $0.id == sessionID }
                    return files.showFile(arguments, directory: session.map { store.directory(of: $0, in: project) } ?? project.path, in: project, store: store)
                }
                let tabs = browsers.tabs(for: project, store: store)
                // Yalnızca sayfa açılırken gösterilir; kullanıcının kapattığı panel her araç çağrısında geri gelmesin.
                if name == "navigate" { store.openSideTab(.browser, for: project.id) }
                tabs.allowsScripts = store.preferences.claudeRunsPageScripts
                let session = project.sessions.first { $0.id == sessionID }
                tabs.uploadRoots = Set([project.path] + [session.map { store.directory(of: $0, in: project) }].compactMap(\.self) + store.preferences.uploadFolders)
                    .map { URL(filePath: $0) }
                tabs.askUpload = { file, site in
                    let answer = await UploadPermission.ask(file, site: site), folder = file.deletingLastPathComponent().path
                    if answer == .folder, !store.preferences.uploadFolders.contains(folder) { store.preferences.uploadFolders.append(folder) }
                    return answer
                }
                return await tabs.runTool(name, arguments: arguments)
            }
            mcp = server
            store.mcpConfigPath = { [weak server, weak store] sessionID in
                guard let session = store?.project(containing: sessionID)?.sessions.first(where: { $0.id == sessionID }),
                      session.kind == .claude, let owner = session.accountID else { return nil }
                return server?.writeConfig(for: sessionID, account: owner)
            }
        } catch {
            Logger(subsystem: "app.kokpit", category: "mcp").error("MCP sunucusu kurulamadı: \(error.localizedDescription, privacy: .public)")
        }

        // ⌘W pencereyi değil, odağın bulunduğu sekmeyi kapatır. Ana pencerede hiçbir durumda sisteme bırakılmaz: pencere
        // kapanırsa uygulama ve bütün oturumlar da kapanır.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "w", let window = event.window else { return event }
            // Odak Dosyalar panelindeyse açık dosya kapanır; ayrı pencerede de.
            if window.attachedSheet == nil, store.quickOpenQuery == nil, !store.isPaletteOpen, let model = files.focused, let document = model.active {
                model.requestClose(document)
                return nil
            }
            guard window.identifier?.rawValue.hasPrefix("main") == true, window.attachedSheet == nil else { return event }
            if store.isPaletteOpen {
                store.isPaletteOpen = false
                return nil
            }
            if store.quickOpenQuery != nil {
                store.quickOpenQuery = nil
                store.returnFocus()
                return nil
            }
            guard !store.coversProject, let project = store.selectedProject else { return nil }
            let focus = window.firstResponder as? NSView
            if store.visibleSideTab(of: project) == .browser, let page = browsers.existing(for: project.id)?.panelPage, focus?.isDescendant(of: page.webView) == true {
                SideContext(store: store, browsers: browsers, turns: turns, devices: devices, files: files).close(.page(page), in: project)
                return nil
            }
            // Yan panelde de bir oturum açıksa odak hangi terminaldeyse o kapanır.
            let focused = [store.sideSession, store.activeSession].compactMap(\.self).first { session in
                TerminalPane.views[session.id].map { focus?.isDescendant(of: $0) == true } ?? false
            }
            if let session = focused ?? store.activeSession { store.requestClose(session.id) }
            return nil
        }

        // Pencerenin kırmızı düğmesi uygulamayı kapatır; Claude çalışıyorsa önce sorulur.
        AppDelegate.store = store

        for entry in store.claudeSessions { Self.refreshSummary(of: entry.session.id, in: store, after: .zero) }

        // Geliştirme yardımı: `-overview`, `-palette`, `-browser`, `-changes`, `-files` ilgili görünümü açık başlatır.
        if ProcessInfo.processInfo.arguments.contains("-overview") { store.showsOverview = true }
        if ProcessInfo.processInfo.arguments.contains("-palette") { store.isPaletteOpen = true }
        // `-command "/effort low"` etkin sekmeye, açılıştan kısa süre sonra bir komut gönderir.
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-command"), ProcessInfo.processInfo.arguments.indices.contains(index + 1) {
            let command = ProcessInfo.processInfo.arguments[index + 1]
            Task {
                try? await Task.sleep(for: .seconds(10))
                guard let session = store.activeSession else { return }
                if command.hasPrefix("/model ") { store.setModel(String(command.dropFirst(7)), for: session.id) }
                if command.hasPrefix("/effort ") { store.setEffort(String(command.dropFirst(8)), for: session.id) }
            }
        }
        if let project = store.selectedProject {
            if ProcessInfo.processInfo.arguments.contains("-browser") { store.openSideTab(.browser, for: project.id) }
            if ProcessInfo.processInfo.arguments.contains("-changes") { store.openSideTab(.changes, for: project.id) }
            // `-files "yol:satır"` Dosyalar panelini, yol verildiyse o dosyayla açar.
            if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-files") {
                store.openSideTab(.files, for: project.id)
                if ProcessInfo.processInfo.arguments.indices.contains(index + 1), let link = FileLink.resolve(ProcessInfo.processInfo.arguments[index + 1], directory: project.path) {
                    files.open(link.path, line: link.line, in: project, store: store)
                }
            }
        }

        remote.apply()
        macs.apply()
        hotkey.onPress = { WindowVisibility.toggle() }
        let shortcuts = shortcuts
        let hotkey = hotkey
        shortcuts.migrateRelaunch(from: store)
        shortcuts.onChange = { hotkey.apply(shortcuts.isRecording ? nil : shortcuts.combo(for: .showHideKokpit)) }
        shortcuts.onChange?()
        let notifier = notifier
        notifier.onOpen = { id in
            NSApp.activate()
            store.reveal(id)
        }
        store.onSeen = { notifier.clear($0) }
        store.onAttention = { project, session, status in
            let title = "\(project.name) · \(store.title(for: session))"
            switch status {
            case .waiting(let message):
                if store.preferences.notifyWhenWaiting { notifier.post(title: title, body: message ?? String(localized: "Yanıtını bekliyor."), sessionID: session.id) }
            case .done:
                if store.preferences.notifyWhenDone { notifier.post(title: title, body: String(localized: "Claude bitirdi."), sessionID: session.id) }
            case .idle, .working: break
            }
        }

        // Terminal çıktısı: uygulama arka plana geçerken, kapanırken ve arada bir kaydedilir.
        let saveScrollback: @MainActor () -> Void = {
            guard store.preferences.keepScrollback else { return }
            for id in store.shellSessionIDs {
                if let text = TerminalPane.text(of: id) { Scrollback.save(text, for: id) }
            }
        }
        scrollbackTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { _ in
            MainActor.assumeIsolated { if !NSApp.isActive { saveScrollback() } }
        }
        let extensions = extensions
        extensions.onNotify = { [notifier] manifest, title, body in
            notifier.post(title: title, body: body, identifier: "extension-\(manifest.id)-\(UUID().uuidString)")
        }
        extensions.activate()
        let shutdown: @MainActor () -> Void = { [weak self] in
            remote.stop()
            self?.mcp?.stop()
            devices.shutdown()
            files.flushDrafts()
            saveScrollback()
            // En sonda: çıkmayan eklenti üç saniyeye kadar bekletir, kullanıcının yazdıkları o sırada kaydedilmiş olur.
            extensions.stopAll()
        }
        // `kill` ile kapatılınca da çıktı kaydedilir; sonra uygulama olağan yoldan kapanır.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated {
                shutdown()
                exit(0)
            }
        }
        source.resume()
        termination = source

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                shutdown()
                Relaunch.launchHelperIfRequested()
            }
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                store.isAppActive = true
                // Kısayol dosyası elle düzenlenmiş, eklenti kurulmuş olabilir.
                shortcuts.reload()
                extensions.reload()
            }
        })
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                store.isAppActive = false
                files.flushDrafts()
                saveScrollback()
            }
        })
    }

    /// Sekmenin adını konuşma kaydındaki başlıktan günceller. Başlık bulunamazsa eldeki ad korunur.
    private static func refreshSummary(of sessionID: Session.ID, in store: WorkspaceStore, after delay: Duration) {
        Task {
            try? await Task.sleep(for: delay)
            guard let entry = store.claudeSessions.first(where: { $0.session.id == sessionID }) else { return }
            let conversation = store.conversationID(of: entry.session)
            let home = FileManager.default.homeDirectoryForCurrentUser
            let title = await Task.detached(priority: .utility) {
                HistoryReader.displayTitle(of: HistoryReader.directory(projectPath: entry.directory, configDir: entry.configDir, home: home)
                    .appending(path: "\(conversation).jsonl"))
            }.value
            // Okuma sürerken sekme başka konuşmaya geçtiyse sonuç atılır.
            guard let title, let current = store.claudeSessions.first(where: { $0.session.id == sessionID }),
                  store.conversationID(of: current.session) == conversation else { return }
            store.setSummary(title, for: sessionID)
        }
    }
}

/// Uygulamadan çıkılırken çalışan oturumları sorar. `kill` ile kapatma bu yoldan geçmez.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var store: WorkspaceStore?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let message = Self.store?.quitWarning else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = Relaunch.isRequested ? String(localized: "Kokpit yeniden başlatılsın mı?") : String(localized: "Kokpit'ten çıkılsın mı?")
        alert.informativeText = message
        alert.addButton(withTitle: Relaunch.isRequested ? String(localized: "Yeniden Başlat") : String(localized: "Çık"))
        alert.addButton(withTitle: String(localized: "Vazgeç"))
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }
}
