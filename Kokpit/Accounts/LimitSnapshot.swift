import CryptoKit
import Foundation

/// Plan limitinin bir penceresi (5 saatlik ya da haftalık).
struct LimitWindow: Equatable, Sendable, Codable {
    var percent: Int
    var resetsAt: Date?
    /// Sıfırlanma saati yoksa pencere ölçüm anında henüz başlamamıştır; o andan sonraki ilk kullanım yeni bir pencere açar.
    /// Böyle bir ölçüm en çok bir pencere boyu geçerli sayılır, sonra hiçbir şey söylemez.
    var expiresAt: Date? = nil

    /// Pencere sıfırlandıysa ya da ölçüm pencereden eskiyse ölçüm artık bir şey söylemez.
    func isCurrent(at now: Date) -> Bool {
        (resetsAt ?? expiresAt).map { $0 > now } ?? true
    }
}

/// Limitin adı: penceresi ve varsa modeli ("haftalık Fable"). Arayüzün dilinde yazılır, telefona onun dilinde gider.
struct LimitName: Hashable, Sendable, Codable {
    var isWeekly: Bool
    var model: String?

    private var text: LocalizedStringResource {
        switch (isWeekly, model) {
        case (false, nil): "5 saatlik"
        case (false, let model?): "5 saatlik \(model)"
        case (true, nil): "haftalık"
        case (true, let model?): "haftalık \(model)"
        }
    }

    var label: String { String(localized: text) }
    func label(in language: AppLanguage) -> String { String(text, in: language) }
}

/// Plana göre modele özel limit ("haftalık Fable").
struct ScopedLimit: Equatable, Sendable, Codable {
    var name: LimitName
    var window: LimitWindow
}

/// Claude Code'un kendi kaydına (`.claude.json`) yazdığı son limit ölçümü. Uygulama bunu yalnızca okur; kendisi ölçmez,
/// o yüzden değer Claude Code'un en son baktığı ana aittir ve `fetchedAt` ile birlikte gösterilir.
struct LimitSnapshot: Equatable, Sendable, Codable {
    var fetchedAt: Date
    var fiveHour: LimitWindow?
    var sevenDay: LimitWindow?
    /// Modele özel haftalık limitler; plan böyle bir limit tanımlamıyorsa `nil`.
    var sevenDayOpus: LimitWindow?
    var sevenDaySonnet: LimitWindow?
    /// Claude Code'un `limits` listesindeki modele özel limitler (ör. "haftalık Fable").
    var scoped: [ScopedLimit] = []

    /// Gösterim sırasıyla bütün limitler. 5 saatlik ve haftalık her zaman listelenir; ölçümü yoksa `nil` taşır.
    var named: [(name: LimitName, window: LimitWindow?)] {
        var list: [(name: LimitName, window: LimitWindow?)] = [(LimitName(isWeekly: false), fiveHour), (LimitName(isWeekly: true), sevenDay)]
        if let sevenDayOpus { list.append((LimitName(isWeekly: true, model: "Opus"), sevenDayOpus)) }
        if let sevenDaySonnet { list.append((LimitName(isWeekly: true, model: "Sonnet"), sevenDaySonnet)) }
        for item in scoped where !list.contains(where: { $0.name == item.name }) {
            list.append((item.name, item.window))
        }
        return list
    }

    var all: [(label: String, window: LimitWindow?)] { named.map { ($0.name.label, $0.window) } }

    /// Adı verilen modelin limiti ("Fable" → "haftalık Fable"); yoksa `nil`.
    func window(model name: String) -> LimitWindow? {
        let key = " " + name.lowercased()
        return named.first { item in item.name.model.map { (" " + $0.lowercased()).hasSuffix(key) } ?? false }?.window
    }

    /// Henüz sıfırlanmamış pencereler içinde en dolu olanı.
    func peak(at now: Date) -> (percent: Int, label: String, resetsAt: Date?)? {
        all.compactMap { item -> (percent: Int, label: String, resetsAt: Date?)? in
            guard let window = item.window, window.isCurrent(at: now) else { return nil }
            return (window.percent, item.label, window.resetsAt)
        }
        .max { $0.percent < $1.percent }
    }

