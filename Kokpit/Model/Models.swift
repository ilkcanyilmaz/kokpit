import Foundation

/// Bir Claude Code hesabı. Her hesap kendi yapılandırma klasöründe çalışır; giriş bilgisi uygulamada tutulmaz.
struct Account: Identifiable, Codable, Hashable, Sendable {
    enum Tint: String, Codable, CaseIterable, Sendable {
        case purple, teal, orange, pink, blue, green, red, yellow, lime, slate
    }

    var id = UUID()
    var name: String
    /// `nil`: Claude Code'un kendi varsayılan klasörü (`~/.claude`).
    var configDir: String?
    var tint: Tint = .purple
    /// Hesap değiştirme önerilerine katılıyor mu. `nil`: katılıyor (eski dosyalarda alan yok).
    var offersSwitch: Bool?
    /// Klasör kuralı: hesabı elle seçilmemiş bir proje bu klasörlerden birinin altındaysa bu hesabı kullanır.
    /// `nil`: kural yok (eski dosyalarda alan yok).
    var folders: [String]?

    var isDefault: Bool { configDir == nil }
    /// Kapalıysa bu hesabın sekmelerinde öneri çıkmaz ve hesap başka sekmelere hedef olarak önerilmez.
    var joinsSwitching: Bool { offersSwitch ?? true }

    /// Yolu kapsayan en derin kural klasörünün hesabı; hiçbir kural uymazsa `nil`.
    /// Klasör yalnızca tam yol parçası olarak eşleşir: `~/Projects/is` kuralı `~/Projects/is2`'yi kapsamaz.
    static func matching(path: String, in accounts: [Account]) -> Account? {
        let target = normalizedFolder(path)
        var best: (account: Account, depth: Int)?
        for account in accounts {
            for folder in account.folders ?? [] {
                let base = normalizedFolder(folder)
                guard target == base || target.hasPrefix(base == "/" ? "/" : base + "/") else { continue }
                if base.count > best?.depth ?? -1 { best = (account, base.count) }
            }
        }
        return best?.account
    }

    /// Kural klasörünün saklanan hali: `~` açılır, `..` ve sondaki `/` atılır.
    static func normalizedFolder(_ path: String) -> String {
        let standardized = (path as NSString).standardizingPath
        return standardized.count > 1 && standardized.hasSuffix("/") ? String(standardized.dropLast()) : standardized
    }
}

/// Claude sekmesinin gösterimi: terminalin kendisi ya da konuşmanın yerel metin hali.
enum SessionViewMode: String, Codable, Sendable, CaseIterable {
    case terminal
    case chat

    var label: String {
        switch self {
        case .terminal: "Terminal"
        case .chat: String(localized: "Konuşma")
        }
    }
}

struct Session: Identifiable, Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case claude
        case shell
    }

    var id = UUID()
    var kind: Kind
    /// Sekme açılırken sabitlenir; hesap değişince sekme yeni hesapla yeniden başlatılır.
    var accountID: Account.ID?
    /// Geçmişten açılan sekmede sürdürülen Claude Code konuşması. `nil`: konuşmanın kimliği sekmenin kimliğidir.
    var conversationID: String?
    /// Kullanıcının sekmeye Kokpit'te verdiği ad; her zaman öne geçer. `nil`: ad kendiliğinden belirlenir.
    var name: String?
    /// Claude Code'un konuşmaya verdiği özet başlık (ya da /rename ile verilen ad); sekme adı olarak gösterilir.
    var summary: String?
    /// Paralel oturumun kendi çalışma kopyası ve dalı; yoksa sekme proje klasöründe çalışır.
    var worktreePath: String?
    var branch: String?
    /// Terminal sekmesi her başladığında kendiliğinden çalıştırılan komut (ör. `npm run dev`).
    var startupCommand: String?
    /// Bu sekmede en son seçilen görünüm; `nil` ise ayarlardaki varsayılan geçerlidir.
    var view: SessionViewMode?
    /// Projesinin en üstünde mi durur. `nil`: hayır.
    var isPinned: Bool?

    var defaultTitle: String {
        switch kind {
        case .claude: "Claude"
        case .shell: "Terminal"
        }
    }
}

