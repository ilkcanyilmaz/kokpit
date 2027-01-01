import Foundation

/// Mac'teki Kokpit ile telefondaki uygulama arasındaki protokol. İletiler WebSocket üzerinden JSON olarak gider.
/// Bu dosya iki uygulamada da derlenir; yalnızca Foundation kullanır.
enum RemoteProtocol {
    static let version = 2
    /// Mac'in kabul ettiği telefon sürümleri. 2, 1'e yalnızca yeni iletiler ekler (`attach`, `listMacs`); 1 konuşan telefon
    /// bunları göndermez ve olduğu gibi çalışır. Var olan bir iletiyi bozan değişiklikte alt sınır yükseltilir.
    static let acceptedVersions = 1...version
    /// Bu Mac'in sonradan eklenen istekleri; `welcome` ile bildirilir. Eski Kokpit tanımadığı iletide bağlantıyı kapatır,
    /// bu yüzden bunlar yalnızca karşı Mac bildirdiyse gönderilir. Sürüm yükseltilmez: eski Mac yeni sürümü reddederdi.
    static let macFeatures = [changesFeature, restartFeature, accountFeature]
    /// `changes` ve `fileDiff`.
    static let changesFeature = "changes"
    /// `restartSession`.
    static let restartFeature = "restart"
    /// `setAccount` ve `cancelAccountSwitch`.
    static let accountFeature = "account"
    static let defaultPort: UInt16 = 47615
    /// Sekme başına saklanan son çıktı; sonradan bağlanan telefon ekranı bununla kurar.
    static let replayLimit = 384 * 1024
    /// Telefondan paylaşılan bir dosyanın en büyük boyutu. İleti JSON'da base64 olarak gider ve soketin 8 MB sınırına
    /// sığmalıdır; daha büyük görüntüler telefonda küçültülür.
    static let attachmentLimit = 5 * 1024 * 1024
}

struct RemoteLimit: Codable, Equatable, Sendable, Identifiable {
    var label: String
    var percent: Int
    var resetsAt: Date?
    var id: String { label }
}

struct RemoteAccount: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var tint: String
    var limits: [RemoteLimit] = []
    var limitsFetchedAt: Date?
}

/// Claude beklerken terminalde görünen soru: metni ve varsa numaralı seçenekleri.
struct RemotePrompt: Codable, Equatable, Sendable {
    struct Option: Codable, Equatable, Sendable, Identifiable {
        /// Seçeneği seçen tuş ("1", "2"…).
        var key: String
        var label: String
        var detail: String? = nil
        /// Çok seçmeli soruda işaretli mi; tek seçmelide `nil`.
        var isChecked: Bool? = nil
        var id: String { key }
    }

    var text: String
    var options: [Option] = []
    /// İmlecin (❯) üzerinde durduğu seçenek.
    var selected: String? = nil
    /// Aşağıdakiler yalnızca soru konuşma kaydından okunabildiyse doludur.
    var header: String? = nil
    var step: Int? = nil
    var steps: Int? = nil
    var isMultiple: Bool? = nil
    /// Kullanıcının kendi yanıtını yazdığı satırın numarası.
    var customKey: String? = nil
}

struct RemoteSession: Codable, Equatable, Sendable, Identifiable {
    enum Status: String, Codable, Sendable { case idle, working, waiting, done }

    var id: UUID
    /// `claude` ya da `shell`.
    var kind: String
    var title: String
    var status: Status = .idle
    /// Claude Code'un beklerken gösterdiği bildirim (izin sorusu gibi).
    var waitingText: String?
    /// Beklerken ekranda duran soru; Mac ekranı okuyabildiyse.
    var prompt: RemotePrompt?
    /// Ekranda giriş satırı yerine soru var: soru yanıtlanmadan istem gönderilemez.
    var blocksPrompt: Bool?
    /// Claude Code'un giriş satırında önerdiği sonraki istem; Mac ekrandan okuyabildiyse.
    var suggestion: String?
    var accountID: UUID?
    /// Claude çalışırken istenen hesap geçişinin hedefi; tur bitince geçilir.
    var pendingAccountID: UUID? = nil
    var model: String?
    var effort: String?
    /// Süreç çalışıyor mu (sekme açılmış ve kapanmamış).
    var isRunning = false
    /// Model ve efor komutu gönderilebilir mi (Claude giriş satırında).
    var acceptsCommands = false
    var cols = 0
    var rows = 0
    /// Claude sekmesinin konuşma kimliği; sekme projenin kendi klasöründe çalışıyorsa. Başka Mac'te aynı konuşmayı
    /// sürdürmek için.
    var conversationID: String? = nil

