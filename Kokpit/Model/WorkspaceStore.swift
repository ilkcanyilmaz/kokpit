import Foundation
import Observation
import OSLog

@MainActor
@Observable
final class WorkspaceStore {
    /// Ekranda terminali tutulan oturum. Süreç yeniden başlatılınca `generation` artar ve görünüm yeniden kurulur.
    struct LiveSession: Identifiable {
        let project: Project
        let session: Session
        let generation: Int
        var id: String { "\(session.id.uuidString)-\(generation)" }
    }

    enum Exit: Equatable {
        case code(Int32)
        case unknown
        case failedToStart
    }

    private(set) var state = WorkspaceState()
    /// Süreci başlatılmış oturumlar. Geri yüklenen sekmeler ilk seçildiklerinde başlar.
    private(set) var started: Set<Session.ID> = []
    private(set) var exits: [Session.ID: Exit] = [:]
    private(set) var liveTitles: [Session.ID: String] = [:]
    private var generations: [Session.ID: Int] = [:]
    var isPickingProject = false
    /// Genel bakış açıkken hiçbir sekme "ekranda" sayılmaz.
    var showsOverview = false
    var isNamingWorktree = false
    /// Kullanıcıya gösterilecek hata; her zaman ne yapabileceğini de söyler.
    var errorMessage: String?
    /// Çalışırken kapatılmak istenen Claude sekmesi; onay bekler.
    var sessionPendingClose: Session.ID?
    /// Claude sekmesine verilecek tarayıcı MCP ayar dosyasını üretir. Testlerde `nil`.
    var mcpConfigPath: ((Session.ID) -> String?)?
    var isPaletteOpen = false { didSet { if !isPaletteOpen { focusToken += 1 } } }
    /// Artınca etkin terminal klavye odağını geri alır.
    private(set) var focusToken = 0
    /// Etkin sekmeye yazılmayı bekleyen metin (kayıtlı istem). Terminal yazınca temizler.
    private(set) var inputRequests: [Session.ID: InputRequest] = [:]
    private(set) var choices: [Session.ID: SessionChoice] = [:]
    /// Claude Code'un gerçekten açıldığını (SessionStart) bildirdiği sekmeler. Güven sorusu gibi bir açılış ekranında
    /// bekleyen ya da Claude'u kapanıp kabuğa düşmüş bir sekme burada yer almaz.
    private(set) var ready: Set<Session.ID> = []
    /// Yeni açılan Claude sekmesine başlangıçta verilecek istem; Claude açılınca silinir, saklanmaz.
    private(set) var initialPrompts: [Session.ID: String] = [:]
    /// Hesap değiştirilerek açılan sekmenin giriş satırına yazılacak taslak; Claude açılınca yazılır, Return gönderilmez.
    private(set) var drafts: [Session.ID: String] = [:]
    /// Claude açıldıktan sonra taslağın yazılması için beklenen süre: giriş satırı SessionStart'tan hemen sonra hazır olmayabilir.
    var draftDelay = Duration.seconds(1.5)
    /// Sekme kapanınca çağrılır (tur kayıtlarını silmek için).
    var onForget: ((Session.ID) -> Void)?

    private(set) var statuses: [Session.ID: SessionStatus] = [:]
    /// Claude sekmelerine verilen hook bağlamı. Testlerde ve köprü kurulamadığında `nil`.
    var hookContext: HookContext?
    /// Uygulama öndeyken etkin sekmedeki değişiklik bildirim üretmez.
    var isAppActive = true { didSet { if isAppActive { markSeenIfFrontmost() } } }
    /// Ekranda olmayan bir oturum dikkat istediğinde çağrılır.
    var onAttention: ((Project, Session, SessionStatus) -> Void)?
    var onSeen: ((Session.ID) -> Void)?

    private let fileURL: URL
    /// Okunamayan çalışma alanının yedeği alınamadıysa `false`: dosyanın üzerine yazılmaz.
    private var canSave = true
    private let log = Logger(subsystem: "app.kokpit", category: "workspace")

