import Foundation

/// Claude Code'un konuşma kaydına yazdığı limit hatası: konuşmanın son yanıtı buysa oturum limitte durmuştur.
/// Ölçüm beklenmez; hata Claude'un kendi kaydından okunur. Metnin kendisi saklanmaz, loglanmaz.
struct LimitHit: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case fiveHour
        case weekly
        /// Modele özel limit ("Fable limit"); ad Claude'un yazdığı gibidir.
        case model(String)
        case other

        var label: String {
            switch self {
            case .fiveHour: String(localized: "5 saatlik")
            case .weekly: String(localized: "haftalık")
            case .model(let name): "\(name)"
            case .other: String(localized: "kullanım")
            }
        }
    }

    var date: Date
    var kind: Kind
    /// Claude'un yazdığı sıfırlanma anı ("3:10pm").
    var resets: String?
    /// Sıfırlanma anının saat dilimi ("Europe/Istanbul"); yazılmadıysa bu Mac'inki varsayılır.
    var zone: String?

    /// "You've hit your 5-hour limit · resets 3:10pm (Europe/Istanbul)" → tür ve sıfırlanma metni.
    static func describe(_ text: String) -> (kind: Kind, resets: String?) {
        let lower = text.lowercased()
        let kind: Kind
        if lower.contains("weekly") {
            kind = .weekly
        } else if lower.contains("-hour") || lower.contains("session limit") {
            kind = .fiveHour
        } else if let match = text.firstMatch(of: /hit your (.+?) limit/) {
            kind = .model(String(match.1))
        } else {
            kind = .other
        }
        let resets = text.firstMatch(of: /resets ([^·(]+)/).map { String($0.1).trimmingCharacters(in: .whitespaces) }
        return (kind, resets.flatMap { $0.isEmpty ? nil : $0 })
    }

    /// Kaydın tek satırı limit hatasıysa onu verir.
    static func parse(line: some StringProtocol) -> LimitHit? {
        guard line.contains(#""isApiErrorMessage":true"#), line.contains(#""error":"rate_limit""#),
              let root = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              root["type"] as? String == "assistant", root["error"] as? String == "rate_limit",
              let date = (root["timestamp"] as? String).flatMap(LimitSnapshot.date) else { return nil }
        let content = (root["message"] as? [String: Any])?["content"] as? [[String: Any]]
        let text = content?.compactMap { $0["text"] as? String }.first ?? ""
        let described = describe(text)
        let zone = text.firstMatch(of: /resets [^(]*\(([A-Za-z_\/+\-0-9]+)\)/).map { String($0.1) }
        return LimitHit(date: date, kind: described.kind, resets: described.resets, zone: zone)
    }

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// Claude'un yazdığı sıfırlanma metninden ("3:10pm", "3pm", "Dec 16, 9am") hatadan sonraki ilk o anı bulur.
    func resetDate(calendar base: Calendar = .current) -> Date? {
        guard let resets,
              let match = resets.lowercased().firstMatch(of: /(?:([a-z]{3})[a-z]* (\d{1,2})(?:,| at)? *)?(\d{1,2})(?::(\d{2}))? ?(am|pm)/),
              let clock = Int(match.3), (1...12).contains(clock) else { return nil }
        var calendar = base
        if let zone, let timeZone = TimeZone(identifier: zone) { calendar.timeZone = timeZone }
        var components = DateComponents(hour: clock % 12 + (match.5 == "pm" ? 12 : 0), minute: match.4.flatMap { Int($0) } ?? 0, second: 0)
        if let month = match.1, let index = Self.months.firstIndex(of: String(month)), let day = match.2.flatMap({ Int($0) }) {
            components.month = index + 1
            components.day = day
        }
        return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime)
    }

    /// Limitin yeniden açılacağı an. Hatadan sonra alınmış bir ölçüm limiti boş gösteriyorsa limit açılmıştır (ölçüm anı döner).
    /// Yoksa ölçümdeki sıfırlanma anı, o da yoksa Claude'un yazdığı saat kullanılır. 5 saatlik limitte hiçbiri yoksa hatadan
    /// 5 saat sonrası alınır; öbür limitlerde an bilinmiyorsa `nil` döner.
    func resumeDate(snapshot: LimitSnapshot?, calendar: Calendar = .current) -> Date? {
        let window = snapshot?.window(for: kind)
        if let snapshot, let window {
            if snapshot.fetchedAt > date, window.percent < 95 { return snapshot.fetchedAt }
            if let resetsAt = window.resetsAt, resetsAt > date { return resetsAt }
        }
        if let parsed = resetDate(calendar: calendar) { return parsed }
        return kind == .fiveHour ? date.addingTimeInterval(5 * 3600) : nil
    }

    /// Kaydın sonuna bakar: son kullanıcı ya da Claude satırı limit hatasıysa onu verir. Ardından yeni bir ileti
    /// yazıldıysa (kullanıcı yeniden denediyse) hata eskimiştir ve `nil` döner. Yalnızca dosyanın sonu okunur.
    static func last(in file: URL, tail: Int = 512 * 1024) -> LimitHit? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let start = size > UInt64(tail) ? size - UInt64(tail) : 0
        guard (try? handle.seek(toOffset: start)) != nil, let data = try? handle.readToEnd() else { return nil }
        var lines = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true)
        // Ortadan başlandıysa ilk satır yarımdır.
        if start > 0, !lines.isEmpty { lines.removeFirst() }
        for line in lines.reversed() {
            if let hit = parse(line: line) { return hit }
            // Yan görevlerin satırları ve kayıt içi notlar konuşmanın son sözü değildir.
            if line.contains(#""isSidechain":true"#) { continue }
            if line.contains(#""type":"assistant""#) || line.contains(#""type":"user""#) { return nil }
        }
        return nil
    }

    /// Hata hâlâ geçerli mi: pencere süresi dolmamışsa ve hatadan sonra alınmış bir ölçüm limiti boş göstermiyorsa.
    func isCurrent(snapshot: LimitSnapshot?, now: Date) -> Bool {
        let life: TimeInterval = kind == .fiveHour ? 5 * 3600 : 7 * 86_400
        guard now.timeIntervalSince(date) < life else { return false }
        guard let snapshot, snapshot.fetchedAt > date else { return true }
        guard let window = snapshot.window(for: kind) else { return true }
        return window.isCurrent(at: now) && window.percent >= 95
    }
}

extension LimitSnapshot {
    /// Limit hatasının ait olduğu pencere; ölçümde yoksa `nil`.
    func window(for kind: LimitHit.Kind) -> LimitWindow? {
        switch kind {
        case .fiveHour: fiveHour
        case .weekly: sevenDay
        case .model(let name): window(model: name)
        case .other: nil
        }
    }
}

/// Etkin hesabın limiti dolarken ya da dolduğunda hangi hesaba geçilebileceğini söyler. Kendisi hiçbir şeyi değiştirmez.
enum SwitchAdvice {
    struct Target: Equatable, Sendable {
        var id: Account.ID
        /// Hedef hesabın en dolu limiti.
        var percent: Int
    }

    enum Reason: Equatable, Sendable {
        /// Ölçüm eşiği geçti.
        case near(percent: Int, label: String, resetsAt: Date?)
        /// Claude bu oturumda limit hatası verdi.
        case hit(label: String, resetsAt: Date?, resetsText: String?)

        var isHit: Bool { if case .hit = self { true } else { false } }
    }

    struct Suggestion: Equatable, Sendable {
        var reason: Reason
        /// En boş hesap başta. Limit dolduysa ve geçilecek hesap yoksa boştur: şerit yalnızca durumu bildirir.
        var targets: [Target]
    }

    /// Hedef olabilen hesaplar: önerilere katılan, girişi olan, etkin hesapla aynı girişi paylaşmayan ve ölçümü eşiğin
    /// altında kalanlar. Ölçümü olmayan hesap önerilmez: boş olduğu bilinmiyor.
    static func suggestion(active: Account.ID, accounts: [Account], limits: [Account.ID: LimitSnapshot],
                           identities: [Account.ID: AccountIdentity], threshold: Int, hit: LimitHit? = nil, now: Date) -> Suggestion? {
        guard let own = accounts.first(where: { $0.id == active }), own.joinsSwitching else { return nil }
        let snapshot = limits[active]
        let reason: Reason
        if let hit, hit.isCurrent(snapshot: snapshot, now: now) {
            let window = snapshot?.window(for: hit.kind)
            reason = .hit(label: hit.kind.label, resetsAt: window?.resetsAt.flatMap { $0 > now ? $0 : nil }, resetsText: hit.resets)
        } else if let peak = snapshot?.peak(at: now), peak.percent >= threshold {
            reason = .near(percent: peak.percent, label: peak.label, resetsAt: peak.resetsAt)
        } else {
            return nil
        }
        let me = identities[active]
        let targets = accounts.compactMap { account -> Target? in
            guard account.id != active, account.joinsSwitching, let identity = identities[account.id], let snapshot = limits[account.id] else { return nil }
            // Aynı girişi paylaşan iki klasör aynı limiti harcar; geçmek bir şey kazandırmaz.
            if let email = identity.email, email == me?.email, identity.organization == me?.organization { return nil }
            guard let percent = snapshot.peak(at: now)?.percent else { return nil }
            return percent < threshold ? Target(id: account.id, percent: percent) : nil
        }
        .sorted { $0.percent < $1.percent }
        if targets.isEmpty, !reason.isHit { return nil }
        return Suggestion(reason: reason, targets: targets)
    }
}

/// Bir konuşma kaydını başka bir hesabın klasörüne taşır. Kaynağa hiç dokunmaz; hedefteki hiçbir veri kaybolmaz.
enum ConversationTransfer {
    enum Outcome: Equatable, Sendable {
        /// Kaynak yok (konuşma henüz başlamamış): kopyalanacak bir şey yok.
        case sourceMissing
        case copied
        /// Hedefteki kopya kaynağın eski hâliydi; güncellendi.
        case updated
        /// Hedef kaynakla aynı ya da kaynaktan ileride; dokunulmadı.
        case kept
        /// Hedefte konuşmanın farklı ilerlemiş bir sürümü vardı; yedeği alınıp kaynak yazıldı.
        case backedUp(URL)
    }

    /// - `wholeLinesOnly`: kaynağa o an yazılıyor olabilir; satır sonuyla bitmeyen son parça kopyalanmaz.
    static func copy(from original: URL, to target: URL, wholeLinesOnly: Bool = false, now: Date = Date()) throws -> Outcome {
        let files = FileManager.default
        guard files.fileExists(atPath: original.path(percentEncoded: false)) else { return .sourceMissing }
        var source = original
        var trimmed: URL?
        defer { if let trimmed { try? files.removeItem(at: trimmed) } }
        if wholeLinesOnly {
            let data = try Data(contentsOf: original)
            if data.last != 0x0A {
                let whole = data.lastIndex(of: 0x0A).map { data.prefix(through: $0) } ?? Data()
                let url = files.temporaryDirectory.appending(path: "kokpit-tam-satir-\(UUID().uuidString).jsonl")
                try whole.write(to: url)
                source = url
                trimmed = url
            }
        }
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard files.fileExists(atPath: target.path(percentEncoded: false)) else {
            try files.copyItem(at: source, to: target)
            return .copied
        }
        let new = try Data(contentsOf: source, options: .mappedIfSafe)
        let old = try Data(contentsOf: target, options: .mappedIfSafe)
        if old.count >= new.count, old.prefix(new.count) == new { return .kept }
        let isOlderCopy = new.prefix(old.count) == old
        var backup: URL?
        if !isOlderCopy {
            // `.jsonl` ile bitmediği için Claude Code bunu konuşma saymaz.
            let stamp = Date.FormatStyle.dateTime.year().month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
                .locale(Locale(identifier: "en_US_POSIX"))
            let digits = now.formatted(stamp).filter(\.isNumber)
            let url = target.appendingPathExtension("kokpit-yedek-\(digits)")
            try files.copyItem(at: target, to: url)
            backup = url
        }
        // Önce yanına yazılır, sonra yerine konur: yarım kalan bir kopya hedefi bozmaz.
        let staging = target.appendingPathExtension("kokpit-gecici")
        try? files.removeItem(at: staging)
        try files.copyItem(at: source, to: staging)
        _ = try files.replaceItemAt(target, withItemAt: staging)
        return backup.map(Outcome.backedUp) ?? .updated
    }
}

/// Limit hatasıyla duran sekmeyi, limit yeniden açılınca kendiliğinden sürdürür. Yalnızca kullanıcının açtığı sekmelerde
/// (ya da ayar açıksa bütün Claude sekmelerinde) çalışır; istem gerçekten gönderilir ve o hesabın kullanımından harcar.
@MainActor
enum AutoResume {
    /// Sıfırlanma anından sonra beklenen pay: Anthropic tarafında pencere birkaç saniye geç açılabilir.
    static let margin: TimeInterval = 90

    /// Sekme sıfırlanınca devam edecekse ve an biliniyorsa o an (pay dahil).
    static func due(for session: Session, store: WorkspaceStore, usage: UsageMonitor) -> Date? {
        guard store.resumesAfterLimit(session.id), let hit = usage.limitHits[session.id] else { return nil }
        return hit.resumeDate(snapshot: usage.limits[store.account(session.accountID).id])?.addingTimeInterval(margin)
    }

    /// Kendiliğinden devam edecek sekmelerin kayıtlarına bakar; zamanı gelenlere devam istemini gönderir.
    static func tick(store: WorkspaceStore, usage: UsageMonitor, now: Date = Date()) async {
        for entry in store.claudeSessions where store.resumesAfterLimit(entry.session.id) && store.isRunning(entry.session.id) {
            await usage.refreshLimitHit(entry.session, conversationID: store.conversationID(of: entry.session),
                                        directory: entry.directory, configDir: entry.configDir)
            guard let hit = usage.limitHits[entry.session.id], let due = due(for: entry.session, store: store, usage: usage), now >= due else { continue }
            store.sendResume(entry.session.id, hit: hit.date, text: SwitchBanner.resumeDraft, now: now)
        }
    }
}