struct Project: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var path: String
    var sessions: [Session] = []
    var selectedSessionID: Session.ID?
    /// Bu projede yeni sekmelerin açılacağı hesap. `nil`: varsayılan hesap.
    var accountID: Account.ID?
    /// Yan panelin sekmeleri ve durumu. `nil`: proje bu panelle henüz açılmadı.
    var side: SidePanelState?
    /// Eski sürümün tek yan paneli; ilk açılışta `side`a taşınır.
    var sidePanel: SidePanel?
    /// Tarayıcıda seçili sekmenin adresi.
    var browserURL: String?
    /// Tarayıcıda açık bütün sekmelerin adresleri, sırasıyla.
    var browserTabURLs: [String]?
    /// Eski sürümün yan yana gösterdiği sekme; ilk açılışta `side`a taşınır.
    var splitSessionID: Session.ID?
    /// Çalıştır düğmesinin elle yazılan komutları (`DevicePlatform.rawValue` → komut). `nil`: projede bulunan komut kullanılır.
    var runCommands: [String: String]?
    /// Projenin son seçilen cihazları (`DevicePlatform.rawValue` → cihazın kimliği). `nil`: bu projede henüz seçilmedi.
    var deviceIDs: [String: String]?
    /// Altta Git geçmişi paneli açık mı.
    var showsHistory: Bool?
    /// Dosyalar panelinde açık dosyaların tam yolları, sırasıyla.
    var openFiles: [String]?
    var activeFile: String?
    /// Kenar çubuğunda sekmeleri gizli mi. `nil`: açık.
    var isCollapsed: Bool?
    /// Listenin en üstünde mi durur. `nil`: hayır.
    var isPinned: Bool?
}

/// Terminale gönderilecek yazı. `submit` doğruysa ardından Return basılır (yalnızca kullanıcının seçtiği komutlar için).
struct InputRequest: Equatable, Sendable {
    /// Aynı isteğin iki kez gönderilmesini önler; eşitlikte sayılmaz.
    let id = UUID()
    var text: String
    var submit = false
    /// Tuş basışı olarak olduğu gibi gönderilir (yapıştırma kipi yok, Esc süzülmez); izin sorusunu yanıtlamak için.
    var raw = false
    /// Komuttan önce Claude Code'un "taslağı sakla" kısayolu (Ctrl+S) gönderilir: giriş satırındaki yarım istem komuta
    /// karışmaz, komut çalışınca Claude Code onu geri koyar. Satır boşsa kısayol hiçbir şey yapmaz.
    var keepsDraft = false

    static let stashKey = "\u{13}"

    static func == (a: InputRequest, b: InputRequest) -> Bool {
        a.text == b.text && a.submit == b.submit && a.raw == b.raw && a.keepsDraft == b.keepsDraft
    }
}

enum Appearance: String, Codable, CaseIterable, Sendable {
    case system, light, dark

    var label: String {
        switch self {
        case .system: String(localized: "Sistemle aynı")
        case .light: String(localized: "Açık")
        case .dark: String(localized: "Koyu")
        }
    }
}

/// Terminaldeki dosya yoluna ⌘-tıklanınca dosyanın açılacağı editör.
enum Editor: String, Codable, CaseIterable, Sendable {
    case system, xcode, vscode, cursor, zed

    var label: String {
        switch self {
        case .system: String(localized: "Sistemin varsayılanı")
        case .xcode: "Xcode"
        case .vscode: "VS Code"
        case .cursor: "Cursor"
        case .zed: "Zed"
        }
    }
}

/// Kullanıcının alt çubuktan seçtiği, Claude henüz yanıt vermediği için kayıtta görünmeyen model ve efor.
/// Telefonun istediği terminal boyutu.
struct TerminalFit: Equatable, Sendable {
    var cols: Int
    var rows: Int

    /// Anlamsız ya da aşırı değerler kabul edilmez.
    init?(cols: Int, rows: Int) {
        guard (20...400).contains(cols), (5...200).contains(rows) else { return nil }
        self.cols = cols
        self.rows = rows
    }
}