    static func parse(_ root: [String: Any]) -> LimitSnapshot? {
        guard let cached = root["cachedUsageUtilization"] as? [String: Any],
              let fetched = (cached["fetchedAtMs"] as? NSNumber)?.doubleValue,
              let utilization = cached["utilization"] as? [String: Any] else { return nil }
        guard let owner = cached["accountUuid"] as? String, !owner.isEmpty,
              owner == (root["oauthAccount"] as? [String: Any])?["accountUuid"] as? String,
              fetched > 0, fetched.isFinite else { return nil }
        return make(utilization: utilization, fetchedAt: Date(timeIntervalSince1970: fetched / 1000))
    }

    static func make(utilization: [String: Any], fetchedAt: Date) -> LimitSnapshot? {
        func make(_ percent: Double?, resets: Any?, length: TimeInterval) -> LimitWindow? {
            guard let percent, (0...100).contains(percent) else { return nil }
            let resetsAt = (resets as? String).flatMap(date)
            return LimitWindow(percent: Int(percent.rounded()), resetsAt: resetsAt,
                               expiresAt: resetsAt == nil ? fetchedAt.addingTimeInterval(length) : nil)
        }
        func window(_ key: String, length: TimeInterval) -> LimitWindow? {
            guard let value = utilization[key] as? [String: Any] else { return nil }
            return make((value["utilization"] as? NSNumber)?.doubleValue, resets: value["resets_at"], length: length)
        }
        let week: TimeInterval = 7 * 86_400
        var snapshot = LimitSnapshot(fetchedAt: fetchedAt, fiveHour: window("five_hour", length: 5 * 3600),
                                     sevenDay: window("seven_day", length: week),
                                     sevenDayOpus: window("seven_day_opus", length: week),
                                     sevenDaySonnet: window("seven_day_sonnet", length: week))
        // Yeni Claude Code modele özel limitleri yalnızca `limits` listesinde yazar.
        for item in utilization["limits"] as? [[String: Any]] ?? [] {
            guard let scope = item["scope"] as? [String: Any],
                  let name = ((scope["model"] as? [String: Any])?["display_name"] as? String)?.trimmingCharacters(in: .whitespaces),
                  !name.isEmpty else { continue }
            let session = item["group"] as? String == "session"
            guard let value = make((item["percent"] as? NSNumber)?.doubleValue, resets: item["resets_at"],
                                   length: session ? 5 * 3600 : week) else { continue }
            let limit = LimitName(isWeekly: !session, model: name)
            if !snapshot.scoped.contains(where: { $0.name == limit }) {
                snapshot.scoped.append(ScopedLimit(name: limit, window: value))
            }
        }
        return snapshot.all.contains { $0.window != nil } ? snapshot : nil
    }

    /// "2026-12-10T23:10:00.237446+00:00" biçimi; kesirli saniye atılır.
    static func date(_ text: String) -> Date? {
        ISO8601DateFormatter().date(from: text.replacing(/\.\d+/, with: ""))
    }
}

enum UsageFormat {
    /// "2 sa 10 dk", "48 dk", "2 gün 3 sa".
    static func duration(_ interval: TimeInterval) -> String {
        let minutes = max(Int(interval / 60), 0)
        let (days, hours, rest) = (minutes / 1440, (minutes % 1440) / 60, minutes % 60)
        if days > 0 { return hours > 0 ? String(localized: "\(days) gün \(hours) sa") : String(localized: "\(days) gün") }
        if hours > 0 { return rest > 0 ? String(localized: "\(hours) sa \(rest) dk") : String(localized: "\(hours) sa") }
        return String(localized: "\(max(rest, 1)) dk")
    }

    /// "2 sa 10 dk sonra sıfırlanır".
    static func resets(in interval: TimeInterval) -> String { String(localized: "\(duration(interval)) sonra sıfırlanır") }