    var isClaude: Bool { kind == "claude" }
    /// Tur sürüyor ya da soru bekliyor: hesap geçişi tur bitimine kalır.
    var isBusy: Bool { status == .working || status == .waiting }
}

struct RemoteProject: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var path: String
    var accountID: UUID?
    var selectedSessionID: UUID?
    var sessions: [RemoteSession] = []

    /// Verilen hesaptan başka bir hesapla açık Claude sekmeleri.
    func sessionsToMove(to account: UUID) -> [RemoteSession] {
        sessions.filter { $0.isClaude && $0.accountID != account }
    }
}

/// Projenin hesabı değişince başka hesapla açık Claude sekmelerine ne olacağı.
enum RemoteAccountMove: String, Codable, Sendable {
    /// Konuşma yeni hesaba taşınır ve orada sürer.
    case move
    /// Sekme yeni hesapta yeni bir konuşmayla başlar.
    case fresh
    /// Açık sekmelere dokunulmaz; yalnızca yeni sekmeler bu hesapla açılır.
    case newTabsOnly
}

/// Mac'in uyku durumu: "Hep uyanık" ayarı (uyku kilidi) ve değiştirilmekte olup olmadığı.
struct RemotePower: Codable, Equatable, Sendable {
    /// `true`: Mac hiç uyumaz. `nil`: Mac ayarı okuyamadı.
    var keepAwake: Bool?
    var isChanging = false
}

/// Telefonun gösterdiği her şey: projeler, sekmeler ve durumları, hesaplar ve limitleri.
struct RemoteSnapshot: Codable, Equatable, Sendable {
    var macName = ""
    /// Mac'in Tailscale adı (`mac.tailnet.ts.net`). Telefon bu adla bağlanınca iOS, Tailscale'in "VPN On Demand"
    /// ayarıyla VPN'i kendisi açabilir; IP adresiyle bağlanınca açmaz. `nil`: Mac bilmiyor ya da eski sürüm.
    var tailnetName: String?
    /// Uyku ayarı. `nil`: Mac bu özelliği sunmuyor (eski sürüm); telefon denetimleri göstermez.
    var power: RemotePower?
    var projects: [RemoteProject] = []
    var accounts: [RemoteAccount] = []
    var selectedProjectID: UUID?
    var models: [String] = []
    /// Seçilebilen model sürümleri ("claude-opus-5-6"). `nil`: eski Mac; yalnızca `models`taki takma adlar seçilir.
    var modelVersions: [String]? = nil
    var efforts: [String] = []

    func session(_ id: UUID) -> RemoteSession? {
        for project in projects { if let session = project.sessions.first(where: { $0.id == id }) { return session } }
        return nil
    }

    func account(_ id: UUID?) -> RemoteAccount? { accounts.first { $0.id == id } }
}

/// Değişiklikler paneli: çalışma kopyasında son commit'e göre değişen dosya.
struct RemoteChange: Codable, Equatable, Sendable, Identifiable {
    var path: String
    /// `git status` kodu: M, A, D, R, ?? …
    var status: String
    var oldPath: String? = nil
    var added: Int? = nil
    var removed: Int? = nil
    var id: String { path }
}

struct RemoteChanges: Codable, Equatable, Sendable {
    var isRepository = false
    var branch: String?
    var files: [RemoteChange] = []
    /// Liste sığmadıysa değişen dosyaların gerçek sayısı; `files` baştakileri taşır.
    var total: Int? = nil
}

struct RemoteDiffLine: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case header, hunk, added, removed, context }
    var kind: Kind
    var text: String
}