struct SessionChoice: Equatable, Sendable {
    var model: String?
    var effort: String?
}

enum ClaudeOption {
    /// Takma adlar: Claude Code her birini o ailenin önerdiği güncel sürümüne çevirir.
    static let models = ["fable", "opus", "sonnet", "haiku"]
    /// Seçilebilen sürümler, yeniden eskiye. Claude aboneliklerinde sunulan modeller; yenisi çıkınca buraya eklenir.
    static let versions = [
        "claude-fable-5-2", "claude-fable-5-1", "claude-fable-5",
        "claude-opus-5-6", "claude-opus-5-5", "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6",
        "claude-sonnet-5-6", "claude-sonnet-5-5", "claude-sonnet-5",
        "claude-haiku-5-5", "claude-haiku-4-5",
    ]
    static let efforts = ["low", "medium", "high", "xhigh", "max"]

    static func effortLabel(_ effort: String) -> String {
        switch effort {
        case "low": String(localized: "düşük")
        case "medium": String(localized: "orta")
        case "high": String(localized: "yüksek")
        case "xhigh": String(localized: "çok yüksek")
        case "max": String(localized: "en yüksek")
        default: effort
        }
    }

    /// "opus" → "Opus"; tam model adı ise "Opus 5.5".
    static func modelLabel(_ model: String) -> String {
        ModelName.label(model)
    }
}

/// Eski çalışma alanı dosyalarındaki yan panel.
enum SidePanel: String, Codable, Sendable {
    case browser
    case changes
    case design

    var tab: SideTab {
        switch self {
        case .browser: .browser
        case .changes: .changes
        case .design: .design
        }
    }
}

enum DevicePlatform: String, Codable, CaseIterable, Sendable {
    case ios, android

    var label: String { self == .ios ? String(localized: "iOS simülatörü") : String(localized: "Android emülatörü") }
}

/// Yan panelin bir sekmesi. Tarayıcı tek sekme olarak saklanır; açık sayfalarının her biri şeritte ayrı görünür.
enum SideTab: Hashable, Sendable {
    case changes, files, browser, design
    /// Bir simülatör ya da emülatör; her cihazın kendi sekmesi olur. Kimlik yoksa sekme hangi cihazın açılacağını sorar.
    case device(DevicePlatform, VirtualDevice.ID? = nil)
    /// Yana alınmış terminal ya da Claude oturumu.
    case session(Session.ID)

    var rawValue: String {
        switch self {
        case .changes: "changes"
        case .files: "files"
        case .browser: "browser"
        case .device(let platform, let id): id.map { "\(platform.rawValue):\($0)" } ?? platform.rawValue
        case .design: "design"
        case .session(let id): "session:\(id.uuidString)"
        }
    }

    init?(rawValue: String) {
        switch rawValue {
        case "changes": self = .changes
        case "files": self = .files
        case "browser": self = .browser
        case "design": self = .design
        default:
            let parts = rawValue.split(separator: ":", maxSplits: 1).map(String.init)
            if let platform = parts.first.flatMap(DevicePlatform.init) {
                self = .device(platform, parts.count > 1 ? parts[1] : nil)
            } else if rawValue.hasPrefix("session:"), let id = UUID(uuidString: String(rawValue.dropFirst(8))) {
                self = .session(id)
            } else {
                return nil
            }
        }
    }

    /// Seçim ekranında ve + menüsünde önerilenler, sırasıyla. Terminal burada yer almaz: her seçişte yenisi açılır.
    static let choices: [SideTab] = [.changes, .files, .browser, .device(.ios), .device(.android), .design]

    var title: String {
        switch self {
        case .changes: String(localized: "Değişiklikler")
        case .files: String(localized: "Dosyalar")
        case .browser: String(localized: "Tarayıcı")
        case .device(let platform, _): platform.label
        case .design: String(localized: "Tasarım")
        case .session: "Terminal"
        }
    }

    var sessionID: Session.ID? { if case .session(let id) = self { id } else { nil } }
    var platform: DevicePlatform? { if case .device(let platform, _) = self { platform } else { nil } }
    var deviceID: VirtualDevice.ID? { if case .device(_, let id) = self { id } else { nil } }
    /// Seçim ekranındaki karşılığı: cihaz sekmesinde cihazın kendisi değil platformu.
    var choice: SideTab { platform.map { .device($0) } ?? self }
}