    init(fileURL: URL) {
        self.fileURL = fileURL
        if FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) {
            do {
                state = try JSONDecoder().decode(WorkspaceState.self, from: Data(contentsOf: fileURL))
            } catch {
                log.error("Çalışma alanı okunamadı: \(error.localizedDescription, privacy: .public)")
                // İlk kayıt dosyanın üzerine yazar; projeler ve sekmeler kaybolmasın diye önce yedeği alınır.
                let backup = fileURL.deletingLastPathComponent()
                    .appending(path: "workspace.okunamadi-\(Int(Date().timeIntervalSince1970)).json")
                let copied = (try? FileManager.default.copyItem(at: fileURL, to: backup)) != nil
                canSave = copied
                errorMessage = copied
                    ? "Projeler ve sekmeler okunamadı; boş bir çalışma alanı açıldı. Eski dosya duruyor:\n\(backup.path(percentEncoded: false).abbreviatingHome)"
                    : "Projeler ve sekmeler okunamadı ve dosyanın yedeği alınamadı. Üzerine yazmamak için bu oturumda değişiklikler kaydedilmeyecek:\n\(fileURL.path(percentEncoded: false).abbreviatingHome)"
            }
        }
        if state.selectedProjectID == nil { state.selectedProjectID = state.projects.first?.id }
        if !state.accounts.contains(where: \.isDefault) {
            state.accounts.insert(Account(name: "Varsayılan"), at: 0)
        }
        // Açılışta bütün sekmeler kaldığı yerden başlar: Claude sekmeleri konuşmalarına döner, terminaller klasörlerinde açılır.
        started = Set(state.projects.flatMap { $0.sessions.map(\.id) })
    }

    /// Geliştirme ve deneme için `KOKPIT_WORKSPACE` ile başka bir durum dosyası verilebilir.
    static var defaultFileURL: URL {
        if let override = ProcessInfo.processInfo.environment["KOKPIT_WORKSPACE"], override.hasPrefix("/") {
            return URL(filePath: override)
        }
        // Testler uygulamanın içinde koşar; gerçek çalışma alanını açıp sekmelerini ikinci kez başlatmasınlar.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil {
            return FileManager.default.temporaryDirectory.appending(path: "kokpit-testler-\(ProcessInfo.processInfo.processIdentifier)/workspace.json")
        }
        return URL.applicationSupportDirectory.appending(path: "Kokpit/workspace.json")
    }

    // MARK: Okuma

    var projects: [Project] { state.projects }
    var selectedProjectID: Project.ID? { state.selectedProjectID }
    var selectedProject: Project? { state.projects.first { $0.id == state.selectedProjectID } }

    var activeSession: Session? {
        guard let project = selectedProject else { return nil }
        return project.sessions.first { $0.id == project.selectedSessionID }
    }

    var liveSessions: [LiveSession] {
        state.projects.flatMap { project in
            project.sessions.filter { started.contains($0.id) }.map {
                LiveSession(project: project, session: $0, generation: generations[$0.id, default: 0])
            }
        }
    }

    func title(for session: Session) -> String {
        // Claude sekmesinde konuşmanın özeti, terminalin kendi başlığından ("Claude Code") daha çok şey söyler.
        // Eski kayıtlarda Claude Code'un dallanma adı ("Branched session (Branch 2)") kalmış olabilir.
        if session.kind == .claude, let summary = session.summary.flatMap(HistoryReader.cleanTitle) { return summary }
        if let live = liveTitles[session.id].flatMap(HistoryReader.cleanTitle) { return live }
        return session.defaultTitle
    }

    // MARK: Tercihler ve paneller

    var preferences: Preferences {
        get { state.preferences }
        set {
            var value = newValue
            value.fontSize = min(max(newValue.fontSize, 9), 28)
            value.switchThreshold = min(max(newValue.switchThreshold, 50), 100)
            // Aynı değer yeniden yazılmaz: yazmak gözlemcileri uyandırır ve sahneyi baştan çizdirir.
            guard value != state.preferences else { return }
            state.preferences = value
            save()
        }
    }

    func setSidePanel(_ panel: SidePanel?, for projectID: Project.ID) {
        guard let index = state.projects.firstIndex(where: { $0.id == projectID }), state.projects[index].sidePanel != panel else { return }
        state.projects[index].sidePanel = panel
        save()
    }

    /// Aynı panel açıksa kapatır, değilse onu açar.
    func togglePanel(_ panel: SidePanel) {
        guard let project = selectedProject else { return }
        setSidePanel(project.sidePanel == panel ? nil : panel, for: project.id)
    }

    /// Seçili projede Git geçmişi panelini açar ya da kapatır.
    func toggleHistory() {
        guard let project = selectedProject, let index = state.projects.firstIndex(where: { $0.id == project.id }) else { return }
        state.projects[index].showsHistory = project.showsHistory == true ? nil : true
        save()
    }

    func setBrowserURL(_ url: String, for projectID: Project.ID) {
        guard let index = state.projects.firstIndex(where: { $0.id == projectID }), state.projects[index].browserURL != url else { return }
        state.projects[index].browserURL = url
        save()
    }

    /// Tarayıcının açık sekmelerini ve seçili olanı hatırlar.
    func setBrowserTabs(_ urls: [String], selected: String?, for projectID: Project.ID) {
        guard let index = state.projects.firstIndex(where: { $0.id == projectID }) else { return }
        let stored: [String]? = urls.isEmpty ? nil : urls
        guard state.projects[index].browserTabURLs != stored || state.projects[index].browserURL != selected else { return }
        state.projects[index].browserTabURLs = stored
        state.projects[index].browserURL = selected
        save()
    }

    /// Sekmenin çalıştığı klasör: worktree'si varsa o, yoksa proje klasörü.
    func directory(of session: Session, in project: Project) -> String {
        session.worktreePath ?? project.path
    }

    func project(containing sessionID: Session.ID) -> Project? {
        state.projects.first { $0.sessions.contains { $0.id == sessionID } }
    }

    // MARK: Yan yana görünüm

    /// Seçili projede etkin sekmenin yanında gösterilen sekme.
    var splitSession: Session? {
        guard let project = selectedProject, let id = project.splitSessionID, id != project.selectedSessionID else { return nil }
        return project.sessions.first { $0.id == id }
    }

    /// Yan yana görünümü kapatır; kapalıysa etkin sekmeden sonraki sekmeyi yana alır.
    func toggleSplit() {
        guard let index = state.projects.firstIndex(where: { $0.id == state.selectedProjectID }) else { return }
        let project = state.projects[index]
        if splitSession != nil {
            state.projects[index].splitSessionID = nil
        } else if let position = project.sessions.firstIndex(where: { $0.id == project.selectedSessionID }), project.sessions.count > 1 {
            let other = project.sessions[(position + 1) % project.sessions.count]
            state.projects[index].splitSessionID = other.id
            started.insert(other.id)
        }
        markSeenIfFrontmost()
        save()
    }

    /// Verilen sekmeyi etkin sekmenin yanında gösterir. Etkin sekmenin kendisi yana alınamaz.
    func showInSplit(_ sessionID: Session.ID) {
        guard let index = state.projects.firstIndex(where: { $0.sessions.contains { $0.id == sessionID } }),
              state.projects[index].selectedSessionID != sessionID else { return }
        state.projects[index].splitSessionID = sessionID
        started.insert(sessionID)
        markSeenIfFrontmost()
        save()
    }

    /// Çalışan ya da yanıt bekleyen Claude sekmesi ve worktree'li sekme onaysız kapanmaz.
    func requestClose(_ sessionID: Session.ID) {
        if closeWarning(for: sessionID) == nil { closeSession(sessionID) } else { sessionPendingClose = sessionID }
    }

    /// Sekmeyi kapatmadan önce kullanıcıya söylenmesi gereken şey; yoksa `nil`.
    func closeWarning(for sessionID: Session.ID) -> String? {
        guard let session = project(containing: sessionID)?.sessions.first(where: { $0.id == sessionID }) else { return nil }
        var parts: [String] = []
        switch status(of: sessionID) {
        case .working: parts.append("Claude bu sekmede hâlâ çalışıyor; süreç sonlanır.")
        case .waiting: parts.append("Claude bu sekmede yanıtını bekliyor; süreç sonlanır.")
        case .idle, .done: break
        }
        if let path = session.worktreePath {
            parts.append("Çalışma kopyası (\(path)) ve \(session.branch ?? "") dalı silinmez, yerinde kalır. Sonradan dönmek için o klasörü proje olarak ekleyebilirsin.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// Geri yüklenen yan sekmenin süreci de başlasın diye.
    func ensureStarted(_ sessionID: Session.ID) {
        if project(containing: sessionID) != nil { started.insert(sessionID) }
    }

    // MARK: İstemler

    var prompts: [SavedPrompt] { state.prompts }

    func addPrompt(title: String, text: String) {
        guard !title.isEmpty, !text.isEmpty else { return }
        state.prompts.append(SavedPrompt(title: title, text: text))
        save()
    }

    func removePrompt(_ id: SavedPrompt.ID) {
        state.prompts.removeAll { $0.id == id }
        save()
    }

    /// Metni etkin sekmeye yazdırır; Return gönderilmez. Sekme konuşma görünümündeyse metin oradaki taslağa eklenir:
    /// terminale yazılsaydı kullanıcı görmezdi. Yazılacak çalışan bir sekme yoksa `false`.
    @discardableResult
    func requestInput(_ text: String) -> Bool {
        guard let session = activeSession, started.contains(session.id), exits[session.id] == nil else { return false }
        if view(of: session) == .chat {
            insertions[session.id] = (insertions[session.id].map { $0 + "\n" } ?? "") + text
        } else {
            enqueue(InputRequest(text: text), for: session.id)
        }
        return true
    }

    /// Konuşma görünümünün istem taslağına eklenecek metinler.
    private(set) var insertions: [Session.ID: String] = [:]

    func takeInsertion(for sessionID: Session.ID) -> String? {
        insertions.removeValue(forKey: sessionID)
    }

    /// Terminale yazılmayı bekleyen, henüz sırası gelmemiş istekler.
    private var queuedInputs: [Session.ID: [InputRequest]] = [:]

    /// Önceki istek terminale yazılana kadar yenisi sırada bekler; üzerine yazılıp kaybolmaz.
    private func enqueue(_ request: InputRequest, for sessionID: Session.ID) {
        if inputRequests[sessionID] == nil { inputRequests[sessionID] = request } else { queuedInputs[sessionID, default: []].append(request) }
    }

    /// Komut yalnızca Claude giriş satırındayken gönderilir. Çalışırken ya da yanıt beklerken yazı o anki işe karışırdı;
    /// açılış ekranında (klasör güven sorusu) ise gönderilen Return varsayılan seçeneği onaylardı.
    func canSendCommand(to sessionID: Session.ID) -> Bool {
        guard ready.contains(sessionID) else { return false }
        guard let session = project(containing: sessionID)?.sessions.first(where: { $0.id == sessionID }), session.kind == .claude,
              started.contains(sessionID), exits[sessionID] == nil else { return false }
        switch status(of: sessionID) {
        case .idle, .done: return true
        case .working, .waiting: return false
        }
    }

    func setModel(_ model: String, for sessionID: Session.ID) {
        guard ClaudeOption.models.contains(model), canSendCommand(to: sessionID) else { return }
        enqueue(InputRequest(text: "/model \(model)", submit: true, keepsDraft: true), for: sessionID)
        choices[sessionID, default: SessionChoice()].model = model
    }

    func setEffort(_ effort: String, for sessionID: Session.ID) {
        guard ClaudeOption.efforts.contains(effort), canSendCommand(to: sessionID) else { return }
        enqueue(InputRequest(text: "/effort \(effort)", submit: true, keepsDraft: true), for: sessionID)
        choices[sessionID, default: SessionChoice()].effort = effort
    }

    /// İstek terminale yazıldı; sıradaki gelir. `requestID` verilirse yalnızca o istek silinir.
    func consumeInput(for sessionID: Session.ID, _ requestID: UUID? = nil) {
        if let requestID, inputRequests[sessionID]?.id != requestID { return }
        inputRequests[sessionID] = nil
        guard var queue = queuedInputs[sessionID], !queue.isEmpty else { return }
        inputRequests[sessionID] = queue.removeFirst()
        queuedInputs[sessionID] = queue.isEmpty ? nil : queue
    }

    private func dropInputs(of sessionID: Session.ID) {
        inputRequests[sessionID] = nil
        queuedInputs[sessionID] = nil
    }

    /// Uygulamadan çıkmadan önce söylenmesi gereken şey; yarım kalacak tur yoksa `nil`.
    var quitWarning: String? {
        let busy = statuses.filter { isRunning($0.key) && !canContinueElsewhere($0.key) }.count
        guard busy > 0 else { return nil }
        return "\(busy) sekmede Claude çalışıyor ya da yanıtını bekliyor. Çıkarsan o turlar yarıda kalır; konuşmalar kaybolmaz, uygulama yeniden açılınca sürer."
    }

    /// Sekmenin Claude Code konuşma kimliği.
    func conversationID(of session: Session) -> String {
        session.conversationID ?? session.id.uuidString.lowercased()
    }

    /// Claude sekmesinin konuşma kaydı dosyası; sekme Claude değilse `nil`.
    func transcriptFile(for sessionID: Session.ID, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        guard let project = project(containing: sessionID), let session = project.sessions.first(where: { $0.id == sessionID }),
              session.kind == .claude else { return nil }
        return HistoryReader.directory(projectPath: directory(of: session, in: project), configDir: account(session.accountID).configDir, home: home)
            .appending(path: "\(conversationID(of: session)).jsonl")
    }

    // MARK: Hesaplar

    var accounts: [Account] { state.accounts }

    /// Bilinmeyen ya da boş kimlik varsayılan hesaba düşer.
    func account(_ id: Account.ID?) -> Account {
        state.accounts.first { $0.id == id } ?? state.accounts.first(where: \.isDefault) ?? Account(name: "Varsayılan")
    }

    /// Klasörün hesabı: o klasördeki projenin hesabı; proje yoksa klasör kuralına uyan; o da yoksa varsayılan.
    func account(forPath path: String) -> Account {
        if let project = state.projects.first(where: { $0.path == path }) { return account(for: project) }
        return Account.matching(path: path, in: state.accounts) ?? account(nil)
    }

    /// Projenin hesabı: elle seçilen; seçilmemişse klasör kuralına uyan; o da yoksa varsayılan.
    func account(for project: Project) -> Account {
        if let id = project.accountID, let chosen = state.accounts.first(where: { $0.id == id }) { return chosen }
        return Account.matching(path: project.path, in: state.accounts) ?? account(nil)
    }

    /// Tarayıcı projeye, Claude işlemi ise sekmenin açıldığı hesaba bağlı.
    /// Yetki verildikten sonra iki hesap da değişmiş olabilir.
    func browserProject(for sessionID: Session.ID, authorizedAccount: Account.ID) -> Project? {
        guard let project = project(containing: sessionID),
              let session = project.sessions.first(where: { $0.id == sessionID }), session.kind == .claude,
              session.accountID == authorizedAccount, account(for: project).id == authorizedAccount else { return nil }
        return project
    }

    func sessionCount(using accountID: Account.ID) -> Int {
        state.projects.reduce(0) { $0 + $1.sessions.count { $0.accountID == accountID } }
    }

    /// Aynı klasör ikinci kez eklenmez; var olan hesabın kimliği döner.
    @discardableResult
    func addAccount(name: String, configDir: String, tint: Account.Tint) -> Account.ID {
        if let existing = state.accounts.first(where: { $0.configDir == configDir }) { return existing.id }
        let account = Account(name: name, configDir: configDir, tint: tint)
        state.accounts.append(account)
        save()
        return account.id
    }

    func updateAccount(_ id: Account.ID, name: String? = nil, tint: Account.Tint? = nil, joinsSwitching: Bool? = nil) {
        guard let index = state.accounts.firstIndex(where: { $0.id == id }) else { return }
        if let name { state.accounts[index].name = name }
        if let tint { state.accounts[index].tint = tint }
        if let joinsSwitching { state.accounts[index].offersSwitch = joinsSwitching ? nil : false }
        save()
    }

    /// Yalnızca listeden çıkarır; klasöre dokunmaz. Varsayılan hesap ve açık sekmesi olan hesap kaldırılmaz.
    @discardableResult
    func removeAccount(_ id: Account.ID) -> Bool {
        guard let index = state.accounts.firstIndex(where: { $0.id == id }),
              !state.accounts[index].isDefault, sessionCount(using: id) == 0 else { return false }
        state.accounts.remove(at: index)
        for position in state.projects.indices where state.projects[position].accountID == id {
            state.projects[position].accountID = nil
        }
        save()
        return true
    }

    /// Klasörü hesabın kuralına ekler. Bir klasör tek hesaba bağlıdır; başka hesaptaki aynı kural kaldırılır.
    func addFolder(_ path: String, to accountID: Account.ID) {
        guard let index = state.accounts.firstIndex(where: { $0.id == accountID }) else { return }
        let folder = Account.normalizedFolder(path)
        for position in state.accounts.indices { removeFolder(folder, at: position) }
        state.accounts[index].folders = (state.accounts[index].folders ?? []) + [folder]
        save()
    }

    func removeFolder(_ path: String, from accountID: Account.ID) {
        guard let index = state.accounts.firstIndex(where: { $0.id == accountID }) else { return }
        removeFolder(Account.normalizedFolder(path), at: index)
        save()
    }

    private func removeFolder(_ folder: String, at index: Int) {
        state.accounts[index].folders?.removeAll { $0 == folder }
        if state.accounts[index].folders?.isEmpty == true { state.accounts[index].folders = nil }
    }

    func setAccount(_ accountID: Account.ID, for projectID: Project.ID) {
        guard let index = state.projects.firstIndex(where: { $0.id == projectID }),
              state.accounts.contains(where: { $0.id == accountID }) else { return }
        state.projects[index].accountID = accountID
        save()
    }

    // MARK: Projeler

    @discardableResult
    func addProject(at url: URL) -> Project.ID {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        let trimmed = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        if let existing = state.projects.first(where: { $0.path == trimmed }) {
            selectProject(existing.id)
            return existing.id
        }
        let project = Project(name: URL(filePath: trimmed).lastPathComponent, path: trimmed)
        state.projects.append(project)
        state.selectedProjectID = project.id
        save()
        return project.id
    }

    func removeProject(_ id: Project.ID) {
        guard let index = state.projects.firstIndex(where: { $0.id == id }) else { return }
        for session in state.projects[index].sessions { forget(session.id) }
        state.projects.remove(at: index)
        if state.selectedProjectID == id { state.selectedProjectID = state.projects.first?.id }
        startSelected()
        markSeenIfFrontmost()
        save()
    }

    func selectProject(_ id: Project.ID) {
        guard state.projects.contains(where: { $0.id == id }) else { return }
        state.selectedProjectID = id
        showsOverview = false
        startSelected()
        markSeenIfFrontmost()
        save()
    }

    /// Kenar çubuğunda projenin sekmelerini gizler ya da gösterir; seçimi değiştirmez, sekmeler çalışmayı sürdürür.
    func setCollapsed(_ collapsed: Bool, for id: Project.ID) {
        guard let index = state.projects.firstIndex(where: { $0.id == id }),
              (state.projects[index].isCollapsed == true) != collapsed else { return }
        state.projects[index].isCollapsed = collapsed ? true : nil
        save()
    }

    /// Projenin sekmelerinin ortak durumu; sekmeler gizliyken proje satırında gösterilir.
    func status(of project: Project) -> SessionStatus {
        SessionStatus.summary(of: project.sessions.map { status(of: $0.id) })
    }

    // MARK: Oturumlar

    @discardableResult
    func addSession(_ kind: Session.Kind, to projectID: Project.ID? = nil, account accountID: Account.ID? = nil, conversationID: String? = nil,
                    worktreePath: String? = nil, branch: String? = nil, initialPrompt: String? = nil) -> Session.ID? {
        guard let id = projectID ?? state.selectedProjectID,
              let index = state.projects.firstIndex(where: { $0.id == id }) else { return nil }
        // Aynı konuşma aynı hesapla iki sekmede açılmaz; açık olana gidilir. Başka hesapla sürdürmek ayrı bir sekmedir.
        let owner = accountID.map { account($0) }?.id ?? account(for: state.projects[index]).id
        if let conversationID, let open = state.projects[index].sessions.first(where: {
            self.conversationID(of: $0) == conversationID && account($0.accountID).id == owner
        }) {
            selectSession(open.id, in: id)
            return open.id
        }
        let session = Session(kind: kind, accountID: owner, conversationID: conversationID,
                              worktreePath: worktreePath, branch: branch)
        state.projects[index].sessions.append(session)
        state.projects[index].selectedSessionID = session.id
        state.projects[index].isCollapsed = nil
        state.selectedProjectID = id
        showsOverview = false
        if kind == .claude, let prompt = initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
            initialPrompts[session.id] = prompt
        }
        started.insert(session.id)
        save()
        return session.id
    }

    /// Aramada bulunan bir konuşmayı kendi klasöründe sürdürür; klasör proje değilse proje olarak eklenir.
    @discardableResult
    func resumeConversation(_ conversationID: String, at path: String, account accountID: Account.ID) -> Session.ID? {
        let projectID = addProject(at: URL(filePath: path))
        return addSession(.claude, to: projectID, account: accountID, conversationID: conversationID)
    }

    func selectSession(_ sessionID: Session.ID, in projectID: Project.ID) {
        guard let index = state.projects.firstIndex(where: { $0.id == projectID }),
              state.projects[index].sessions.contains(where: { $0.id == sessionID }) else { return }
        // Yandaki sekme seçilirse ikisi yer değiştirir; yan yana görünüm bozulmaz.
        if state.projects[index].splitSessionID == sessionID {
            state.projects[index].splitSessionID = state.projects[index].selectedSessionID
        }
        state.projects[index].selectedSessionID = sessionID
        // Başka yerden (genel bakış, bildirim, kısayol) gidilen sekme gizli kalmaz.
        state.projects[index].isCollapsed = nil
        state.selectedProjectID = projectID
        showsOverview = false
        started.insert(sessionID)
        markSeenIfFrontmost()
        save()
    }

    func closeSession(_ sessionID: Session.ID) {
        guard let index = state.projects.firstIndex(where: { $0.sessions.contains { $0.id == sessionID } }),
              let position = state.projects[index].sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        state.projects[index].sessions.remove(at: position)
        if state.projects[index].splitSessionID == sessionID { state.projects[index].splitSessionID = nil }
        if sessionPendingClose == sessionID { sessionPendingClose = nil }
        forget(sessionID)
        if state.projects[index].selectedSessionID == sessionID {
            let sessions = state.projects[index].sessions
            state.projects[index].selectedSessionID = sessions.isEmpty ? nil : sessions[min(position, sessions.count - 1)].id
            // Yandaki sekme öne geldiyse yan yana görünüm biter; sonra başka sekme seçilince kendiliğinden geri açılmasın.
            if state.projects[index].splitSessionID == state.projects[index].selectedSessionID { state.projects[index].splitSessionID = nil }
        }
        startSelected()
        markSeenIfFrontmost()
        save()
    }

    func closeActiveSession() {
        if let session = activeSession { closeSession(session.id) }
    }

    // MARK: Oturum durumu

    struct StatusEntry: Identifiable {
        let project: Project
        let session: Session
        let status: SessionStatus
        var id: Session.ID { session.id }
    }

    func status(of sessionID: Session.ID) -> SessionStatus { statuses[sessionID] ?? .idle }

    /// Boşta olmayan bütün Claude oturumları, proje sırasıyla.
    var statusEntries: [StatusEntry] {
        state.projects.flatMap { project in
            project.sessions.compactMap { session in
                statuses[session.id].flatMap { $0 == .idle ? nil : StatusEntry(project: project, session: session, status: $0) }
            }
        }
    }

    var waitingCount: Int {
        statuses.values.count { if case .waiting = $0 { true } else { false } }
    }

    func apply(_ event: HookEvent) {
        // Tur bitince gerçek model ve efor konuşma kaydından okunur; kullanıcının seçimi artık gerekmez.
        if event.name == .stop || event.name == .stopFailure || event.name == .sessionEnd { choices[event.sessionID] = nil }
        if event.name == .sessionEnd { ready.remove(event.sessionID) } else { ready.insert(event.sessionID) }
        // Claude açıldı: başlangıç istemi komut satırından verildi, sekme yeniden başlarsa ikinci kez gönderilmemeli.
        initialPrompts[event.sessionID] = nil
        if event.name == .sessionStart, let draft = drafts.removeValue(forKey: event.sessionID) {
            let id = event.sessionID
            Task { [weak self, draftDelay] in
                try? await Task.sleep(for: draftDelay)
                guard let self, self.started.contains(id), self.exits[id] == nil, self.status(of: id) == .idle else { return }
                self.enqueue(InputRequest(text: draft), for: id)
            }
        }
        guard let project = state.projects.first(where: { $0.sessions.contains { $0.id == event.sessionID } }),
              let session = project.sessions.first(where: { $0.id == event.sessionID }) else { return }
        // Sekme, Claude'un o an açık tuttuğu konuşmayı izler: /clear ya da /resume sonrasında yeniden açılış doğru konuşmaya döner.
        if event.name == .sessionStart, let current = event.claudeSessionID, current != conversationID(of: session) {
            update(session.id) {
                $0.conversationID = current
                $0.summary = nil
            }
        }
        answered[session.id] = nil
        let old = status(of: session.id)
        // Aynı anda çalışan başka bir aracın olayı, ekranda bekleyen izin sorusunu kapatmış sayılmasın.
        if event.name == .preToolUse || event.name == .postToolUse, isAsking(session.id) { return }
        var new = old.applying(event)
        if new == .working, event.name == .userPromptSubmit || workingSince[session.id] == nil { workingSince[session.id] = Date() }
        let frontmost = isFrontmost(session.id)
        // Kullanıcı o sekmeye bakarken biten tur zaten görülmüştür.
        if new == .done, frontmost { new = .idle }
        guard new != old else { return }
        statuses[session.id] = new
        if new.needsAttention, !frontmost {
            onAttention?(project, session, new)
        } else if !new.needsAttention {
            onSeen?(session.id)
        }
        if pendingSwitches[session.id] != nil, canContinueElsewhere(session.id) { runPendingSwitch(session.id) }
    }

    /// Tur bitti: sıradaki hesap geçişi yapılır. Arada yeni bir tur başladıysa geçiş sırada kalır.
    private func runPendingSwitch(_ sessionID: Session.ID) {
        guard switchDelay > .zero else {
            if let target = pendingSwitches[sessionID] { moveSession(sessionID, to: target, fresh: freshSwitches.contains(sessionID), home: switchHome) }
            return
        }
        Task { [weak self, switchDelay] in
            try? await Task.sleep(for: switchDelay)
            guard let self, let target = self.pendingSwitches[sessionID], self.canContinueElsewhere(sessionID) else { return }
            self.moveSession(sessionID, to: target, fresh: self.freshSwitches.contains(sessionID), home: self.switchHome)
        }
    }

    /// Bildirimden ya da genel bakıştan oturuma gider.
    /// Verilen hesapla bir Claude sekmesi açar; hesapta giriş yoksa Claude Code giriş ekranını gösterir.
    /// Seçili proje yoksa ilk projeyi kullanır; hiç proje yoksa sekme açılamaz ve `nil` döner.
    @discardableResult
    func startLogin(for accountID: Account.ID) -> Session.ID? {
        guard state.accounts.contains(where: { $0.id == accountID }),
              let projectID = state.selectedProjectID ?? state.projects.first?.id,
              let sessionID = addSession(.claude, to: projectID, account: accountID) else { return nil }
        selectSession(sessionID, in: projectID)
        return sessionID
    }

    func reveal(_ sessionID: Session.ID) {
        guard let project = state.projects.first(where: { $0.sessions.contains { $0.id == sessionID } }) else { return }
        selectSession(sessionID, in: project.id)
    }

    private func isFrontmost(_ sessionID: Session.ID) -> Bool {
        isAppActive && !showsOverview && (activeSession?.id == sessionID || splitSession?.id == sessionID)
    }

    private func markSeenIfFrontmost() {
        for session in [activeSession, splitSession].compactMap(\.self) where isFrontmost(session.id) {
            if statuses[session.id] == .done { statuses[session.id] = .idle }
            onSeen?(session.id)
        }
    }

    // MARK: Süreç olayları

    /// Sekmenin konuşması şu an başka hesaba taşınabilir mi. Tur sürerken kopyalanan kayıt yarım kalır (yanıtı gelmemiş
    /// araç çağrısıyla biter), o yüzden çalışan ya da yanıt bekleyen sekme taşınmaz.
    func canContinueElsewhere(_ sessionID: Session.ID) -> Bool {
        switch status(of: sessionID) {
        case .idle, .done: true
        case .working, .waiting: false
        }
    }

    /// Konuşmayı başka bir hesabın klasörüne taşır ve o hesapla eski sekmenin yerinde açılan yeni bir sekmede sürdürür.
    /// Eski sekme kapanır; aynı konuşma iki hesapta iki sekme olarak kalmasın. Kaynak dosyaya dokunulmaz, konuşma eski
    /// hesabın geçmişinde durur. Hedefte aynı konuşmanın eski kopyası varsa güncellenir; farklı ilerlemiş bir sürümü
    /// varsa önce yedeği alınır. Konuşma o hesapla zaten açıksa dosyalara dokunulmaz, açık sekmeye gidilir.
    /// - `limitReached`: Claude limit hatasıyla durmuş; tur bitmiştir, sekme "çalışıyor" görünse de taşınır.
    /// - `moveProject`: proje eski hesapla sekme açıyorsa yeni sekmeleri de artık bu hesapla açılır.
    /// - `draft`: yeni sekmenin giriş satırına yazılır; gönderilmez.
    @discardableResult
    func continueSession(_ sessionID: Session.ID, with accountID: Account.ID, limitReached: Bool = false, moveProject: Bool = false,
                         draft: String? = nil, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Session.ID? {
        guard let project = project(containing: sessionID),
              let session = project.sessions.first(where: { $0.id == sessionID }), session.kind == .claude,
              state.accounts.contains(where: { $0.id == accountID }), account(session.accountID).id != accountID else { return nil }
        let old = account(session.accountID)
        let target = account(accountID)
        let conversation = conversationID(of: session)
        let isOpen = project.sessions.contains { conversationID(of: $0) == conversation && account($0.accountID).id == accountID }
        if !isOpen {
            guard limitReached || canContinueElsewhere(sessionID) else {
                errorMessage = "Claude bu sekmede çalışıyor. Tur bitince \(target.name) hesabına geçebilirsin; şimdi kopyalanan konuşma yarım kalırdı."
                return nil
            }
            guard transfer(session, in: project, to: target, home: home) else { return nil }
        }
        guard let new = addSession(.claude, to: project.id, account: accountID, conversationID: conversation,
                                   worktreePath: session.worktreePath, branch: session.branch) else { return nil }
        if !isOpen, let draft = draft?.trimmingCharacters(in: .whitespacesAndNewlines), !draft.isEmpty { drafts[new] = draft }
        if moveProject, account(for: project).id == old.id { setAccount(accountID, for: project.id) }
        let position = project.sessions.firstIndex { $0.id == sessionID }
        closeSession(sessionID)
        // Yeni sekme eskisinin yerine geçer; listenin sonuna düşmez. Konuşma zaten açıksa o sekmenin yeri korunur.
        if !isOpen, let position, let index = state.projects.firstIndex(where: { $0.id == project.id }),
           let current = state.projects[index].sessions.firstIndex(where: { $0.id == new }) {
            let moved = state.projects[index].sessions.remove(at: current)
            state.projects[index].sessions.insert(moved, at: min(position, state.projects[index].sessions.count))
        }
        selectSession(new, in: project.id)
        return new
    }

    // MARK: Hesap değişince açık sekmeyi yerinde taşımak

    /// Tur bitince başka hesaba geçecek sekmeler ve hedefleri. Diske yazılmaz.
    private(set) var pendingSwitches: [Session.ID: Account.ID] = [:]
    /// Tur bitti olayı ile yeniden başlatma arasındaki bekleme: Claude son satırlarını konuşma kaydına yazmış olsun.
    var switchDelay: Duration = .seconds(0.6)
    /// Sıradaki geçişlerin konuşma kayıtlarını aradığı ev klasörü; testler geçici bir klasör verir.
    var switchHome = FileManager.default.homeDirectoryForCurrentUser

    /// Projede verilen hesaptan başka bir hesapla açık Claude sekmeleri.
    func sessionsToMove(in projectID: Project.ID, to accountID: Account.ID) -> [Session] {
        guard let project = state.projects.first(where: { $0.id == projectID }) else { return [] }
        return project.sessions.filter { $0.kind == .claude && account($0.accountID).id != accountID }
    }

    /// Projenin yeni sekmelerinin hesabını değiştirir ve başka hesapla açık Claude sekmelerini de o hesaba geçirir:
    /// boştakiler hemen, çalışanlar turu bitince.
    /// - `fresh`: sekmeler konuşmayı taşımaz, yeni hesapta yeni konuşmayla başlar.
    func moveProject(_ projectID: Project.ID, to accountID: Account.ID, fresh: Bool = false,
                     home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        setAccount(accountID, for: projectID)
        for session in sessionsToMove(in: projectID, to: accountID) { moveSession(session.id, to: accountID, fresh: fresh, home: home) }
    }

    /// Sekmeyi kapatmadan başka hesaba geçirir: konuşma o hesabın klasörüne kopyalanır, sekmedeki Claude kapatılıp aynı
    /// konuşmayla yeni hesapta yeniden başlatılır. Eski hesaptaki kayıt silinmez.
    /// Claude çalışıyorsa geçiş tur bitimine ertelenir; `interrupt` ile tur kesilip hemen geçilir.
    /// - `fresh`: konuşma taşınmaz; sekme yeni hesapta yeni bir konuşmayla başlar. Eski konuşma eski hesabın geçmişinde kalır.
    ///   Taşınan konuşmayı Claude Code başka hesaba ait sayıp onay ister; yeni konuşmada bu soru çıkmaz.
    /// - Returns: sekme şimdi yeniden başlatıldıysa `true`; sıraya alındıysa ya da geçilemediyse `false`.
    @discardableResult
    func moveSession(_ sessionID: Session.ID, to accountID: Account.ID, interrupt: Bool = false, draft: String? = nil, fresh: Bool = false,
                     home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        guard let project = project(containing: sessionID),
              let session = project.sessions.first(where: { $0.id == sessionID }), session.kind == .claude,
              state.accounts.contains(where: { $0.id == accountID }), account(session.accountID).id != accountID else {
            pendingSwitches[sessionID] = nil
            freshSwitches.remove(sessionID)
            return false
        }
        let busy = !canContinueElsewhere(sessionID)
        if busy, !interrupt {
            pendingSwitches[sessionID] = accountID
            if fresh { freshSwitches.insert(sessionID) } else { freshSwitches.remove(sessionID) }
            return false
        }
        pendingSwitches[sessionID] = nil
        freshSwitches.remove(sessionID)
        let target = account(accountID)
        if fresh {
            // Sekmenin kendi kimliğiyle adlı bir konuşma o hesapta önceden kalmış olabilir; her seferinde yeni kimlik verilir.
            let id = UUID().uuidString.lowercased()
            update(sessionID) {
                $0.accountID = accountID
                $0.conversationID = id
                $0.summary = nil
            }
            newConversations.insert(sessionID)
        } else {
            let conversation = conversationID(of: session)
            if project.sessions.contains(where: { $0.id != sessionID && conversationID(of: $0) == conversation && account($0.accountID).id == accountID }) {
                errorMessage = "Bu konuşma \(target.name) hesabıyla başka bir sekmede zaten açık. Sekme olduğu gibi bırakıldı."
                return false
            }
            // Kesilen turda Claude o an yazıyor olabilir: yarım kalmış son satır kopyalanmaz.
            guard transfer(session, in: project, to: target, wholeLinesOnly: busy, home: home) else { return false }
            update(sessionID) { $0.accountID = accountID }
        }
        statuses[sessionID] = nil
        dropInputs(of: sessionID)
        // "Kaldığın yerden devam et" yeni konuşmada anlamsızdır.
        drafts[sessionID] = fresh ? nil : draft.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        onSeen?(sessionID)
        // Sekme hiç açılmadıysa çalışan bir süreç yoktur; seçilince yeni hesapla başlar.
        if started.contains(sessionID) { restart(sessionID) }
        return true
    }

    func cancelPendingSwitch(_ sessionID: Session.ID) {
        pendingSwitches[sessionID] = nil
        freshSwitches.remove(sessionID)
    }

    /// Sıradaki geçişi yeni konuşmayla yapacak sekmeler. Diske yazılmaz.
    private(set) var freshSwitches: Set<Session.ID> = []
    /// Hesap değişince yeni konuşma kimliği verilen sekmeler: konuşma dosyası henüz yoksa o kimlikle yeni konuşma başlatılır.
    /// Diske yazılmaz; uygulama kapanınca dosya hâlâ yoksa sekme kimliksiz başlar.
    private(set) var newConversations: Set<Session.ID> = []

    /// Konuşma kaydını sekmenin hesabından hedef hesabın klasörüne kopyalar; olmazsa nedenini `errorMessage`a yazar.
    private func transfer(_ session: Session, in project: Project, to target: Account, wholeLinesOnly: Bool = false, home: URL) -> Bool {
        let directory = directory(of: session, in: project)
        let name = "\(conversationID(of: session)).jsonl"
        do {
            let outcome = try ConversationTransfer.copy(
                from: HistoryReader.directory(projectPath: directory, configDir: account(session.accountID).configDir, home: home).appending(path: name),
                to: HistoryReader.directory(projectPath: directory, configDir: target.configDir, home: home).appending(path: name),
                wholeLinesOnly: wholeLinesOnly)
            if case .backedUp(let backup) = outcome {
                errorMessage = "\(target.name) hesabında bu konuşmanın farklı ilerlemiş bir sürümü vardı. Üzerine yazmadan önce yedeği alındı:\n\(backup.path(percentEncoded: false).abbreviatingHome)"
            }
            return true
        } catch {
            errorMessage = "Konuşma \(target.name) hesabına kopyalanamadı: \(error.localizedDescription)\nSekme olduğu gibi duruyor."
            return false
        }
    }

    // MARK: Limit sıfırlanınca kendiliğinden devam

    /// Kullanıcının tek tek açtığı sekmeler; ayar açıksa bütün Claude sekmeleri devam eder. Diske yazılmaz.
    private(set) var armedResumes: Set<Session.ID> = []
    /// Devam istemi gönderilen son limit hatası ve gönderim anı: aynı hataya ikinci kez, art arda da sık gönderilmez.
    private var sentResumes: [Session.ID: (hit: Date, at: Date)] = [:]
    static let resumeInterval: TimeInterval = 30 * 60

    func resumesAfterLimit(_ sessionID: Session.ID) -> Bool {
        preferences.resumeAfterLimit || armedResumes.contains(sessionID)
    }

    func setResumeAfterLimit(_ isOn: Bool, for sessionID: Session.ID) {
        if isOn { armedResumes.insert(sessionID) } else { armedResumes.remove(sessionID) }
    }

    /// Sekmede Claude açık ve süreç çalışıyor mu.
    func isRunning(_ sessionID: Session.ID) -> Bool {
        started.contains(sessionID) && exits[sessionID] == nil
    }

    /// Sekmeye istem gönderilebilir mi: Claude açık ve açılış ekranını geçmiş. Claude kapanınca sekmede kabuk kalır; oraya
    /// yazılan istem komut olarak çalışırdı.
    func canPrompt(_ sessionID: Session.ID) -> Bool {
        isRunning(sessionID) && (hookContext == nil || ready.contains(sessionID))
    }

    /// Limit hatasıyla duran sekmeye devam istemini yazar ve gönderir. Aynı hata için bir kez, sekme başına en çok
    /// yarım saatte bir gönderilir: sıfırlanma anı yanlış okunduysa istem art arda harcanmaz.
    @discardableResult
    func sendResume(_ sessionID: Session.ID, hit: Date, text: String, now: Date = Date()) -> Bool {
        guard resumesAfterLimit(sessionID), canPrompt(sessionID), !isAsking(sessionID), inputRequests[sessionID] == nil else { return false }
        if let last = sentResumes[sessionID], last.hit == hit || now.timeIntervalSince(last.at) < Self.resumeInterval { return false }
        sentResumes[sessionID] = (hit, now)
        inputRequests[sessionID] = InputRequest(text: text, submit: true)
        return true
    }

    /// Telefonun izlediği sekmelerin istenen boyutu: terminal bu kadar sütun ve satıra daraltılır ki telefonda okunabilsin.
    private(set) var remoteFits: [Session.ID: TerminalFit] = [:]

    func setRemoteFit(_ fit: TerminalFit?, for sessionID: Session.ID) {
        if remoteFits[sessionID] != fit { remoteFits[sessionID] = fit }
        // Telefon sekmeden çıkınca Mac'teki tercih de biter: bir sonraki izlemede terminal yine telefona sığar.
        if fit == nil { remoteFitsIgnored.remove(sessionID) }
    }

    /// Telefon izlerken Mac'te "Mac boyutuna dön" denen sekmeler: telefonun istediği boyut uygulanmaz.
    private(set) var remoteFitsIgnored: Set<Session.ID> = []

    /// Terminale uygulanacak telefon boyutu; Mac boyutu seçildiyse yok.
    func appliedRemoteFit(for sessionID: Session.ID) -> TerminalFit? {
        remoteFitsIgnored.contains(sessionID) ? nil : remoteFits[sessionID]
    }

    func setRemoteFitIgnored(_ ignored: Bool, for sessionID: Session.ID) {
        guard remoteFits[sessionID] != nil else { return }
        if ignored { remoteFitsIgnored.insert(sessionID) } else { remoteFitsIgnored.remove(sessionID) }
    }

    /// Açılış komutu düzenlenen terminal sekmesi.
    var sessionEditingStartup: Session.ID?

    func startupCommand(of sessionID: Session.ID) -> String {
        state.projects.flatMap(\.sessions).first { $0.id == sessionID }?.startupCommand ?? ""
    }

    func setStartupCommand(_ command: String, for sessionID: Session.ID) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        update(sessionID) { $0.startupCommand = trimmed.isEmpty ? nil : trimmed }
    }

    /// Terminal sekmelerinin kimlikleri; çıktıları kaydetmek için.
    var shellSessionIDs: [Session.ID] {
        state.projects.flatMap(\.sessions).filter { $0.kind == .shell }.map(\.id)
    }

    /// Bekleyen bir oturuma, sekmesine gitmeden tuş gönderir (izin sorusunu yanıtlamak için).
    func answer(_ sessionID: Session.ID, allow: Bool) {
        guard started.contains(sessionID), exits[sessionID] == nil, case .waiting = status(of: sessionID) else { return }
        // Çift tıklamanın ikincisi, soru kapandıktan sonra giriş satırına "1" yazardı.
        if let last = answered[sessionID], Date().timeIntervalSince(last) < 2 { return }
        answered[sessionID] = Date()
        // Claude Code'un izin sorusunda 1 "Evet"tir, Esc reddeder.
        enqueue(InputRequest(text: allow ? "1" : "\u{1B}", raw: true), for: sessionID)
    }

    private var answered: [Session.ID: Date] = [:]
    /// Süren turun başladığı an; kayıttaki eski bir kesinti satırı yeni turu bitirmiş saymasın diye.
    private var workingSince: [Session.ID: Date] = [:]

    /// Kullanıcının Esc ile kestiği turları bitmiş sayar. Claude Code kesintide hook çalıştırmadığı için kayda bakılır.
    func refreshInterruptions() async {
        for entry in claudeSessions where isRunning(entry.session.id) && !canContinueElsewhere(entry.session.id) {
            let id = entry.session.id
            guard let since = workingSince[id], let file = transcriptFile(for: id) else { continue }
            let date = await Task.detached(priority: .utility) { Interruption.last(in: file) }.value
            guard let date, date >= since, workingSince[id] == since, !canContinueElsewhere(id) else { continue }
            apply(HookEvent(sessionID: id, name: .stop))
        }
    }

    /// Sekmenin görünümü: sekmede seçilmişse o, değilse ayarlardaki varsayılan. Terminal sekmeleri hep terminaldir.
    func view(of session: Session) -> SessionViewMode {
        session.kind == .claude ? session.view ?? preferences.claudeView : .terminal
    }

    /// Seçim sekmeyle birlikte saklanır; uygulama yeniden açılınca sekme aynı görünümle gelir.
    func setView(_ view: SessionViewMode, for sessionID: Session.ID) {
        update(sessionID) { if $0.kind == .claude { $0.view = view } }
    }

    // MARK: Önerilen istem

    /// Claude Code'un giriş satırında önerdiği istemler; ekrandan okunur ve yeni tur başlayana kadar saklanır.
    private(set) var suggestions: [Session.ID: String] = [:]

    /// Saniyede bir çağrılır: Claude sekmelerinin giriş satırını okur. Öneri hangi görünüm açık olursa olsun ekranda
    /// durur (ölçüldü: odak kaybında silinmez); görülen öneri saklanır ki ekran kısa süreliğine başka bir şey gösterirken
    /// kaybolmasın.
    func refreshSuggestions() {
        var fresh: [Session.ID: String] = [:]
        for project in projects {
            for session in project.sessions where session.kind == .claude {
                let id = session.id
                guard isRunning(id), let terminal = TerminalPane.views[id] else { continue }
                let status = status(of: id)
                if status == .working { continue }
                var isWaiting = false
                if case .waiting = status { isWaiting = true }
                let reading = SuggestionReader.reading(of: terminal, sessionID: id, note: "durum=\(status)")
                fresh[id] = SuggestionReader.next(cached: suggestions[id], reading: reading, isWaiting: isWaiting)
            }
        }
        if fresh != suggestions { suggestions = fresh }
    }

    /// Ekranda giriş satırı yerine numaralı bir soru var. O sırada gönderilen istemin Return'ü seçili yanıtı (çoğunlukla
    /// "Evet") onaylardı.
    func isAsking(_ sessionID: Session.ID) -> Bool {
        guard case .waiting = status(of: sessionID), let view = TerminalPane.views[sessionID],
              PromptReader.current(for: sessionID, in: self)?.options.isEmpty == false else { return false }
        // Yanıtın içindeki numaralı liste soru sayılmasın: soru varken giriş satırı çizilmez.
        return SuggestionReader.reading(of: view, sessionID: sessionID, note: "soru") == .absent
    }

    /// Konuşma görünümünden istem: terminale yazılır ve gönderilir. Claude soru soruyorsa gönderilmez (`false`).
    @discardableResult
    func sendPrompt(_ text: String, to sessionID: Session.ID) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canPrompt(sessionID), !trimmed.isEmpty, !isAsking(sessionID) else { return false }
        suggestions[sessionID] = nil
        enqueue(InputRequest(text: trimmed, submit: true), for: sessionID)
        return true
    }

    /// Tek bir tuş basışı (seçenek numarası, Esc, Return), olduğu gibi.
    func sendKey(_ key: String, to sessionID: Session.ID) {
        guard isRunning(sessionID) else { return }
        suggestions[sessionID] = nil
        enqueue(InputRequest(text: key, raw: true), for: sessionID)
    }

    /// Ekranda açık duran soruların konuşma kaydındaki hali.
    private(set) var questions: [Session.ID: [AskedQuestion]] = [:]

    func refreshQuestions() async {
        var fresh: [Session.ID: [AskedQuestion]] = [:]
        for entry in claudeSessions {
            guard case .waiting = status(of: entry.session.id), let file = transcriptFile(for: entry.session.id) else { continue }
            let found = await Task.detached(priority: .userInitiated) { AskedQuestion.pending(in: file) }.value
            if !found.isEmpty { fresh[entry.session.id] = found }
        }
        if fresh != questions { questions = fresh }
    }

    /// Sorunun bir seçeneğini seçer. İmleç "kendi yanıtın" satırındaysa rakam oraya yazı olarak düşerdi; önce oklarla
    /// seçeneğe gidilir ve ekranda gerçekten orada olduğu görülmeden Return gönderilmez.
    @discardableResult
    func choose(_ key: String, of prompt: RemotePrompt, in sessionID: Session.ID) async -> Bool {
        guard let custom = prompt.customKey, prompt.selected == custom, key != custom,
              let from = prompt.options.firstIndex(where: { $0.key == custom }), let to = prompt.options.firstIndex(where: { $0.key == key }) else {
            sendKey(key, to: sessionID)
            return true
        }
        for _ in 0..<abs(from - to) {
            sendKey(from > to ? "\u{1B}[A" : "\u{1B}[B", to: sessionID)
            try? await Task.sleep(for: .milliseconds(90))
        }
        try? await Task.sleep(for: .milliseconds(150))
        guard let now = PromptReader.current(for: sessionID, in: self), now.text == prompt.text, now.selected == key else { return false }
        sendKey("\r", to: sessionID)
        return true
    }

    func setSummary(_ summary: String?, for sessionID: Session.ID) {
        update(sessionID) { $0.summary = summary }
    }

    private func update(_ sessionID: Session.ID, _ change: (inout Session) -> Void) {
        for project in state.projects.indices {
            guard let index = state.projects[project].sessions.firstIndex(where: { $0.id == sessionID }) else { continue }
            let old = state.projects[project].sessions[index]
            change(&state.projects[project].sessions[index])
            if state.projects[project].sessions[index] != old { save() }
            return
        }
    }

    /// Bütün Claude sekmeleri, konuşma kimlikleri ve çalıştıkları klasörle; başlıkları okumak için.
    var claudeSessions: [(session: Session, directory: String, configDir: String?)] {
        state.projects.flatMap { project in
            project.sessions.filter { $0.kind == .claude }.map { ($0, directory(of: $0, in: project), account($0.accountID).configDir) }
        }
    }

    /// Her projenin konuşma kayıtlarının bulunabileceği klasör adları: proje klasörü ve sekmelerinin çalışma kopyaları.
    var spendFolders: [SpendReport.Folder] {
        state.projects.map { project in
            let paths = [project.path] + project.sessions.compactMap(\.worktreePath)
            return SpendReport.Folder(name: project.name, directories: Set(paths.map { HistoryReader.encodedDirectoryName(for: HistoryReader.resolved($0)) }))
        }
    }

    func setLiveTitle(_ title: String, for sessionID: Session.ID) {
        let isClaude = project(containing: sessionID)?.sessions.first { $0.id == sessionID }?.kind == .claude
        let stable = isClaude ? Self.stableTitle(title) : title
        // Aynı başlık yeniden yazılmaz: her yazım kenar çubuğunu ve sekme çubuğunu baştan çizdirir.
        guard liveTitles[sessionID] != stable else { return }
        liveTitles[sessionID] = stable
    }

    /// Claude Code terminal başlığının başına dönen bir durum simgesi ve boşluk koyar ("⠂ ", "⠐ ", "✳ ") ve simgeyi her
    /// karede değiştirir. Simge atılır ki başlık yalnızca gerçekten değişince değişsin. Yalnızca Claude sekmelerinde
    /// kullanılır: kabuk başlığındaki "✔ build" ya da "*scratch*" gibi işaretler başlığın parçasıdır.
    nonisolated static func stableTitle(_ title: String) -> String {
        let scalars = title.unicodeScalars
        guard let first = scalars.first, isStatusMark(first),
              let second = scalars.dropFirst().first, second.properties.isWhitespace else { return title }
        let rest = String(String.UnicodeScalarView(scalars.dropFirst().drop { $0.properties.isWhitespace }))
        return rest.isEmpty ? title : rest
    }

    /// Claude Code'un durum simgeleri: dönen Braille deseni ve bekleme yıldızları.
    private nonisolated static func isStatusMark(_ scalar: Unicode.Scalar) -> Bool {
        (0x2800...0x28FF).contains(scalar.value) || "✳✢✶✻✽·*".unicodeScalars.contains(scalar)
    }

    func markExited(_ sessionID: Session.ID, _ exit: Exit) {
        guard started.contains(sessionID) else { return }
        exits[sessionID] = exit
        statuses[sessionID] = nil
        workingSince[sessionID] = nil
        dropInputs(of: sessionID)
        ready.remove(sessionID)
        choices[sessionID] = nil
        onSeen?(sessionID)
    }

    func restart(_ sessionID: Session.ID) {
        exits[sessionID] = nil
        liveTitles[sessionID] = nil
        statuses[sessionID] = nil
        workingSince[sessionID] = nil
        dropInputs(of: sessionID)
        ready.remove(sessionID)
        choices[sessionID] = nil
        initialPrompts[sessionID] = nil
        generations[sessionID, default: 0] += 1
    }

    // MARK: İç

    private func startSelected() {
        if let session = activeSession { started.insert(session.id) }
    }

    private func forget(_ sessionID: Session.ID) {
        started.remove(sessionID)
        exits[sessionID] = nil
        liveTitles[sessionID] = nil
        generations[sessionID] = nil
        dropInputs(of: sessionID)
        insertions[sessionID] = nil
        answered[sessionID] = nil
        workingSince[sessionID] = nil
        statuses[sessionID] = nil
        ready.remove(sessionID)
        choices[sessionID] = nil
        initialPrompts[sessionID] = nil
        drafts[sessionID] = nil
        suggestions[sessionID] = nil
        pendingSwitches[sessionID] = nil
        freshSwitches.remove(sessionID)
        newConversations.remove(sessionID)
        armedResumes.remove(sessionID)
        sentResumes[sessionID] = nil
        Scrollback.remove(sessionID)
        onForget?(sessionID)
        onSeen?(sessionID)
    }

    private func save() {
        guard canSave else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try PrivateFile.write(encoder.encode(state), to: fileURL)
        } catch {
            log.error("Çalışma alanı yazılamadı: \(error.localizedDescription, privacy: .public)")
        }
    }
}