/// Konuşma görünümündeki tek bir parça: istem, yanıt metni, araç çağrısının özeti ya da önceki konuşmanın özeti.
struct ChatItem: Codable, Equatable, Sendable {
    /// `result`: bir araç çağrısının çıktısı; `id` ait olduğu çağrıyı gösterir ve ayrı bir satır olarak çizilmez.
    enum Role: String, Codable, Sendable { case user, assistant, tool, summary, result }

    var role: Role
    var text: String
    /// Araç çağrısının kimliği; çıktısı bununla eşleştirilir.
    var id: String? = nil
    /// Araç çağrısının tamamı (komut ya da girdiler); satır açılınca gösterilir.
    var detail: String? = nil
    var isError: Bool? = nil
}

enum ClientMessage: Codable, Equatable, Sendable {
    /// İlk ileti olmak zorundadır; anahtar yanlışsa bağlantı kapatılır. `language`: telefonun arayüz dili ("tr", "en");
    /// Mac'in telefona yazdığı metinler bu dilde gelir. Eski telefonlar göndermez, onlar Türkçedir.
    case hello(token: String, device: String, version: Int, language: String? = nil)
    /// Sekmenin çıktısını izlemeye başlar; sunucu önce saklanan son çıktıyı gönderir.
    case subscribe(session: UUID)
    case unsubscribe(session: UUID)
    /// Klavyeden gelen baytlar, olduğu gibi terminale yazılır.
    case input(session: UUID, data: Data)
    /// İstem: yazılır ve gönderilir.
    case prompt(session: UUID, text: String)
    /// Bekleyen izin sorusuna yanıt.
    case answer(session: UUID, allow: Bool)
    case setModel(session: UUID, model: String)
    case setEffort(session: UUID, effort: String)
    case selectSession(session: UUID)
    case newSession(project: UUID, kind: String)
    case closeSession(session: UUID)
    /// Telefon bu sekmeyi izlerken Mac'teki terminal bu sütun ve satır sayısına daralsın; `cols` 0 ise eski boyutuna döner.
    case fit(session: UUID, cols: Int, rows: Int)
    /// Claude sekmesindeki konuşmanın düz metni istenir (okuma kipi); yanıt `ServerMessage.transcript`.
    case transcript(session: UUID)
    /// Claude sekmesindeki konuşmayı canlı izlemeye başlar ya da bırakır; yanıtlar `ServerMessage.chat`.
    case follow(session: UUID, on: Bool)
    /// "Hep uyanık" ayarını açar ya da kapatır. Mac yalnızca parolasız izinle değiştirir; parola penceresi açmaz.
    case setKeepAwake(on: Bool)
    /// Mac'i hemen uyutur. Mac önce `ServerMessage.sleeping` gönderir, sonra uyur.
    case sleepNow
    /// Telefondan paylaşılan dosya (çoğunlukla ekran görüntüsü). Mac dosyayı kaydeder ve yolunu sekmenin istem satırına
    /// yazar; istem gönderilmez. `session` yoksa Mac'te o an seçili sekme. Yanıt `ServerMessage.attached`.
    case attach(id: UUID, session: UUID?, name: String, data: Data)
    /// Tailscale ağındaki diğer Mac'ler istenir; telefon onları eşleştirme listesinde gösterir. Yanıt `ServerMessage.macs`.
    case listMacs
    /// Projenin (ya da sekmenin çalıştığı klasörün) değişen dosyaları; yanıt `ServerMessage.changes`.
    case changes(project: UUID, session: UUID?)
    /// Değişen bir dosyanın diff'i; yalnızca o an değişmiş görünen dosyalar için yanıtlanır. Yanıt `ServerMessage.fileDiff`.
    case fileDiff(project: UUID, session: UUID?, path: String)
    /// Claude sekmesini yeniden başlatır; Claude konuşmayı kayıttan sürdürür (konuşma başka Mac'te ilerlediyse).
    /// Claude çalışırken yapılmaz. Yanıt `ServerMessage.restarted`.
    case restartSession(session: UUID)
    /// Projenin hesabını değiştirir; `tabs` açık Claude sekmelerine ne olacağını söyler. Çalışan sekme turu bitince geçer.
    case setAccount(project: UUID, account: UUID, tabs: RemoteAccountMove)
    /// Sekmenin tur bitimini bekleyen hesap geçişinden vazgeçer.
    case cancelAccountSwitch(session: UUID)
}