extension SideTab: Codable {
    init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let tab = SideTab(rawValue: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bilinmeyen yan sekme: \(text)"))
        }
        self = tab
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Bir projenin yan paneli: açık sekmeler, seçili olan ve panelin küçültülmüş olup olmadığı.
struct SidePanelState: Codable, Hashable, Sendable {
    var tabs: [SideTab] = []
    var active: SideTab?
    var isShrunk = false

    init(tabs: [SideTab] = [], active: SideTab? = nil, isShrunk: Bool = false) {
        self.tabs = tabs
        self.active = active
        self.isShrunk = isShrunk
    }

    private enum CodingKeys: String, CodingKey { case tabs, active, isShrunk }

    /// Daha yeni bir sürümün yazdığı bilinmeyen sekme bütün çalışma alanını okunamaz yapmasın diye atlanır.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tabs = (try container.decodeIfPresent([String].self, forKey: .tabs) ?? []).compactMap(SideTab.init)
        active = try container.decodeIfPresent(String.self, forKey: .active).flatMap(SideTab.init)
        isShrunk = try container.decodeIfPresent(Bool.self, forKey: .isShrunk) ?? false
    }

    /// Sekmeyi (yoksa sona ekleyerek) seçer ve paneli açar.
    mutating func open(_ tab: SideTab) {
        if !tabs.contains(tab) { tabs.append(tab) }
        active = tab
        isShrunk = false
    }

    /// Sekmeyi `other` sekmesinin yanına, o yoksa sona ekler. Seçim değişmez.
    mutating func insert(_ tab: SideTab, after other: SideTab?) {
        guard !tabs.contains(tab) else { return }
        let index = other.flatMap { tabs.firstIndex(of: $0) }.map { $0 + 1 } ?? tabs.count
        tabs.insert(tab, at: index)
    }

    /// Sekmenin yerine başkasını koyar; yenisi zaten varsa eskisi yalnızca kalkar.
    mutating func replace(_ old: SideTab, with new: SideTab) {
        guard old != new, let index = tabs.firstIndex(of: old) else { return }
        if tabs.contains(new) { tabs.remove(at: index) } else { tabs[index] = new }
        if active == old { active = new }
    }

    /// Sekmeyi çıkarır; seçiliyse yanındaki seçilir.
    mutating func remove(_ tab: SideTab) {
        guard let index = tabs.firstIndex(of: tab) else { return }
        tabs.remove(at: index)
        if active == tab { active = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)] }
    }
}

/// Terminalde Option tuşunun işi. Türkçe gibi düzenlerde `@`, `#`, `|` Option ile yazılır; Meta olan Option tuşu bunları
/// yazamaz, programa ESC ile başlayan bir kısayol gönderir.
enum OptionKey: String, Codable, CaseIterable, Sendable {
    /// Option klavye düzeninin karakterini yazar; oklar, Return, Backspace gibi karakter yazmayan tuşlarda Meta kalır.
    case characters
    case leftMeta, rightMeta, meta

    var label: String {
        switch self {
        case .characters: String(localized: "Karakter yazar")
        case .leftMeta: String(localized: "Sol Option Meta")
        case .rightMeta: String(localized: "Sağ Option Meta")
        case .meta: String(localized: "İki Option da Meta")
        }
    }
}

/// Proje açılınca yan panelin hali.
enum SidePanelStart: String, Codable, CaseIterable, Sendable {
    case remember, open, shrunk

    var label: String {
        switch self {
        case .remember: String(localized: "Bıraktığım gibi")
        case .open: String(localized: "Hep açık")
        case .shrunk: String(localized: "Hep küçültülmüş")
        }
    }

    var help: String {
        switch self {
        case .remember: String(localized: "Yeni projede açık gelir, sonra projedeki son hâlini hatırlar.")
        case .open: String(localized: "Her projede terminalin yanında açık gelir.")
        case .shrunk: String(localized: "Sağda yalnızca sekme simgeleri görünür.")
        }
    }
}