    /// "claude-haiku-5-5" → "Haiku 5.5", "claude-opus-4-1-20250805" → "Opus 4.1". Tanınmayan ad olduğu gibi kalır.
    static func model(_ id: String) -> String {
        let base = id.split(separator: "[").first.map(String.init) ?? id
        var parts = base.split(separator: "-").map(String.init)
        guard parts.first == "claude", parts.count >= 2 else { return id }
        parts.removeFirst()
        let numbers = parts.dropFirst().filter { $0.allSatisfy(\.isNumber) && $0.count < 4 }
        guard parts[0].allSatisfy(\.isLetter) else { return id }
        return ([parts[0].capitalized] + (numbers.isEmpty ? [] : [numbers.joined(separator: ".")])).joined(separator: " ")
    }

    /// Hesabın limit katmanından plan adı; tanınmıyorsa `nil`.
    static func plan(tier: String?) -> String? {
        guard let tier else { return nil }
        if tier.contains("max_20x") { return "Max 20x" }
        if tier.contains("max_5x") { return "Max 5x" }
        if tier.contains("max") { return "Max" }
        if tier.contains("pro") { return "Pro" }
        return nil
    }
}

/// Kenar çubuğu ve durum çubuğunun gösterdiği kullanım verisi. Hepsi Claude Code'un yerel dosyalarından okunur.
@MainActor
@Observable
final class UsageMonitor {
    private(set) var identities: [Account.ID: AccountIdentity] = [:]
    private(set) var limits: [Account.ID: LimitSnapshot] = [:]
    private(set) var today: [Account.ID: TokenUsage] = [:]
    private(set) var sessions: [Session.ID: SessionStats] = [:]
    /// Konuşması limit hatasıyla biten sekmeler.
    private(set) var limitHits: [Session.ID: LimitHit] = [:]
    /// Hesabın ayar dosyasındaki varsayılan model ve efor; oturum henüz yanıt vermemişken gösterilir.
    private(set) var defaults: [Account.ID: SessionChoice] = [:]
    /// Her yenilemede değişir; kalan süreleri gösteren görünümler buna bakar.
    private(set) var refreshedAt = Date()
    private(set) var isRefreshing = false
    private var lastTokenScan = Date.distantPast
    private let home: URL
    private let archive: LimitArchive
    private var samples: [LimitSample]
    private(set) var history: [LimitSample] = []

    init(archive: LimitArchive = LimitArchive(file: WorkspaceStore.defaultFileURL.deletingLastPathComponent().appending(path: "local-limit-history.json")),
         home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
        self.archive = archive
        samples = archive.loadHistory()
    }

    /// Döngü görünümün `.task`'ına bağlı değildir: görünüm yeniden kurulsa ya da görevi iptal edilse de limitler yenilenmeye devam eder.
    private var loop: Task<Void, Never>?
    private weak var loopStore: WorkspaceStore?
    private var loopLive = false