enum ServerMessage: Codable, Equatable, Sendable {
    /// `features`: Mac'in tanıdığı sonradan eklenmiş istekler (`RemoteProtocol.macFeatures`); eski Mac göndermez.
    case welcome(version: Int, macName: String, features: [String]? = nil)
    case denied(reason: String)
    case snapshot(RemoteSnapshot)
    /// Terminal çıktısı. `reset` doğruysa telefon ekranı önce temizler (saklanan çıktının başı).
    case output(session: UUID, data: Data, reset: Bool, cols: Int, rows: Int)
    case notice(text: String)
    /// Konuşmanın düz metni. `text` yoksa kayıt bulunamadı; `truncated` doğruysa konuşmanın başı sığmadı.
    case transcript(session: UUID, text: String?, truncated: Bool)
    /// Konuşmanın parçaları. `reset` doğruysa baştan kurulur, değilse sona eklenir. `truncated`: konuşmanın başı
    /// sığmadı. `available` yanlışsa kayıt henüz yok (yeni sekme).
    case chat(session: UUID, items: [ChatItem], reset: Bool, truncated: Bool, available: Bool)
    /// Mac uykuya geçmek üzere; bağlantı birazdan kopar.
    case sleeping
    /// `attach` isteğinin sonucu: `error` yoksa dosya sekmeye eklendi.
    case attached(id: UUID, error: String?)
    /// `listMacs` yanıtı: bu Mac'in Tailscale'ine göre ağdaki diğer çevrimiçi Mac'ler.
    case macs([RemotePeer])
    case changes(project: UUID, session: UUID?, result: RemoteChanges)
    /// `truncated`: diff çok uzundu, başı gönderildi. `available` yanlışsa dosya artık değişmiş görünmüyor.
    case fileDiff(project: UUID, session: UUID?, path: String, lines: [RemoteDiffLine], truncated: Bool, available: Bool)
    /// `restartSession` sonucu: `accepted` yanlışsa Claude çalışıyordu ya da sekme açık değildi, yeniden başlatılmadı.
    case restarted(session: UUID, accepted: Bool)
}

enum RemoteCoding {
    static func encode<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return try? encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(type, from: data)
    }
}

/// Telefonu Mac'e bağlayan bilgiler; Mac'te QR kod ve metin olarak gösterilir.
struct RemotePairing: Equatable, Sendable {
    var host: String
    var port: UInt16
    var token: String

    var link: String {
        var components = URLComponents()
        components.scheme = "kokpit"
        components.host = "pair"
        components.queryItems = [URLQueryItem(name: "h", value: host), URLQueryItem(name: "p", value: String(port)), URLQueryItem(name: "t", value: token)]
        return components.string ?? ""
    }

    init(host: String, port: UInt16, token: String) {
        self.host = host
        self.port = port
        self.token = token
    }

    static func isTailnetIPv4(_ host: String) -> Bool {
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4, octets.allSatisfy({ part in
            guard let byte = UInt8(part) else { return false }
            return String(byte) == part
        }), octets[0] == "100", let second = UInt8(octets[1]) else { return false }
        return (64...127).contains(second)
    }

    /// Tailscale'in MagicDNS adı mı: küçük harf, rakam ve tire içeren etiketler, sonu `.ts.net`.
    static func isTailnetName(_ value: String) -> Bool {
        guard value.hasSuffix(".ts.net"), value.utf8.count <= 253 else { return false }
        let labels = value.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 4 && labels.allSatisfy { label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }
    }

    /// Sırayla denenecek adresler. Ad biliniyorsa ve isteniyorsa önce ad, sonra IP; ad geçersizse yalnızca IP.
    func hosts(tailnetName: String?, prefersName: Bool) -> [String] {
        guard prefersName, let tailnetName, Self.isTailnetName(tailnetName) else { return [host] }
        return [tailnetName, host]
    }

    static func validToken(_ value: String) -> Bool {
        (32...64).contains(value.utf8.count) && value.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }

    init?(link: String) {
        guard let components = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)), components.scheme == "kokpit", components.host == "pair",
              components.user == nil, components.password == nil, components.port == nil,
              components.path.isEmpty, components.fragment == nil, components.queryItems?.count == 3 else { return nil }
        func value(_ name: String) -> String? { components.queryItems?.first { $0.name == name }?.value }
        guard let host = value("h"), Self.isTailnetIPv4(host), let rawPort = value("p"),
              let port = UInt16(rawPort), port > 0, String(port) == rawPort,
              let token = value("t"), Self.validToken(token) else { return nil }
        self.init(host: host, port: port, token: token)
    }
}

/// Son `limit` baytı tutan tampon. Baştan kırpılırken satır başına hizalanır: yarım bir kaçış dizisiyle başlamasın diye.
///
/// Atılan kısımda açılıp kapanan terminal kipleri (`CSI ? n h/l`: alternatif ekran, fare bildirimi…) izlenir ve
/// `replay` bunları başa ekler. Yoksa uzun süredir çalışan tam ekran bir programa sonradan bağlanan telefon, programın
/// alternatif ekranda olduğunu ve fare olayı istediğini bilemez.
struct ReplayBuffer: Sendable {
    private(set) var data = Data()
    let limit: Int
    /// `data`nın başındaki anda geçerli olan kipler; açık (`true`) ya da kapalı.
    private(set) var modes: [Int: Bool] = [:]

    init(limit: Int = RemoteProtocol.replayLimit) { self.limit = limit }

    /// Sonradan bağlanan telefona gönderilecek çıktı: önce kipler, sonra saklanan son çıktı.
    var replay: Data {
        guard !modes.isEmpty else { return data }
        // Alternatif ekran önce açılır ki ardından gelen çizim doğru ekrana gitsin.
        let order = modes.keys.sorted { (Self.screenModes.contains($0) ? 0 : 1, $0) < (Self.screenModes.contains($1) ? 0 : 1, $1) }
        var prefix = ""
        for mode in order { prefix += "\u{1B}[?\(mode)\(modes[mode] == true ? "h" : "l")" }
        return Data(prefix.utf8) + data
    }

    /// Çıktının sonundaki anda geçerli kipler.
    private(set) var current: [Int: Bool] = [:]

    /// Program şu an alternatif ekranda mı (tam ekran program: Claude Code'un tam ekran görünümü, vim).
    var isAlternateScreen: Bool { Self.screenModes.contains { current[$0] == true } }

    mutating func append(_ chunk: Data) {
        Self.track(chunk, into: &current)
        data.append(chunk)
        guard data.count > limit else { return }
        var start = data.count - limit
        if let newline = data[(data.startIndex + start)...].firstIndex(of: 0x0A) { start = newline - data.startIndex + 1 }
        Self.track(data.prefix(start), into: &modes)
        data = Data(data.dropFirst(start))
    }

    private static let screenModes: Set<Int> = [47, 1047, 1049]

    /// `bytes` içindeki `CSI ? … h/l` dizilerini ve tam sıfırlamayı (`ESC c`) `modes`a uygular.
    static func track(_ bytes: Data, into modes: inout [Int: Bool]) {
        var index = bytes.startIndex
        while let escape = bytes[index...].firstIndex(of: 0x1B) {
            index = escape + 1
            guard index < bytes.endIndex else { break }
            if bytes[index] == 0x63 {
                modes = [:]
                continue
            }
            guard bytes[index] == 0x5B, index + 1 < bytes.endIndex, bytes[index + 1] == 0x3F else { continue }
            var end = index + 2
            while end < bytes.endIndex, bytes[end] == 0x3B || (0x30...0x39).contains(bytes[end]) { end += 1 }
            guard end < bytes.endIndex, end - index <= 64 else { continue }
            if bytes[end] == 0x68 || bytes[end] == 0x6C {
                for value in String(decoding: bytes[(index + 2)..<end], as: UTF8.self).split(separator: ";") {
                    if let mode = Int(value) { modes[mode] = bytes[end] == 0x68 }
                }
            }
            index = end
        }
    }
}
