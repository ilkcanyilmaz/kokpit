import Foundation

/// Claude Code'un diske yazdığı bir konuşma. Başlık yalnızca ekranda gösterilir; saklanmaz, loglanmaz.
struct Conversation: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var modified: Date
}

/// Yeni sekme menüsündeki önceki konuşma: hangi hesabın klasöründe olduğuyla birlikte.
struct RecentConversation: Identifiable, Equatable, Sendable {
    var conversationID: String
    var title: String
    var modified: Date
    var account: Account.ID
    var accountName: String
    var id: String { "\(account)-\(conversationID)" }

    /// Menü satırı: kısaltılmış başlık, göreli zaman ve gerekirse hesap adı.
    func menuTitle(showsAccount: Bool, now: Date = .now, maxLength: Int = 60) -> String {
        let short = title.count > maxLength ? String(title.prefix(maxLength - 1)) + "…" : title
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.dateTimeStyle = .named
        // Foundation biçimleyicisine SwiftUI'nin `locale` ortamı ulaşmaz.
        formatter.locale = AppLanguage.locale
        let when = formatter.localizedString(for: modified, relativeTo: now)
        return showsAccount ? "\(short) · \(when) · \(accountName)" : "\(short) · \(when)"
    }
}

/// Bir Claude sekmesinin nasıl başlatılacağı.
enum ClaudeLaunch: Equatable, Sendable {
    /// Yeni konuşma; kimliği uygulama verir ki yeniden açılışta aynı konuşmaya dönülebilsin.
    case fresh(id: String)
    case resume(id: String)
    /// Konuşma Claude'un arka planında sürüyor; sekme ona bağlanır.
    case attach(job: String)
    /// Geçmişten açılmış ama dosyası artık bulunmayan konuşma: kimlik vermeden başlat.
    case plain

    /// - `isNew`: sekmeye yeni bir konuşma kimliği verildi (hesap değişince yeni konuşma); dosyası henüz yoksa o kimlikle başlar.
    static func decide(sessionID: Session.ID, conversationID: String?, isNew: Bool = false, exists: (String) -> Bool) -> ClaudeLaunch {
        let own = sessionID.uuidString.lowercased()
        if let conversationID {
            if exists(conversationID) { return .resume(id: conversationID) }
            return isNew ? .fresh(id: conversationID) : .plain
        }
        return exists(own) ? .resume(id: own) : .fresh(id: own)
    }

    /// Süreç başlarken çağrılır: sürdürülecek konuşma arka planda sürüyorsa ona bağlanmayı seçer.
    func attachingToBackground(_ job: (String) -> String?) -> ClaudeLaunch {
        guard case .resume(let id) = self, let job = job(id) else { return self }
        return .attach(job: job)
    }
}

/// Hesap klasöründeki `projects/<proje>/<kimlik>.jsonl` dosyalarını okur. Hiçbir şey yazmaz.
enum HistoryReader {
    /// Claude Code'un yazdığı kayıt dosyası mı. Konuşma kimlikleri (UUID) ve alt ajan adları (`agent-…`) yalnızca harf,
    /// rakam, `-` ve `_` içerir. Eşitleme araçlarının bıraktığı kopyalar (Syncthing'in `.sync-conflict-…`, Dropbox'ın
    /// "conflicted copy", iCloud'un " 2" eki) ayrı konuşma sayılmaz: hem listede yinelenir hem de her taramada boşuna okunurlar.
    static func isRecord(_ file: URL) -> Bool {
        guard file.pathExtension == "jsonl" else { return false }
        let name = file.deletingPathExtension().lastPathComponent
        return !name.isEmpty && name.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
    }