    /// Döngüyü (yeniden) başlatır; çalışan döngü iptal edilir.
    func start(store: WorkspaceStore, live: Bool) {
        loop?.cancel()
        loopStore = store
        loopLive = live
        loop = Task { [weak self] in await self?.monitor(store: store, live: live) }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    /// Yenile düğmesi: yerel kaydı hemen okur, canlı sorgu açıksa hemen sorgular.
    func refreshNow() {
        guard let loopStore else { return }
        start(store: loopStore, live: loopLive)
    }
    /// Kullanıcının çözebileceği sorunlar; geçici olanlar burada yer almaz.
    private(set) var liveFailures: [Account.ID: LiveLimits.Failure] = [:]
    /// Hesapların son sorgu sonucu; başarılı olanlar yer almaz.
    @ObservationIgnored private var lastResults: [Account.ID: LiveLimits.Failure] = [:]
    private(set) var isPolling = false

    /// Yeni bir elle yenileme ya da tercih değişikliği önceki döngüyü iptal eder.
    func monitor(store: WorkspaceStore, live: Bool) async {
        var next = ContinuousClock.now
        var isRetry = false
        liveFailures.removeAll()
        while !Task.isCancelled {
            await refreshAccounts(store.accounts)
            if live && !Task.isCancelled && ContinuousClock.now >= next {
                // İptal edilen önceki döngünün sorgusu henüz bitmediyse sıradaki tura bırak; süreyi ileri atma.
                if await poll(store: store) {
                    // Başarısız tur bir kez erken denenir; sorun sürüyorsa normal aralığa dönülür.
                    isRetry = !lastResults.isEmpty && !isRetry
                    next = .now + .seconds(isRetry ? LiveLimits.retryInterval : LiveLimits.interval)
                    if !Task.isCancelled { await refreshAccounts(store.accounts) }
                }
            }
            try? await Task.sleep(for: .seconds(ContinuousClock.now >= next && live ? 2 : 60))
        }
    }

    /// Sorgu başladıysa `true`; başka bir sorgu sürüyorsa hiçbir şey yapmadan `false` döner.
    @discardableResult
    private func poll(store: WorkspaceStore) async -> Bool {
        guard !isPolling else { return false }
        isPolling = true
        defer { isPolling = false }
        lastResults = lastResults.filter { id, _ in store.accounts.contains { $0.id == id } }
        // Birden fazla CLI sürecini aynı anda başlatma.
        for account in store.accounts {
            guard !Task.isCancelled else { return true }
            guard store.accounts.contains(where: { $0.id == account.id }) else { continue }
            let result = await LiveLimits.refresh(configDir: account.configDir, home: home,
                                                  paths: store.projects.map(\.path))
            guard !Task.isCancelled else { return true }
            liveFailures[account.id] = LiveLimits.notice(result, after: lastResults[account.id])
            lastResults[account.id] = result
        }
        return true
    }

    func refreshAccounts(_ accounts: [Account]) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let home = home
        let loaded = await Task.detached(priority: .utility) {
            accounts.map { account in
                let local = AccountIdentity.localUsage(configDir: account.configDir, home: home)
                let settings = UsageMonitor.readDefaults(configDir: account.configDir, home: home)
                let owner = local.owner.map { Data(SHA256.hash(data: Data($0.utf8))) }
                return (id: account.id, identity: local.identity, owner: owner, limit: local.limit, settings: settings)
            }
        }.value
        let now = Date()
        defaults = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0.settings) })
        identities = Dictionary(uniqueKeysWithValues: loaded.compactMap { item in item.identity.map { (item.id, $0) } })
        let owners = Dictionary(uniqueKeysWithValues: loaded.compactMap { item in item.owner.map { (item.id, $0) } })
        var localLimits: [Account.ID: LimitSnapshot] = [:]
        var updated = LimitSample.pruned(samples, now: now)
        for item in loaded {
            guard let snapshot = item.limit, let owner = item.owner, snapshot.fetchedAt <= now else { continue }
            // Süresi dolan pencerenin saati de limit sonrası otomatik devam için gerekir.
            localLimits[item.id] = snapshot
            // Aynı ölçüm tekrar okunduğunda grafik için yeni bir nokta ekleme.
            guard now.timeIntervalSince(snapshot.fetchedAt) < 7 * 86_400,
                  !updated.contains(where: { $0.account == item.id && $0.owner == owner && $0.date == snapshot.fetchedAt }) else { continue }
            updated.append(LimitSample(date: snapshot.fetchedAt, account: item.id, fiveHour: snapshot.fiveHour?.percent,
                                       sevenDay: snapshot.sevenDay?.percent, owner: owner))
        }
        limits = localLimits
        if updated != samples {
            samples = updated.sorted { $0.date < $1.date }
            archive.saveHistory(samples)
        }
        history = samples.filter { owners[$0.account] == $0.owner }
        refreshedAt = now

        // Geçerli limit ölçümü olmayan hesaplarda bugünün token sayısı gösterilir. Tarama pahalıdır; 5 dakikada bir yapılır.
        let missing = accounts.filter { limits[$0.id]?.peak(at: now) == nil }
        guard !missing.isEmpty, now.timeIntervalSince(lastTokenScan) > 300 || missing.contains(where: { today[$0.id] == nil }) else { return }
        lastTokenScan = now
        let scanned = await Task.detached(priority: .utility) {
            let start = Calendar.current.startOfDay(for: Date())
            return missing.map { ($0.id, UsageReader.usage(configDir: $0.configDir, home: home, since: start)) }
        }.value
        for (id, usage) in scanned { today[id] = usage }
    }

    nonisolated static func readDefaults(configDir: String?, home: URL) -> SessionChoice {
        let file = (configDir.map { URL(filePath: $0) } ?? home.appending(path: ".claude")).appending(path: "settings.json")
        guard let data = try? Data(contentsOf: file), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return SessionChoice() }
        return SessionChoice(model: root["model"] as? String, effort: root["effortLevel"] as? String)
    }

    /// Bir Claude sekmesinin konuşma kaydından modelini ve token sayılarını okur.
    func refreshSession(_ session: Session, conversationID: String, directory: String, configDir: String?) async {
        let home = home
        let stats = await Task.detached(priority: .utility) {
            let file = HistoryReader.directory(projectPath: directory, configDir: configDir, home: home).appending(path: "\(conversationID).jsonl")
            return UsageReader.sessionStats(of: file)
        }.value
        sessions[session.id] = stats
    }

    /// Proje ve konuşma başına harcama dökümü; istenince taranır.
    private(set) var spend: SpendReport?
    private(set) var isLoadingSpend = false

    /// Bütün hesapların son 7 günlük kayıtlarını tarar ve proje / konuşma başına toplar. Pahalıdır; kullanıcı açınca yapılır.
    func refreshSpend(accounts: [Account], folders: [SpendReport.Folder]) async {
        guard !isLoadingSpend else { return }
        isLoadingSpend = true
        defer { isLoadingSpend = false }
        let home = home
        spend = await Task.detached(priority: .utility) {
            let today = Calendar.current.startOfDay(for: Date())
            let week = Calendar.current.date(byAdding: .day, value: -6, to: today) ?? today
            var items: [SpendReport.Item] = []
            var names: [String: String] = [:]
            for account in accounts {
                for spend in UsageReader.spend(configDir: account.configDir, home: home, since: [today, week]) {
                    items.append(SpendReport.Item(account: account.id, directory: spend.directory, conversationID: spend.conversationID,
                                                  title: spend.file.flatMap(HistoryReader.sessionTitle), today: spend.periods[0].processed,
                                                  week: spend.periods[1].processed))
                    if names[spend.directory] == nil, SpendReport.owner(of: spend.directory, in: folders) == nil,
                       let path = spend.file.flatMap(UsageReader.workingDirectory) {
                        names[spend.directory] = URL(filePath: path).lastPathComponent
                    }
                }
            }
            return SpendReport.build(items: items, folders: folders, names: names)
        }.value
    }

    /// Sekmenin konuşma kaydının sonuna bakar: Claude limit hatasıyla durduysa kaydeder, sonra devam edildiyse siler.
    func refreshLimitHit(_ session: Session, conversationID: String, directory: String, configDir: String?) async {
        let home = home
        let hit = await Task.detached(priority: .utility) {
            LimitHit.last(in: HistoryReader.directory(projectPath: directory, configDir: configDir, home: home).appending(path: "\(conversationID).jsonl"))
        }.value
        if limitHits[session.id] != hit { limitHits[session.id] = hit }
    }
}

/// Yalnızca yerel ölçüm geçmişi. Eski canlı sorgu arşivleri okunmaz.
struct LimitArchive: Sendable {
    let file: URL

    func loadHistory() -> [LimitSample] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([LimitSample].self, from: data)) ?? []
    }

    func saveHistory(_ samples: [LimitSample]) {
        guard let data = try? JSONEncoder().encode(samples) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}

/// Bir anda ölçülen limit doluluğu; kullanım grafiği için.
struct LimitSample: Equatable, Sendable, Codable, Identifiable {
    var date: Date
    var account: Account.ID
    var fiveHour: Int?
    var sevenDay: Int?
    var owner: Data = Data()

    var id: String { "\(account)-\(date.timeIntervalSince1970)" }

    /// Son 7 günü tutar.
    static func pruned(_ samples: [LimitSample], now: Date) -> [LimitSample] {
        samples.filter { now.timeIntervalSince($0.date) < 7 * 86_400 }
    }
}