struct Preferences: Codable, Equatable, Sendable {
    var fontSize: Double = 13
    var notifyWhenWaiting = true
    var notifyWhenDone = true
    var appearance = Appearance.dark
    /// Terminal sekmelerinin son çıktısı diske yazılıp yeniden açılışta geri gösterilsin mi.
    var keepScrollback = false
    var recordsClaudeTurns = false
    /// Bir hesabın limiti bu yüzdeyi geçince başka hesapla devam etme önerilir.
    /// Limit dolarken başka hesapla devam etme önerilsin mi. Geçiş her zaman kullanıcının tıklamasıyla olur.
    var suggestSwitch = true
    var switchThreshold = 90
    /// Geçişte projenin yeni sekmeleri de geçilen hesapla açılsın mı.
    var switchMovesProject = true
    /// Projenin hesabı değişince başka hesapla açık Claude sekmeleri de yeni hesapla yeniden başlatılsın mı.
    var switchRestartsSessions = true
    /// Yeniden başlatmadan önce sorulsun mu; uyarıdaki "bir daha sorma" kutusu bunu kapatır.
    var confirmSwitchRestart = true
    /// Sekme başka hesaba geçerken konuşma taşınmasın, yeni hesapta yeni konuşma başlasın mı. Taşınan konuşmayı Claude Code
    /// başka hesaba ait sayar ve ilk açılışta onay ister; yeni konuşmada bu soru çıkmaz ama önceki bağlam gelmez.
    var switchStartsFresh = false
    /// Limit hatasıyla duran Claude sekmeleri, limit sıfırlanınca kendiliğinden devam etsin mi. İstem gerçekten gönderilir.
    var resumeAfterLimit = false
    var showsMenuBarIcon = true
    /// Dış editör.
    var editor = Editor.system
    /// Terminaldeki dosya yolları Dosyalar panelinde mi açılsın. Kapalıyken dış editörde açılır.
    var opensFilesInPanel = true
    /// Dosyalar panelinde uzun satırlar alt satıra insin mi.
    var wrapsFileLines = false
    /// Telefondaki Kokpit uygulaması bu Mac'e bağlanabilsin mi. Varsayılan kapalı: açıkken eşleşen telefon bu Mac'te komut çalıştırabilir.
    var remoteAccess = false
    /// Tailscale ağındaki telefonlar QR kod olmadan eşleştirme isteyebilsin mi; her istek Mac'te onaylanır. Varsayılan
    /// kapalı: açıkken ağdaki herkes bu Mac'e onay penceresi açtırabilir.
    var pairingRequests = false
    /// Başka bir Mac'teki Kokpit'e bağlanıp oradaki projeleri bu pencerede açabilsin mi (Ayarlar › Uzaktan erişim › Başka Mac'lere bağlan).
    /// Varsayılan kapalı: kapalıyken hiçbir Mac'e bağlanılmaz.
    var remoteMacs = false
    /// Uzak projelerde Syncthing'in eşitleme durumu gösterilsin mi; Syncthing'in yerel arayüzü kendi ayar dosyasındaki
    /// anahtarla sorulur. Varsayılan kapalı.
    var syncthingStatus = false
    /// Görünümü hiç seçilmemiş Claude sekmelerinin açıldığı görünüm.
    var claudeView = SessionViewMode.terminal
    /// Claude sekmeleri, Claude Code'un sonraki istem önerisi açık olarak başlatılsın mı. Açıkken Claude Code her turdan
    /// sonra öneri için küçük bir ek istek yapar; öneri istem kutusunda ipucu olarak görünür.
    var promptSuggestions = true
    /// Claude dahili tarayıcıda yerel sunucu dışındaki sitelerde de JavaScript çalıştırabilsin mi. Varsayılan kapalı: betik,
    /// oturum açık bir sitede kullanıcının adına istek gönderebilir ve sayfanın sakladığı verileri okuyabilir.
    var claudeRunsPageScripts = false
    /// Tarayıcı sayfaları panelin kendi genişliğinde mi yerleşsin. Kapalıyken masaüstü boyutunda yerleşip panele küçültülür.
    var browserFitsPanel = false
    /// Claude'un proje klasörü dışında dosya yükleyebileceği klasörler; kullanıcı ayarlardan ekler.
    var uploadFolders: [String] = []
    /// ⇧⌘P Kokpit'i yeniden başlatsın mı (VS Code'daki "Reload Window" kısayolu). Artık Ayarlar › Kısayollar'dan
    /// seçilir; açılışta açıksa kısayol dosyasına taşınır ve kapatılır (`Shortcuts.migrateRelaunch`).
    var relaunchShortcut = false
    /// Terminaller ekran kartıyla (Metal) çizilsin mi. Claude çalışırken ekran sürekli yenilenir; işlemciyle çizim bunu
    /// pahalı yapar. Varsayılan kapalı: çizim farklı bir yoldan yapılır ve yazı görünümü az da olsa değişebilir.
    var metalRenderer = false
    /// Proje açılınca yan panelin hali.
    var sidePanelStart = SidePanelStart.remember
    /// Yeni projede yan panelde ilk gelen sekme. `nil`: seçim ekranı.
    var firstSideTab: SideTab?
    /// Terminalde Option tuşu karakter mi yazar, Meta mı olur.
    var optionKey = OptionKey.characters
}

