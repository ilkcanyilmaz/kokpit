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
    var showsOverview = false {
        didSet { if showsOverview { selectedRemoteID = nil } }
    }
    /// Başka Mac'teki seçili proje; açıkken yerel proje görünümü genel bakıştaki gibi arkada çalışır.
    var selectedRemoteID: RemoteProjectLink.ID? {
        didSet { if selectedRemoteID != nil { showsOverview = false } }
    }
    /// Uzak projelerde seçili sekme; Mac'teki seçimi değiştirmez.
    var remoteSessionSelection: [RemoteProjectLink.ID: UUID] = [:]
    /// Değişiklikler paneli açık uzak projeler.
    var remoteChangesShown: Set<RemoteProjectLink.ID> = []
    /// Kenar çubuğunda sekmeleri gizlenen uzak projeler.
    var collapsedRemotes: Set<RemoteProjectLink.ID> = []
    /// Yerel proje görünümünün önünde başka bir şey (genel bakış ya da uzak proje) var mı.
    var coversProject: Bool { showsOverview || selectedRemoteID != nil }
    var isNamingWorktree = false
    /// Kullanıcıya gösterilecek hata; her zaman ne yapabileceğini de söyler.
    var errorMessage: String?
    /// Çalışırken kapatılmak istenen Claude sekmesi; onay bekler.
    var sessionPendingClose: Session.ID?
    /// Claude sekmesine verilecek tarayıcı MCP ayar dosyasını üretir. Testlerde `nil`.
    var mcpConfigPath: ((Session.ID) -> String?)?
    var isPaletteOpen = false { didSet { if !isPaletteOpen { focusToken += 1 } } }
    /// Hızlı açma (⌘P) penceresinin başlangıç sorgusu; kapalıyken `nil`.
    var quickOpenQuery: String?
    /// Klavye odağını etkin terminale geri verir.
    func returnFocus() { focusToken += 1 }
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
    /// Claude'un sekmenin açıldığı klasörden ayrılıp geçtiği, aynı reponun başka worktree'si. Saklanmaz; Claude her olayda bildirir.
    private(set) var movedDirectories: [Session.ID: String] = [:]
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
                    ? String(localized: "Projeler ve sekmeler okunamadı; boş bir çalışma alanı açıldı. Eski dosya duruyor:\n\(backup.path(percentEncoded: false).abbreviatingHome)")
                    : String(localized: "Projeler ve sekmeler okunamadı ve dosyanın yedeği alınamadı. Üzerine yazmamak için bu oturumda değişiklikler kaydedilmeyecek:\n\(fileURL.path(percentEncoded: false).abbreviatingHome)")
            }
        }
        if state.selectedProjectID == nil { state.selectedProjectID = state.projects.first?.id }
        if !state.accounts.contains(where: \.isDefault) {
            state.accounts.insert(Account(name: Self.defaultAccountName), at: 0)
        } else if let index = state.accounts.firstIndex(where: { $0.isDefault && ["Varsayılan", "Default"].contains($0.name) }) {
            // Adı değiştirilmemiş varsayılan hesap arayüzün dilini izler.
            state.accounts[index].name = Self.defaultAccountName
        }
        for index in state.projects.indices {
            migrateSide(at: index)
            migrateDeviceTabs(at: index)
        }
        if let id = state.selectedProjectID { applySideStart(to: id) }
        // Açılışta bütün sekmeler kaldığı yerden başlar: Claude sekmeleri konuşmalarına döner, terminaller klasörlerinde açılır.
        started = Set(state.projects.flatMap { $0.sessions.map(\.id) })
    }

    private static let defaultAccountName = String(localized: "Varsayılan")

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
        if let name = session.name { return name }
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

    /// Eski sürümün tek yan panelini ve yan yana sekmesini yan panel sekmelerine taşır.
    private func migrateSide(at index: Int) {
        let project = state.projects[index]
        guard project.sidePanel != nil || project.splitSessionID != nil else { return }
        if project.side == nil {
            var side = SidePanelState()
            if let split = project.splitSessionID, split != project.selectedSessionID, project.sessions.contains(where: { $0.id == split }) {
                side.open(.session(split))
            }
            if let panel = project.sidePanel { side.open(panel.tab) }
            state.projects[index].side = side
        }
        state.projects[index].sidePanel = nil
        state.projects[index].splitSessionID = nil
    }

    /// Eski sürüm platform başına tek cihaz sekmesi tutuyordu, cihazı ayrı saklıyordu; sekme o cihazın sekmesi olur.
    private func migrateDeviceTabs(at index: Int) {
        guard var side = state.projects[index].side else { return }
        for platform in DevicePlatform.allCases where !side.tabs.contains(where: { $0.platform == platform && $0.deviceID != nil }) {
            guard let id = state.projects[index].deviceIDs?[platform.rawValue] else { continue }
            side.replace(.device(platform), with: .device(platform, id))
        }
        state.projects[index].side = side
    }

    /// Ayarda "hep açık" ya da "hep küçültülmüş" seçiliyse proje açılırken panel o hale gelir.
    private func applySideStart(to projectID: Project.ID) {
        guard preferences.sidePanelStart != .remember, let index = state.projects.firstIndex(where: { $0.id == projectID }) else { return }
        var side = side(of: state.projects[index])
        side.isShrunk = preferences.sidePanelStart == .shrunk
        state.projects[index].side = side
        expandedSides.remove(projectID)
    }

    // MARK: Yan panel

    /// Ayrı pencereye alınmış bir yan sekme. Pencere kapanınca sekme panele döner; uygulama kapanınca da öyle.
    struct SideWindow: Codable, Hashable, Identifiable, Sendable {
        var projectID: Project.ID
        var tab: SideTab
        /// Tarayıcıda hangi sayfa.
        var page: UUID?
        var id: String { "\(projectID.uuidString)|\(tab.rawValue)|\(page?.uuidString ?? "")" }
    }

    private(set) var sideWindows: [SideWindow] = []
    /// Yan paneli genişletilmiş projeler: panel oturumun yerini kaplar. Diske yazılmaz.
    private(set) var expandedSides: Set<Project.ID> = []

    /// Projenin yan paneli. Panel hiç açılmamışsa ayarlardaki başlangıç hali.
    func side(of project: Project) -> SidePanelState {
        if let side = project.side { return side }
        let first = preferences.firstSideTab
        return SidePanelState(tabs: first.map { [$0] } ?? [], active: first, isShrunk: preferences.sidePanelStart == .shrunk)
    }

    /// Panelin şeridinde görünen sekmeler; ayrı penceredekiler hariç. Tarayıcının sayfaları tek tek ayrılır, sekmesi kalır.
    func dockedTabs(of project: Project) -> [SideTab] {
        side(of: project).tabs.filter { !isDetached($0, in: project.id) }
    }

    func isDetached(_ tab: SideTab, in projectID: Project.ID) -> Bool {
        sideWindows.contains { $0.projectID == projectID && $0.tab == tab && $0.page == nil }
    }

    func isSideExpanded(_ project: Project) -> Bool {
        expandedSides.contains(project.id) && !side(of: project).isShrunk
    }

    /// Panelde o an görünen sekme; panel küçükse ya da seçim ekranı açıksa `nil`.
    func visibleSideTab(of project: Project) -> SideTab? {
        let side = side(of: project)
        guard !side.isShrunk, let active = side.active, !isDetached(active, in: project.id) else { return nil }
        return active
    }

    private func changeSide(of projectID: Project.ID, _ change: (inout SidePanelState) -> Void) {
        guard let index = state.projects.firstIndex(where: { $0.id == projectID }) else { return }
        let old = side(of: state.projects[index])
        var side = old
        change(&side)
        if side.isShrunk { expandedSides.remove(projectID) }
        guard side != old else { return }
        state.projects[index].side = side
        markSeenIfFrontmost()
        save()
    }

    /// Sekmeyi açar ve gösterir. Ayrı penceredeyse orada kalır.
    func openSideTab(_ tab: SideTab, for projectID: Project.ID) {
        if let platform = tab.platform, let id = tab.deviceID { chooseDevice(id, platform, for: projectID) }
        guard !isDetached(tab, in: projectID) else { return }
        changeSide(of: projectID) { $0.open(tab) }
        focusedSideSession = tab.sessionID
        markSeenIfFrontmost()
    }

    /// Kısayollar: sekme görünüyorsa paneli küçültür, değilse sekmeyi açar.
    func toggleSideTab(_ tab: SideTab) {
        guard let project = selectedProject else { return }
        if visibleSideTab(of: project)?.choice == tab.choice {
            setSideShrunk(true, for: project.id)
        } else if let platform = tab.platform, tab.deviceID == nil {
            openSideTab(deviceTab(platform, in: project), for: project.id)
        } else {
            openSideTab(tab, for: project.id)
        }
    }

    /// Sekmeyi panelden çıkarır. Oturum sekmesi kapanmaz, ana alana döner; kapatmak için `requestClose` kullanılır.
    func closeSideTab(_ tab: SideTab, for projectID: Project.ID) {
        // Tarayıcının ayrı penceredeki sayfaları açık kalır.
        sideWindows.removeAll { $0.projectID == projectID && $0.tab == tab && $0.page == nil }
        changeSide(of: projectID) { $0.remove(tab) }
        // Projenin cihazı kapanan sekmedekiyse ve başka cihaz sekmesi kaldıysa artık odur.
        if let platform = tab.platform, let project = state.projects.first(where: { $0.id == projectID }), project.deviceIDs?[platform.rawValue] == tab.deviceID {
            let side = side(of: project), rest = side.tabs.filter { $0.platform == platform && $0.deviceID != nil }
            if let id = (rest.first { $0 == side.active } ?? rest.last)?.deviceID { chooseDevice(id, platform, for: projectID) }
        }
        reselectActive(in: projectID)
    }

    func setSideShrunk(_ shrunk: Bool, for projectID: Project.ID) {
        changeSide(of: projectID) { $0.isShrunk = shrunk }
    }

    func toggleSide() {
        guard let project = selectedProject else { return }
        setSideShrunk(!side(of: project).isShrunk, for: project.id)
    }

    /// Paneli oturumun yerini kaplayacak kadar genişletir ya da eski genişliğine döndürür.
    func toggleSideExpanded() {
        guard let project = selectedProject else { return }
        if isSideExpanded(project) {
            expandedSides.remove(project.id)
        } else {
            setSideShrunk(false, for: project.id)
            expandedSides.insert(project.id)
        }
        markSeenIfFrontmost()
    }

    /// Sekmeyi ayrı pencereye alır. Panelde başka sekme kalmazsa panel küçülür.
    func detachSideTab(_ tab: SideTab, page: UUID? = nil, for projectID: Project.ID, remainingPages: Int = 0) {
        guard let project = state.projects.first(where: { $0.id == projectID }), side(of: project).tabs.contains(tab) else { return }
        let window = SideWindow(projectID: projectID, tab: tab, page: page)
        guard !sideWindows.contains(window) else { return }
        sideWindows.append(window)
        expandedSides.remove(projectID)
        // Tarayıcının başka sayfası panelde kaldıysa sekmesi de kalır.
        let docked = dockedTabs(of: project).filter { $0 != tab || (page != nil && remainingPages > 0) }
        changeSide(of: projectID) { side in
            if docked.isEmpty { side.isShrunk = true } else if !docked.contains(tab), side.active == tab { side.active = docked.last }
        }
        if let id = tab.sessionID { started.insert(id) }
    }

    /// Penceredeki sekmeyi panele geri alır ve seçer.
    func dockSideWindow(_ window: SideWindow) {
        guard let index = sideWindows.firstIndex(of: window) else { return }
        sideWindows.remove(at: index)
        changeSide(of: window.projectID) { $0.open(window.tab) }
    }

    /// Kapanan bir tarayıcı sayfasının penceresini kaldırır.
    func forgetSidePage(_ page: UUID) {
        sideWindows.removeAll { $0.page == page }
    }

    /// Geçmişte seçilen bir commit'in dosyası; Değişiklikler sekmesi kapatılana kadar bunun farkını gösterir.
    struct CommitFile: Equatable, Sendable {
        var file: ChangedFile
        var detail: CommitDetail
        var directory: String
        /// Dosya tek bir commit'in değilse (gelen commit'ler, karşılaştırma) alt başlık.
        var caption: String?
    }

    private(set) var commitFiles: [Project.ID: CommitFile] = [:]

    func showCommitFile(_ file: CommitFile?, for projectID: Project.ID) {
        commitFiles[projectID] = file
        if file != nil { openSideTab(.changes, for: projectID) }
    }

    /// Değişiklikler sekmesinde açılması istenen dosya; sekme okuyunca temizler.
    private(set) var requestedChanges: [Project.ID: String] = [:]

    func showChange(_ path: String, for projectID: Project.ID) {
        commitFiles[projectID] = nil
        requestedChanges[projectID] = path
        openSideTab(.changes, for: projectID)
    }

    func takeRequestedChange(for projectID: Project.ID) -> String? { requestedChanges.removeValue(forKey: projectID) }

    // MARK: Çalıştır komutu

    func runCommand(_ platform: DevicePlatform, for project: Project) -> String? { project.runCommands?[platform.rawValue] }

    /// Boş komut elle yazılanı siler; projede bulunan komuta dönülür.
    func setRunCommand(_ command: String, _ platform: DevicePlatform, for projectID: Project.ID) {
        guard let index = state.projects.firstIndex(where: { $0.id == projectID }) else { return }
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        var commands = state.projects[index].runCommands ?? [:]
        commands[platform.rawValue] = trimmed.isEmpty ? nil : trimmed
        state.projects[index].runCommands = commands.isEmpty ? nil : commands
        save()
    }

    // MARK: Cihaz sekmeleri

    func chooseDevice(_ device: VirtualDevice, for projectID: Project.ID) { chooseDevice(device.id, device.platform, for: projectID) }

    private func chooseDevice(_ id: VirtualDevice.ID, _ platform: DevicePlatform, for projectID: Project.ID) {
        guard let index = state.projects.firstIndex(where: { $0.id == projectID }), state.projects[index].deviceIDs?[platform.rawValue] != id else { return }
        state.projects[index].deviceIDs = (state.projects[index].deviceIDs ?? [:]).merging([platform.rawValue: id]) { $1 }
        save()
    }

    /// Projenin cihazları: sekmesi açık olanlar ve son seçilen.
    func deviceIDs(_ platform: DevicePlatform, of project: Project) -> Set<VirtualDevice.ID> {
        let open = side(of: project).tabs.filter { $0.platform == platform }.compactMap(\.deviceID)
        return Set(open + [project.deviceIDs?[platform.rawValue]].compactMap(\.self))
    }

    /// Kısayolun açacağı cihaz sekmesi: görünen, yoksa projenin son seçilen cihazınınki, o da yoksa seçim soran sekme.
    func deviceTab(_ platform: DevicePlatform, in project: Project) -> SideTab {
        let side = side(of: project), docked = dockedTabs(of: project).filter { $0.platform == platform }
        let chosen = project.deviceIDs?[platform.rawValue].map { SideTab.device(platform, $0) }
        return docked.first { $0 == side.active } ?? docked.first { $0 == chosen } ?? docked.last ?? chosen ?? .device(platform)
    }

    /// Cihazı kendi sekmesinde gösterir. Zaten sekmesi varsa ona geçilir.
    /// - origin: cihazın seçildiği sekme. Yenisi onun yanına gelir; ayrı penceredeyse yenisi de pencerede açılır.
    /// - replacing: yeni sekme `origin`in yerine geçer. Seçim soran sekmenin yerine her zaman geçer.
    func showDevice(_ device: VirtualDevice, from origin: SideTab? = nil, replacing: Bool = false, in projectID: Project.ID) {
        guard let project = state.projects.first(where: { $0.id == projectID }) else { return }
        let tab = SideTab.device(device.platform, device.id), empty = SideTab.device(device.platform)
        let tabs = side(of: project).tabs, isOpen = tabs.contains(tab)
        let origin = origin ?? (tabs.contains(empty) ? empty : nil)
        if let origin, origin == empty || (replacing && !isOpen) {
            let window = sideWindows.firstIndex { $0.projectID == projectID && $0.tab == origin && $0.page == nil }
            changeSide(of: projectID) { $0.replace(origin, with: tab) }
            if let window { if isOpen { sideWindows.remove(at: window) } else { sideWindows[window].tab = tab } }
        } else if !isOpen {
            changeSide(of: projectID) { $0.insert(tab, after: origin) }
            if let origin, isDetached(origin, in: projectID) { detachSideTab(tab, for: projectID) }
        }
        openSideTab(tab, for: projectID)
    }

    /// Bu cihazı kullanan başka bir proje.
    func otherProject(using device: VirtualDevice, than projectID: Project.ID) -> Project? {
        state.projects.first { $0.id != projectID && deviceIDs(device.platform, of: $0).contains(device.id) }
    }

    /// Çalıştır düğmesinin açtığı terminaller, cihaz başına bir tane. Diske yazılmaz.
    private(set) var runSessions: [Project.ID: [VirtualDevice.ID: Session.ID]] = [:]

    /// Komutu yan panelde yeni bir terminalde çalıştırır; aynı cihazdaki önceki çalıştırmanın terminali kapanır, öteki
    /// cihazlarınki sürer. Görünen sekme değişmez.
    func run(_ command: String, on deviceID: VirtualDevice.ID, in projectID: Project.ID) {
        if let old = runSessions[projectID]?[deviceID], project(containing: old) != nil { closeSession(old) }
        guard let id = addSideTerminal(to: projectID, selects: false) else { return }
        runSessions[projectID, default: [:]][deviceID] = id
        // Kabuk açılış dosyalarını okumadan yazılan komut kaybolabilir.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard let self, isRunning(id) else { return }
            enqueue(InputRequest(text: command, submit: true), for: id)
        }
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
    func setOpenFiles(_ paths: [String], active: String?, for projectID: Project.ID) {
        guard let index = state.projects.firstIndex(where: { $0.id == projectID }) else { return }
        let open = paths.isEmpty ? nil : paths
        guard state.projects[index].openFiles != open || state.projects[index].activeFile != active else { return }
        state.projects[index].openFiles = open
        state.projects[index].activeFile = active
        save()
    }

    func directory(of session: Session, in project: Project) -> String {
        session.worktreePath ?? project.path
    }

    /// Git bilgisinin okunacağı klasör: Claude oturum sırasında başka bir worktree'ye geçtiyse orası. Konuşma kaydı ve sekmenin
    /// yeniden açılışı `directory(of:in:)` ile bulunur; onlar sekmenin açıldığı klasöre bağlıdır.
    func gitDirectory(of session: Session, in project: Project) -> String {
        movedDirectories[session.id] ?? directory(of: session, in: project)
    }

    /// Alt klasöre ya da başka bir repoya geçiş sayılmaz: sekme hâlâ kendi çalışma kopyasını gösterir.
    private func follow(_ current: String, of session: Session, in project: Project) {
        let home = directory(of: session, in: project)
        var moved: String?
        if let root = GitService.workTreeRoot(of: current), let own = GitService.workTreeRoot(of: home), root != own,
           GitService.repositoryKey(of: root) == GitService.repositoryKey(of: own) { moved = root }
        if movedDirectories[session.id] != moved { movedDirectories[session.id] = moved }
    }

    func project(containing sessionID: Session.ID) -> Project? {
        state.projects.first { $0.sessions.contains { $0.id == sessionID } }
    }

    // MARK: Yandaki oturumlar

    /// Klavye odağını alacak yandaki oturum. `nil`: odak ana alandaki etkin oturumdadır.
    private(set) var focusedSideSession: Session.ID?

    /// Ana alandaki sekmeler: yan panele alınanlar hariç.
    func mainSessions(of project: Project) -> [Session] {
        let tabs = side(of: project).tabs
        return project.sessions.filter { !tabs.contains(.session($0.id)) }
    }

    /// Seçili projede yan panelde o an görünen oturum.
    var sideSession: Session? {
        guard let project = selectedProject, let id = visibleSideTab(of: project)?.sessionID else { return nil }
        return project.sessions.first { $0.id == id }
    }

    /// Oturumu yan panele alır. Ana alanda en az bir oturum kalır.
    func moveToSide(_ sessionID: Session.ID) {
        guard let project = project(containing: sessionID) else { return }
        let main = mainSessions(of: project)
        guard main.contains(where: { $0.id == sessionID }), main.count > 1 else { return }
        started.insert(sessionID)
        openSideTab(.session(sessionID), for: project.id)
        reselectActive(in: project.id, near: main.firstIndex { $0.id == sessionID } ?? 0)
    }

    /// Yandaki oturumu ana alana alır ve seçer.
    func returnToMain(_ sessionID: Session.ID) {
        guard let project = project(containing: sessionID) else { return }
        closeSideTab(.session(sessionID), for: project.id)
        selectSession(sessionID, in: project.id)
    }

    /// ⌘\\: yanda bir oturum görünüyorsa ana alana döner; yoksa etkin sekmeden sonraki oturum yana alınır.
    func toggleSideSession() {
        guard let project = selectedProject else { return }
        if let session = sideSession { return returnToMain(session.id) }
        let main = mainSessions(of: project)
        guard main.count > 1, let position = main.firstIndex(where: { $0.id == project.selectedSessionID }) else { return }
        moveToSide(main[(position + 1) % main.count].id)
    }

    /// Yan panelde yeni bir terminal açar; ana alandaki seçim değişmez.
    @discardableResult
    func addSideTerminal(to projectID: Project.ID? = nil, selects: Bool = true) -> Session.ID? {
        guard let index = state.projects.firstIndex(where: { $0.id == projectID ?? state.selectedProjectID }) else { return nil }
        let session = Session(kind: .shell, accountID: account(for: state.projects[index]).id)
        state.projects[index].sessions.append(session)
        started.insert(session.id)
        changeSide(of: state.projects[index].id) { side in
            if selects { side.open(.session(session.id)) } else { side.tabs.append(.session(session.id)) }
        }
        if selects { focusedSideSession = session.id }
        return session.id
    }

    /// Ana alanda seçili sekme kalmadıysa (kapandı ya da yana alındı) komşusunu seçer.
    private func reselectActive(in projectID: Project.ID, near position: Int = 0) {
        guard let index = state.projects.firstIndex(where: { $0.id == projectID }) else { return }
        let main = mainSessions(of: state.projects[index])
        guard !main.contains(where: { $0.id == state.projects[index].selectedSessionID }) else { return }
        state.projects[index].selectedSessionID = main.isEmpty ? nil : main[min(position, main.count - 1)].id
        startSelected()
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
        case .working: parts.append(String(localized: "Claude bu sekmede hâlâ çalışıyor; süreç sonlanır."))
        case .waiting: parts.append(String(localized: "Claude bu sekmede yanıtını bekliyor; süreç sonlanır."))
        case .idle, .done: break
        }
        if let path = session.worktreePath {
            parts.append(String(localized: "Çalışma kopyası (\(path)) ve \(session.branch ?? "") dalı silinmez, yerinde kalır. Sonradan dönmek için o klasörü proje olarak ekleyebilirsin."))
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
        guard ClaudeOption.models.contains(model) || ClaudeOption.versions.contains(model), canSendCommand(to: sessionID) else { return }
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
        return String(localized: "\(busy) sekmede Claude çalışıyor ya da yanıtını bekliyor. Çıkarsan o turlar yarıda kalır; konuşmalar kaybolmaz, uygulama yeniden açılınca sürer.")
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
        state.accounts.first { $0.id == id } ?? state.accounts.first(where: \.isDefault) ?? Account(name: Self.defaultAccountName)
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

    // MARK: Uzak projeler

    var remoteProjects: [RemoteProjectLink] { state.remoteProjects }
    var selectedRemote: RemoteProjectLink? { state.remoteProjects.first { $0.id == selectedRemoteID } }

    func isRemoteProjectAdded(_ id: RemoteProjectLink.ID) -> Bool { state.remoteProjects.contains { $0.id == id } }

    /// Başka Mac'teki projeyi kenar çubuğuna ekler ya da çıkarır; oradaki projeye ve sekmelerine dokunulmaz.
    func toggleRemoteProject(_ link: RemoteProjectLink) {
        if let index = state.remoteProjects.firstIndex(where: { $0.id == link.id }) {
            state.remoteProjects.remove(at: index)
            if selectedRemoteID == link.id { selectedRemoteID = nil }
        } else {
            state.remoteProjects.append(link)
            selectedRemoteID = link.id
        }
        save()
    }

    func toggleRemoteChanges(_ id: RemoteProjectLink.ID) {
        if remoteChangesShown.remove(id) == nil { remoteChangesShown.insert(id) }
    }

    /// Mac'ten gelen yeni ad ve yol kaydedilir; proje orada yeniden adlandırılmış olabilir.
    func refreshRemoteProjects(host: String, projects: [RemoteProject]) {
        var changed = false
        for index in state.remoteProjects.indices where state.remoteProjects[index].host == host {
            guard let project = projects.first(where: { $0.id == state.remoteProjects[index].projectID }) else { continue }
            let conversations = project.sessions.filter { $0.isRunning && $0.isClaude }.compactMap(\.conversationID)
            let current = state.remoteProjects[index]
            guard project.name != current.name || project.path != current.path || conversations != (current.conversations ?? []) else { continue }
            state.remoteProjects[index].name = project.name
            state.remoteProjects[index].path = project.path
            state.remoteProjects[index].conversations = conversations
            changed = true
        }
        if changed { save() }
    }

    /// O Mac'te açık olan Claude konuşmalarından kaydı bu Mac'te de bulunanlar. Kaydı eşitlenmemiş konuşma burada
    /// sürdürülemez; Claude haber vermeden boş bir konuşma açardı.
    func resumableConversations(of link: RemoteProjectLink) -> [String] {
        let configDir = account(forPath: link.path).configDir
        let home = FileManager.default.homeDirectoryForCurrentUser
        return (link.conversations ?? []).filter { HistoryReader.exists(id: $0, projectPath: link.path, configDir: configDir, home: home) }
    }

    /// Bağlantı yokken uzak projeye bu Mac'teki kopyadan devam eder: aynı klasör yerel proje olarak açılır ve o Mac'te
    /// açık olan, kaydı bu Mac'te bulunan Claude konuşmaları burada sürdürülür. Klasör bu Mac'te yoksa `nil`.
    @discardableResult
    func continueLocally(_ linkID: RemoteProjectLink.ID) -> Project.ID? {
        guard let index = state.remoteProjects.firstIndex(where: { $0.id == linkID }) else { return nil }
        let link = state.remoteProjects[index]
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: link.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        let projectID = addProject(at: URL(filePath: link.path))
        state.remoteProjects[index].localProjectID = projectID
        let conversations = resumableConversations(of: link)
        state.remoteProjects[index].localSessionIDs = conversations.isEmpty
            ? [addSession(.claude, to: projectID)].compactMap(\.self)
            : conversations.compactMap { addSession(.claude, to: projectID, conversationID: $0) }
        selectProject(projectID)
        save()
        return projectID
    }

    /// Uzak proje için bu Mac'te açılmış ve hâlâ duran sekmeler. Kullanıcının o projede kendi açtığı sekmeler girmez.
    private func continuedSessions(_ link: RemoteProjectLink) -> [Session] {
        guard let localID = link.localProjectID, let project = state.projects.first(where: { $0.id == localID }) else { return [] }
        let own = Set(link.localSessionIDs ?? [])
        return project.sessions.filter { own.contains($0.id) }
    }

    /// Bu Mac'te sürdürülen konuşmalar.
    func continuedConversations(_ linkID: RemoteProjectLink.ID) -> [String] {
        guard let link = state.remoteProjects.first(where: { $0.id == linkID }) else { return [] }
        return continuedSessions(link).filter { $0.kind == .claude }.map { conversationID(of: $0) }
    }

    /// Bu Mac'te sürdürülen yerel sekmeler kapanır; konuşmalar o Mac'te sürer. `keeping` konuşmalarının sekmeleri açık
    /// kalır (oradaki Claude yeniden başlatılamadı). Kapatılan Claude sekmelerinin konuşmaları döner.
    @discardableResult
    func returnToRemote(_ linkID: RemoteProjectLink.ID, keeping: Set<String> = []) -> [String] {
        guard let index = state.remoteProjects.firstIndex(where: { $0.id == linkID }) else { return [] }
        var conversations: [String] = []
        var remaining: [Session.ID] = []
        for session in continuedSessions(state.remoteProjects[index]) {
            let conversation = conversationID(of: session)
            if keeping.contains(conversation) {
                remaining.append(session.id)
                continue
            }
            if session.kind == .claude { conversations.append(conversation) }
            closeSession(session.id)
        }
        state.remoteProjects[index].localSessionIDs = remaining.isEmpty ? nil : remaining
        if remaining.isEmpty { state.remoteProjects[index].localProjectID = nil }
        selectedRemoteID = linkID
        save()
        return conversations
    }

    /// Eve dönmeden önce kullanıcıya söylenmesi gereken şey: burada sürdürülen Claude hâlâ çalışıyor. Yoksa `nil`.
    func returnWarning(_ linkID: RemoteProjectLink.ID) -> String? {
        guard let link = state.remoteProjects.first(where: { $0.id == linkID }) else { return nil }
        let statuses = continuedSessions(link).map { status(of: $0.id) }
        if statuses.contains(.working) { return String(localized: "Claude bu Mac'te hâlâ çalışıyor; dönünce süreç sonlanır ve yaptığı iş yarıda kalır.") }
        let isWaiting = statuses.contains { if case .waiting = $0 { true } else { false } }
        return isWaiting ? String(localized: "Claude bu Mac'te yanıtını bekliyor; dönünce süreç sonlanır.") : nil
    }

    /// Bu Mac'te uzak proje için açılan sekmelerden çalışan var mı.
    func hasLocalContinuation(_ link: RemoteProjectLink) -> Bool {
        continuedSessions(link).contains { isRunning($0.id) }
    }

    /// Eşleştirmesi kaldırılan Mac'in projeleri kenar çubuğundan çıkar.
    func removeRemoteProjects(host: String) {
        guard state.remoteProjects.contains(where: { $0.host == host }) else { return }
        state.remoteProjects.removeAll { $0.host == host }
        if selectedRemote == nil { selectedRemoteID = nil }
        save()
    }

    func removeProject(_ id: Project.ID) {
        guard let index = state.projects.firstIndex(where: { $0.id == id }) else { return }
        for session in state.projects[index].sessions { forget(session.id) }
        state.projects.remove(at: index)
        sideWindows.removeAll { $0.projectID == id }
        expandedSides.remove(id)
        commitFiles[id] = nil
        runSessions[id] = nil
        if state.selectedProjectID == id { state.selectedProjectID = state.projects.first?.id }
        startSelected()
        markSeenIfFrontmost()
        save()
    }

    func selectProject(_ id: Project.ID) {
        guard state.projects.contains(where: { $0.id == id }) else { return }
        if state.selectedProjectID != id { applySideStart(to: id) }
        state.selectedProjectID = id
        showsOverview = false
        selectedRemoteID = nil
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

    // MARK: Kenar çubuğunun sırası

    /// Projelerin sırasını değiştirir; sekmeler çalışmayı sürdürür.
    func arrangeProjects(_ change: (inout [Project]) -> Void) {
        var projects = state.projects
        change(&projects)
        guard projects != state.projects else { return }
        state.projects = projects
        save()
    }

    /// Projenin sekmelerinin sırasını değiştirir. Sekmeler projeler arasında taşınmaz.
    func arrangeSessions(of id: Project.ID, _ change: (inout [Session]) -> Void) {
        guard let index = state.projects.firstIndex(where: { $0.id == id }) else { return }
        var sessions = state.projects[index].sessions
        change(&sessions)
        guard sessions != state.projects[index].sessions else { return }
        state.projects[index].sessions = sessions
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
        selectedRemoteID = nil
        if kind == .claude, let prompt = initialPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
            initialPrompts[session.id] = prompt
        }
        started.insert(session.id)
        // Yeni oturum genişletilmiş panelin arkasında kalmasın.
        expandedSides.remove(id)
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
        // Yandaki oturum yerinde gösterilir; ana alandaki seçim değişmez.
        if side(of: state.projects[index]).tabs.contains(.session(sessionID)) {
            openSideTab(.session(sessionID), for: projectID)
        } else {
            state.projects[index].selectedSessionID = sessionID
            expandedSides.remove(projectID)
            focusedSideSession = nil
        }
        // Başka yerden (genel bakış, bildirim, kısayol) gidilen sekme gizli kalmaz.
        state.projects[index].isCollapsed = nil
        state.selectedProjectID = projectID
        showsOverview = false
        selectedRemoteID = nil
        started.insert(sessionID)
        markSeenIfFrontmost()
        save()
    }

    func closeSession(_ sessionID: Session.ID) {
        guard let index = state.projects.firstIndex(where: { $0.sessions.contains { $0.id == sessionID } }),
              let position = state.projects[index].sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        let mainPosition = mainSessions(of: state.projects[index]).firstIndex { $0.id == sessionID }
        state.projects[index].sessions.remove(at: position)
        sideWindows.removeAll { $0.tab == .session(sessionID) }
        changeSide(of: state.projects[index].id) { $0.remove(.session(sessionID)) }
        if sessionPendingClose == sessionID { sessionPendingClose = nil }
        forget(sessionID)
        if state.projects[index].selectedSessionID == sessionID {
            let sessions = mainSessions(of: state.projects[index])
            state.projects[index].selectedSessionID = sessions.isEmpty ? nil : sessions[min(mainPosition ?? 0, sessions.count - 1)].id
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

    /// Çalışma kopyasını açar: orada açık bir sekme varsa ona gider, yoksa seçili projede yeni bir sekme açar.
    func openWorktree(_ tree: GitWorktree, kind: Session.Kind? = nil) {
        if kind == nil, let open = gitPlace(for: tree.path), let session = open.session {
            selectProject(open.project.id)
            selectSession(session.id, in: open.project.id)
            return
        }
        let isProject = selectedProject?.path == tree.path
        addSession(kind ?? .shell, worktreePath: isProject ? nil : tree.path, branch: isProject ? nil : tree.branch)
    }

    /// Bildirimin gösterdiği çalışma kopyasını Git alanında açar; gerekirse projesine ve sekmesine geçer.
    func showGit(in directory: String) {
        if let place = gitPlace(for: directory) {
            selectProject(place.project.id)
            if let session = place.session { selectSession(session.id, in: place.project.id) }
        } else {
            addSession(.shell, worktreePath: directory)
        }
        if selectedProject?.showsHistory != true { toggleHistory() }
    }

    /// Verilen çalışma kopyasını gösterebilecek proje ve sekme. Seçili proje önce gelir. Klasörü repo olmayan proje, altındaki
    /// repoların hepsini gösterir.
    func gitPlace(for directory: String) -> (project: Project, session: Session?)? {
        let target = GitService.workTreeRoot(of: directory) ?? directory
        let ordered = projects.filter { $0.id == selectedProjectID } + projects.filter { $0.id != selectedProjectID }
        for project in ordered {
            if let session = mainSessions(of: project).first(where: { GitService.workTreeRoot(of: self.gitDirectory(of: $0, in: project)) == target }) { return (project, session) }
        }
        let project = ordered.first { project in
            if let root = GitService.workTreeRoot(of: project.path) { return root == target }
            let parent = URL(filePath: project.path, directoryHint: .isDirectory).resolvingSymlinksInPath().path(percentEncoded: false)
            return target.hasPrefix(parent.hasSuffix("/") ? parent : parent + "/")
        }
        return project.map { ($0, nil) }
    }

    /// Bu klasörün çalışma kopyasında, hangi proje ve sekmede olursa olsun, bir Claude çalışıyor mu. Aynı repo'nun başka bir
    /// worktree'sinde çalışan Claude sayılmaz. Repo olmayan bir üst klasörde çalışan Claude altındaki repolara dokunabilir.
    func isClaudeWorking(in directory: String) -> Bool {
        let working = Set(liveSessions.filter { status(of: $0.session.id) == .working }.map { self.gitDirectory(of: $0.session, in: $0.project) })
        guard !working.isEmpty else { return false }
        let target = GitService.workTreeRoot(of: directory) ?? directory
        return working.contains { place in
            if let root = GitService.workTreeRoot(of: place) { return root == target }
            let parent = URL(filePath: place, directoryHint: .isDirectory).resolvingSymlinksInPath().path(percentEncoded: false)
            return target == place || target.hasPrefix(parent.hasSuffix("/") ? parent : parent + "/")
        }
    }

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
        if let current = event.directory { follow(current, of: session, in: project) }
        if event.name == .sessionEnd { movedDirectories[session.id] = nil }
        // Sekme, Claude'un o an açık tuttuğu konuşmayı izler: /clear ya da /resume sonrasında yeniden açılış doğru konuşmaya döner.
        if event.name == .sessionStart, let current = event.claudeSessionID, current != conversationID(of: session) {
            update(session.id) {
                $0.conversationID = current
                // Başka hesaba taşınan konuşmayı Claude Code yeni kimlikli bir dalda sürdürür: konuşma aynıdır, ad da kalır.
                if !movedConversations.contains(session.id) || event.source == "clear" { $0.summary = nil }
            }
        }
        if event.name == .userPromptSubmit || event.source == "clear" { movedConversations.remove(session.id) }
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
        isAppActive && !coversProject && (isShowingActive && activeSession?.id == sessionID || sideSession?.id == sessionID
            || sideWindows.contains { $0.tab == .session(sessionID) })
    }

    /// Yan panel genişletilmişken ana alandaki oturum ekranda değildir.
    private var isShowingActive: Bool { selectedProject.map { !isSideExpanded($0) } ?? true }

    private func markSeenIfFrontmost() {
        for session in [activeSession, sideSession].compactMap(\.self) where isFrontmost(session.id) {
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
                errorMessage = String(localized: "Claude bu sekmede çalışıyor. Tur bitince \(target.name) hesabına geçebilirsin; şimdi kopyalanan konuşma yarım kalırdı.")
                return nil
            }
            guard transfer(session, in: project, to: target, home: home) else { return nil }
        }
        guard let new = addSession(.claude, to: project.id, account: accountID, conversationID: conversation,
                                   worktreePath: session.worktreePath, branch: session.branch) else { return nil }
        update(new) {
            if $0.name == nil { $0.name = session.name }
            if !isOpen {
                $0.summary = session.summary
                $0.isPinned = session.isPinned
            }
        }
        if !isOpen { movedConversations.insert(new) }
        if !isOpen, let draft = draft?.trimmingCharacters(in: .whitespacesAndNewlines), !draft.isEmpty { drafts[new] = draft }
        if moveProject, account(for: project).id == old.id { setAccount(accountID, for: project.id) }
        let position = project.sessions.firstIndex { $0.id == sessionID }
        let wasAside = side(of: project).tabs.contains(.session(sessionID))
        closeSession(sessionID)
        // Yeni sekme eskisinin yerine geçer; listenin sonuna düşmez. Konuşma zaten açıksa o sekmenin yeri korunur.
        if !isOpen, let position, let index = state.projects.firstIndex(where: { $0.id == project.id }),
           let current = state.projects[index].sessions.firstIndex(where: { $0.id == new }) {
            let moved = state.projects[index].sessions.remove(at: current)
            state.projects[index].sessions.insert(moved, at: min(position, state.projects[index].sessions.count))
        }
        if wasAside { moveToSide(new) } else { selectSession(new, in: project.id) }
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
            movedConversations.remove(sessionID)
        } else {
            let conversation = conversationID(of: session)
            if project.sessions.contains(where: { $0.id != sessionID && conversationID(of: $0) == conversation && account($0.accountID).id == accountID }) {
                errorMessage = String(localized: "Bu konuşma \(target.name) hesabıyla başka bir sekmede zaten açık. Sekme olduğu gibi bırakıldı.")
                return false
            }
            // Kesilen turda Claude o an yazıyor olabilir: yarım kalmış son satır kopyalanmaz.
            guard transfer(session, in: project, to: target, wholeLinesOnly: busy, home: home) else { return false }
            update(sessionID) { $0.accountID = accountID }
            movedConversations.insert(sessionID)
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
    /// Konuşması başka hesaba taşınan ve orada henüz ileti yazılmamış sekmeler. Diske yazılmaz.
    private var movedConversations: Set<Session.ID> = []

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
                errorMessage = String(localized: "\(target.name) hesabında bu konuşmanın farklı ilerlemiş bir sürümü vardı. Üzerine yazmadan önce yedeği alındı:\n\(backup.path(percentEncoded: false).abbreviatingHome)")
            }
            return true
        } catch {
            errorMessage = String(localized: "Konuşma \(target.name) hesabına kopyalanamadı: \(error.localizedDescription)\nSekme olduğu gibi duruyor.")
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

    /// Sekmeyi izleyen cihazın adı (telefon ya da başka bir Mac); boşsa bilinmiyor.
    private(set) var remoteViewers: [Session.ID: String] = [:]

    func setRemoteFit(_ fit: TerminalFit?, for sessionID: Session.ID, viewer: String? = nil) {
        if remoteFits[sessionID] != fit { remoteFits[sessionID] = fit }
        let viewer = fit == nil ? nil : viewer?.trimmingCharacters(in: .whitespacesAndNewlines)
        if remoteViewers[sessionID] != viewer { remoteViewers[sessionID] = viewer }
        // Telefon sekmeden çıkınca Mac'teki tercih de biter: bir sonraki izlemede terminal yine telefona sığar.
        if fit == nil { remoteFitsIgnored.remove(sessionID) }
    }

    /// İzlenirken Mac'te "Bu Mac'in boyutuna dön" denen sekmeler: izleyenin istediği boyut uygulanmaz.
    private(set) var remoteFitsIgnored: Set<Session.ID> = []

    /// Terminale uygulanacak telefon boyutu; Mac boyutu seçildiyse yok.
    func appliedRemoteFit(for sessionID: Session.ID) -> TerminalFit? {
        remoteFitsIgnored.contains(sessionID) ? nil : remoteFits[sessionID]
    }

    func setRemoteFitIgnored(_ ignored: Bool, for sessionID: Session.ID) {
        guard remoteFits[sessionID] != nil else { return }
        if ignored { remoteFitsIgnored.insert(sessionID) } else { remoteFitsIgnored.remove(sessionID) }
    }

    /// Adı değiştirilen sekme.
    var sessionRenaming: Session.ID?

    /// Sekmeye kullanıcının verdiği adı yazar; boş ad sekmeyi kendiliğinden belirlenen adına döndürür.
    func rename(_ sessionID: Session.ID, to name: String) {
        let line = name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80).trimmingCharacters(in: .whitespaces)
        update(sessionID) { $0.name = line.isEmpty ? nil : line }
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
        movedDirectories[sessionID] = nil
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
        movedDirectories[sessionID] = nil
        initialPrompts[sessionID] = nil
        generations[sessionID, default: 0] += 1
    }

    // MARK: İç

    private func startSelected() {
        if let session = activeSession { started.insert(session.id) }
    }

    private func forget(_ sessionID: Session.ID) {
        movedConversations.remove(sessionID)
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
        movedDirectories[sessionID] = nil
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
