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
        case .chat: "Konuşma"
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
    /// Claude Code'un konuşmaya verdiği özet başlık (ya da /rename ile verilen ad); sekme adı olarak gösterilir.
    var summary: String?
    /// Paralel oturumun kendi çalışma kopyası ve dalı; yoksa sekme proje klasöründe çalışır.
    var worktreePath: String?
    var branch: String?
    /// Terminal sekmesi her başladığında kendiliğinden çalıştırılan komut (ör. `npm run dev`).
    var startupCommand: String?
    /// Bu sekmede en son seçilen görünüm; `nil` ise ayarlardaki varsayılan geçerlidir.
    var view: SessionViewMode?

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
    var sidePanel: SidePanel?
    /// Tarayıcıda seçili sekmenin adresi.
    var browserURL: String?
    /// Tarayıcıda açık bütün sekmelerin adresleri, sırasıyla.
    var browserTabURLs: [String]?
    /// Etkin sekmenin yanında gösterilen ikinci sekme.
    var splitSessionID: Session.ID?
    /// Altta Git geçmişi paneli açık mı.
    var showsHistory: Bool?
    /// Kenar çubuğunda sekmeleri gizli mi. `nil`: açık.
    var isCollapsed: Bool?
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
        case .system: "Sistemle aynı"
        case .light: "Açık"
        case .dark: "Koyu"
        }
    }
}

/// Terminaldeki dosya yoluna ⌘-tıklanınca dosyanın açılacağı editör.
enum Editor: String, Codable, CaseIterable, Sendable {
    case system, xcode, vscode, cursor, zed

    var label: String {
        switch self {
        case .system: "Sistemin varsayılanı"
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
    static let models = ["fable", "opus", "sonnet", "haiku"]
    static let efforts = ["low", "medium", "high", "xhigh", "max"]

    static func effortLabel(_ effort: String) -> String {
        switch effort {
        case "low": "düşük"
        case "medium": "orta"
        case "high": "yüksek"
        case "xhigh": "çok yüksek"
        case "max": "en yüksek"
        default: effort
        }
    }

    /// "opus" → "Opus"; tam model adı ise "Opus 5.5".
    static func modelLabel(_ model: String) -> String {
        model.hasPrefix("claude-") ? UsageFormat.model(model) : model.capitalized
    }
}

enum SidePanel: String, Codable, Sendable {
    case browser
    case changes
    case design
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
    var editor = Editor.system
    /// Telefondaki Kokpit uygulaması bu Mac'e bağlanabilsin mi. Varsayılan kapalı: açıkken eşleşen telefon bu Mac'te komut çalıştırabilir.
    var remoteAccess = false
    /// Tailscale ağındaki telefonlar QR kod olmadan eşleştirme isteyebilsin mi; her istek Mac'te onaylanır. Varsayılan
    /// kapalı: açıkken ağdaki herkes bu Mac'e onay penceresi açtırabilir.
    var pairingRequests = false
    /// Görünümü hiç seçilmemiş Claude sekmelerinin açıldığı görünüm.
    var claudeView = SessionViewMode.terminal
    /// Claude sekmeleri, Claude Code'un sonraki istem önerisi açık olarak başlatılsın mı. Açıkken Claude Code her turdan
    /// sonra öneri için küçük bir ek istek yapar; öneri istem kutusunda ipucu olarak görünür.
    var promptSuggestions = true
    /// Claude dahili tarayıcıda yerel sunucu dışındaki sitelerde de JavaScript çalıştırabilsin mi. Varsayılan kapalı: betik,
    /// oturum açık bir sitede kullanıcının adına istek gönderebilir ve sayfanın sakladığı verileri okuyabilir.
    var claudeRunsPageScripts = false
    /// ⇧⌘P Kokpit'i yeniden başlatsın mı (VS Code'daki "Reload Window" kısayolu). Varsayılan kapalı: kısayol başka bir
    /// alışkanlıkla çakışabilir; komut kapalıyken de menüde ve komut paletinde durur.
    var relaunchShortcut = false
    /// Terminaller ekran kartıyla (Metal) çizilsin mi. Claude çalışırken ekran sürekli yenilenir; işlemciyle çizim bunu
    /// pahalı yapar. Varsayılan kapalı: çizim farklı bir yoldan yapılır ve yazı görünümü az da olsa değişebilir.
    var metalRenderer = false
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
            remoteAccess: try container.decodeIfPresent(Bool.self, forKey: .remoteAccess) ?? defaults.remoteAccess,
            pairingRequests: try container.decodeIfPresent(Bool.self, forKey: .pairingRequests) ?? defaults.pairingRequests,
            claudeView: try container.decodeIfPresent(SessionViewMode.self, forKey: .claudeView) ?? defaults.claudeView,
            promptSuggestions: try container.decodeIfPresent(Bool.self, forKey: .promptSuggestions) ?? defaults.promptSuggestions,
            claudeRunsPageScripts: try container.decodeIfPresent(Bool.self, forKey: .claudeRunsPageScripts) ?? defaults.claudeRunsPageScripts,
            relaunchShortcut: try container.decodeIfPresent(Bool.self, forKey: .relaunchShortcut) ?? defaults.relaunchShortcut,
            metalRenderer: try container.decodeIfPresent(Bool.self, forKey: .metalRenderer) ?? defaults.metalRenderer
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
    }
}