extension Preferences {
    /// Eski dosyalarda olmayan alanlar varsayılanını alır.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Preferences()
        self.init(
            fontSize: try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? defaults.fontSize,
            notifyWhenWaiting: try container.decodeIfPresent(Bool.self, forKey: .notifyWhenWaiting) ?? defaults.notifyWhenWaiting,
            notifyWhenDone: try container.decodeIfPresent(Bool.self, forKey: .notifyWhenDone) ?? defaults.notifyWhenDone,
            appearance: try container.decodeIfPresent(Appearance.self, forKey: .appearance) ?? defaults.appearance,
            keepScrollback: try container.decodeIfPresent(Bool.self, forKey: .keepScrollback) ?? defaults.keepScrollback,
            recordsClaudeTurns: try container.decodeIfPresent(Bool.self, forKey: .recordsClaudeTurns) ?? defaults.recordsClaudeTurns,
            suggestSwitch: try container.decodeIfPresent(Bool.self, forKey: .suggestSwitch) ?? defaults.suggestSwitch,
            switchThreshold: try container.decodeIfPresent(Int.self, forKey: .switchThreshold) ?? defaults.switchThreshold,
            switchMovesProject: try container.decodeIfPresent(Bool.self, forKey: .switchMovesProject) ?? defaults.switchMovesProject,
            switchRestartsSessions: try container.decodeIfPresent(Bool.self, forKey: .switchRestartsSessions) ?? defaults.switchRestartsSessions,
            confirmSwitchRestart: try container.decodeIfPresent(Bool.self, forKey: .confirmSwitchRestart) ?? defaults.confirmSwitchRestart,
            switchStartsFresh: try container.decodeIfPresent(Bool.self, forKey: .switchStartsFresh) ?? defaults.switchStartsFresh,
            resumeAfterLimit: try container.decodeIfPresent(Bool.self, forKey: .resumeAfterLimit) ?? defaults.resumeAfterLimit,
            showsMenuBarIcon: try container.decodeIfPresent(Bool.self, forKey: .showsMenuBarIcon) ?? defaults.showsMenuBarIcon,
            editor: try container.decodeIfPresent(Editor.self, forKey: .editor) ?? defaults.editor,
            opensFilesInPanel: try container.decodeIfPresent(Bool.self, forKey: .opensFilesInPanel) ?? defaults.opensFilesInPanel,
            wrapsFileLines: try container.decodeIfPresent(Bool.self, forKey: .wrapsFileLines) ?? defaults.wrapsFileLines,
            remoteAccess: try container.decodeIfPresent(Bool.self, forKey: .remoteAccess) ?? defaults.remoteAccess,
            pairingRequests: try container.decodeIfPresent(Bool.self, forKey: .pairingRequests) ?? defaults.pairingRequests,
            remoteMacs: try container.decodeIfPresent(Bool.self, forKey: .remoteMacs) ?? defaults.remoteMacs,
            syncthingStatus: try container.decodeIfPresent(Bool.self, forKey: .syncthingStatus) ?? defaults.syncthingStatus,
            claudeView: try container.decodeIfPresent(SessionViewMode.self, forKey: .claudeView) ?? defaults.claudeView,
            promptSuggestions: try container.decodeIfPresent(Bool.self, forKey: .promptSuggestions) ?? defaults.promptSuggestions,
            claudeRunsPageScripts: try container.decodeIfPresent(Bool.self, forKey: .claudeRunsPageScripts) ?? defaults.claudeRunsPageScripts,
            browserFitsPanel: try container.decodeIfPresent(Bool.self, forKey: .browserFitsPanel) ?? defaults.browserFitsPanel,
            uploadFolders: try container.decodeIfPresent([String].self, forKey: .uploadFolders) ?? defaults.uploadFolders,
            relaunchShortcut: try container.decodeIfPresent(Bool.self, forKey: .relaunchShortcut) ?? defaults.relaunchShortcut,
            metalRenderer: try container.decodeIfPresent(Bool.self, forKey: .metalRenderer) ?? defaults.metalRenderer,
            sidePanelStart: (try? container.decodeIfPresent(SidePanelStart.self, forKey: .sidePanelStart)) ?? defaults.sidePanelStart,
            firstSideTab: (try? container.decodeIfPresent(SideTab.self, forKey: .firstSideTab)) ?? nil,
            optionKey: (try? container.decodeIfPresent(OptionKey.self, forKey: .optionKey)) ?? defaults.optionKey
        )
    }
}