    /// Claude Code proje yolundaki harf ve rakam dışı her karakteri `-` yapar.
    static func encodedDirectoryName(for path: String) -> String {
        String(path.unicodeScalars.map { scalar -> Character in
            let isAlphanumeric = scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar))
            return isAlphanumeric ? Character(scalar) : "-"
        })
    }

    /// Claude Code çalışma klasörünü sembolik bağları çözerek kaydeder (`/tmp` → `/private/tmp`).
    static func resolved(_ path: String) -> String {
        guard let pointer = realpath(path, nil) else { return path }
        defer { free(pointer) }
        return String(cString: pointer)
    }

    static func directory(projectPath: String, configDir: String?, home: URL) -> URL {
        let base = configDir.map { URL(filePath: $0) } ?? home.appending(path: ".claude")
        return base.appending(path: "projects").appending(path: encodedDirectoryName(for: resolved(projectPath)))
    }

    static func exists(id: String, projectPath: String, configDir: String?, home: URL) -> Bool {
        let file = directory(projectPath: projectPath, configDir: configDir, home: home).appending(path: "\(id).jsonl")
        return FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
    }

    /// Claude Code'un konuşmaya verdiği ad: önce kullanıcının /rename ile verdiği, yoksa Claude'un ürettiği özet başlık.
    static func sessionTitle(of file: URL) -> String? { TitleCache.shared.sessionTitle(of: file) }

    /// Claude Code başka hesaptan gelen ya da dallanan konuşmanın başlığına " (Branch)", " (Branch 2)" ekler; başlığı
    /// olmayan konuşmaya "Branched session" adını verir. İkisi de sekme adı olarak bir şey söylemez: ek atılır, genel ad
    /// başlık sayılmaz.
    static func cleanTitle(_ title: String) -> String? {
        var text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        while let range = text.range(of: #"\s*\(Branch(?: \d+)?\)$"#, options: .regularExpression) { text.removeSubrange(range) }
        return text.isEmpty || text == "Branched session" ? nil : text
    }

    /// Adı Claude Code mu verdi: başka hesaba taşınan ya da dallanan konuşmanın adı " (Branch)" ile biter ya da genel addır.
    static func isBranchName(_ title: String) -> Bool {
        cleanTitle(title) != title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Sekme adı: Claude'un başlığı, yoksa kullanıcının ilk iletisi. Dallanan konuşmada ilk konuşmanın adıdır.
    static func displayTitle(of file: URL) -> String? {
        TitleCache.shared.title(of: file).map { String($0.prefix(80)) }
    }

    /// Klasördeki kayıtlar, en yeni önce; içerikleri okunmaz.
    private static func records(in directory: URL) -> [(file: URL, modified: Date)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return [] }
        return files.filter(isRecord).compactMap { file in
            (try? file.resourceValues(forKeys: Set(keys)).contentModificationDate).map { (file, $0) }
        }
        .sorted { $0.modified > $1.modified }
    }

    /// En yeni konuşmalar önce. Başlık Claude'un özetidir; yoksa kullanıcının ilk iletisi.
    static func conversations(projectPath: String, configDir: String?, home: URL, limit: Int = 40) -> [Conversation] {
        records(in: directory(projectPath: projectPath, configDir: configDir, home: home)).prefix(limit).compactMap { file, date in
            guard let title = TitleCache.shared.title(of: file) else { return nil }
            return Conversation(id: file.deletingPathExtension().lastPathComponent, title: title, modified: date)
        }
    }

    /// Projenin tüm hesaplardaki son konuşmaları, en yeni önce. Açık sekmelerdeki konuşmalar (`open`) listelenmez.
    /// Hesapların konuşma klasörleri bağlantıyla paylaşılıyorsa aynı kayıt bir kez listelenir: önce `preferred` hesabı,
    /// sonra listedeki sırayla ilk hesap kaydı sahiplenir. Ayrı klasörlerdeki kopyalar ayrı konuşmalardır, ikisi de kalır.
    /// Yalnızca listeye girecek kayıtlar açılır; görev iptal edilirse kalanlar okunmaz.
    static func recent(projectPath: String, accounts: [Account], excluding open: Set<String>, preferred: Account.ID? = nil,
                       home: URL, limit: Int = 12, perAccount: Int = 40) -> [RecentConversation] {
        let ordered = accounts.filter { $0.id == preferred } + accounts.filter { $0.id != preferred }
        var seen: Set<String> = []
        var candidates: [(file: URL, id: String, modified: Date, account: Account)] = []
        for account in ordered {
            let folder = directory(projectPath: projectPath, configDir: account.configDir, home: home).resolvingSymlinksInPath()
            for record in records(in: folder).prefix(perAccount) {
                let id = record.file.deletingPathExtension().lastPathComponent
                guard !open.contains(id), seen.insert(record.file.path(percentEncoded: false)).inserted else { continue }
                candidates.append((record.file, id, record.modified, account))
            }
        }
        var found: [RecentConversation] = []
        for candidate in candidates.sorted(by: { $0.modified > $1.modified }) {
            guard found.count < limit, !Task.isCancelled else { break }
            guard let title = TitleCache.shared.title(of: candidate.file) else { continue }
            found.append(RecentConversation(conversationID: candidate.id, title: title, modified: candidate.modified,
                                            account: candidate.account.id, accountName: candidate.account.name))
        }
        return found
    }

    /// Kullanıcının ilk iletisi. Sıkıştırılmış konuşmanın devamında ilk ileti Claude'un özetidir: özet kullanıcının asıl
    /// isteğini tırnak içinde aktarıyorsa ad odur. Sonra çoğu zaman "devam et" gibi kısa yanıtlar gelir: üç sözcükten kısa
    /// iletiler ancak daha uzunu yoksa kullanılır.
    /// Dosyanın yalnızca başı okunur; konuşmalar çok büyük olabilir.
    static func title(of file: URL, maxBytes: Int = 262_144) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes) else { return nil }
        var short: String?
        for line in data.split(separator: 0x0A) {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  object["type"] as? String == "user",
                  object["isSidechain"] as? Bool != true, object["isMeta"] as? Bool != true,
                  let message = object["message"] as? [String: Any] else { continue }
            let text: String?
            if let string = message["content"] as? String {
                text = string
            } else if let parts = message["content"] as? [[String: Any]] {
                text = parts.first { $0["type"] as? String == "text" }?["text"] as? String
            } else {
                text = nil
            }
            if object["isCompactSummary"] as? Bool == true {
                if let text, let request = requestTitle(inSummary: text) { return request }
                continue
            }
            // Komut ve sistem etiketleriyle başlayan satırlar kullanıcının yazdığı ileti değildir.
            guard let text, let first = text.split(whereSeparator: \.isNewline).first(where: { !$0.allSatisfy(\.isWhitespace) }),
                  !text.hasPrefix("<") else { continue }
            let candidate = String(first.trimmingCharacters(in: .whitespaces).prefix(120))
            if candidate.split(whereSeparator: \.isWhitespace).count >= 3 { return candidate }
            if short == nil { short = candidate }
        }
        return short
    }

    /// Sıkıştırma özetinin "Primary Request and Intent" bölümünde tırnak içinde aktarılan ilk kullanıcı isteği.
    static func requestTitle(inSummary summary: String) -> String? {
        guard let marker = summary.range(of: "Primary Request") else { return nil }
        let section = summary[marker.upperBound...].prefix(1_000)
        guard let open = section.firstIndex(where: { $0 == "\"" || $0 == "“" }) else { return nil }
        let rest = section[section.index(after: open)...]
        guard let close = rest.firstIndex(where: { $0 == "\"" || $0 == "”" }),
              let first = rest[..<close].split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces),
              first.split(whereSeparator: \.isWhitespace).count >= 3 else { return nil }
        return String(first.prefix(120))
    }
}