/// Diske yazılan durum. Çalışan süreçler yazılmaz; açılışta sekmeler yeniden başlatılır.
struct WorkspaceState: Codable, Equatable, Sendable {
    var projects: [Project] = []
    var selectedProjectID: Project.ID?
    var accounts: [Account] = []
    var prompts: [SavedPrompt] = []
    var preferences = Preferences()
    /// Kenar çubuğuna eklenen, başka bir Mac'te çalışan projeler.
    var remoteProjects: [RemoteProjectLink] = []
}

/// Başka bir Mac'teki Kokpit projesine bağlantı. Proje orada çalışır; bu Mac yalnızca sekmelerini gösterir ve yönetir.
struct RemoteProjectLink: Identifiable, Codable, Hashable, Sendable {
    /// Projenin bulunduğu Mac'in Tailscale adresi.
    var host: String
    /// Projenin o Mac'teki kimliği.
    var projectID: UUID
    var name: String
    var path: String
    /// O Mac'te açık Claude sekmelerinin konuşmaları (son bağlantıdaki); bağlantı kopunca bu Mac'te sürdürülür.
    var conversations: [String]? = nil
    /// Bağlantı kopunca bu Mac'te devam edilen yerel proje; eve dönülünce temizlenir.
    var localProjectID: UUID? = nil
    /// Yerel projede bunun için açılan sekmeler. Eve dönünce yalnızca bunlar kapanır; projenin öteki sekmelerine dokunulmaz.
    var localSessionIDs: [UUID]? = nil
    var id: String { Self.id(host: host, projectID: projectID) }

    static func id(host: String, projectID: UUID) -> String { "\(host)/\(projectID.uuidString)" }
}

struct SavedPrompt: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var text: String
}

extension WorkspaceState {
    /// Hesaplardan önce yazılmış dosyalar `accounts` alanını içermez.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        projects = try container.decodeIfPresent([Project].self, forKey: .projects) ?? []
        selectedProjectID = try container.decodeIfPresent(Project.ID.self, forKey: .selectedProjectID)
        accounts = try container.decodeIfPresent([Account].self, forKey: .accounts) ?? []
        prompts = try container.decodeIfPresent([SavedPrompt].self, forKey: .prompts) ?? []
        preferences = try container.decodeIfPresent(Preferences.self, forKey: .preferences) ?? Preferences()
        remoteProjects = try container.decodeIfPresent([RemoteProjectLink].self, forKey: .remoteProjects) ?? []
    }
}
