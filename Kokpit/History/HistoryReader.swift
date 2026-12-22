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
        // Foundation biçimleyicisine SwiftUI'nin `locale` ortamı ulaşmaz; arayüz Türkçe olduğundan dil sabitlenir.
        formatter.locale = Locale(identifier: "tr")
        let when = formatter.localizedString(for: modified, relativeTo: now)
        return showsAccount ? "\(short) · \(when) · \(accountName)" : "\(short) · \(when)"
    }
}

/// Bir Claude sekmesinin nasıl başlatılacağı.
enum ClaudeLaunch: Equatable, Sendable {
    /// Yeni konuşma; kimliği uygulama verir ki yeniden açılışta aynı konuşmaya dönülebilsin.
    case fresh(id: String)
    case resume(id: String)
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
}

/// Hesap klasöründeki `projects/<proje>/<kimlik>.jsonl` dosyalarını okur. Hiçbir şey yazmaz.
enum HistoryReader {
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
    /// Kayıt çok büyük olabildiği için satırlara bölünmez; ilgili satır sondan aranır.
    static func sessionTitle(of file: URL) -> String? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        let newline = Data([0x0A])
        for (type, key) in [("custom-title", "customTitle"), ("ai-title", "aiTitle")] {
            guard let hit = data.range(of: Data(#""type":"\#(type)""#.utf8), options: .backwards) else { continue }
            let start = data.range(of: newline, options: .backwards, in: data.startIndex..<hit.lowerBound)?.upperBound ?? data.startIndex
            let end = data.range(of: newline, in: hit.upperBound..<data.endIndex)?.lowerBound ?? data.endIndex
            guard let object = try? JSONSerialization.jsonObject(with: data[start..<end]) as? [String: Any],
                  object["type"] as? String == type,
                  let title = (object[key] as? String).flatMap(cleanTitle) else { continue }
            return title
        }
        return nil
    }

    /// Claude Code başka hesaptan gelen ya da dallanan konuşmanın başlığına " (Branch)", " (Branch 2)" ekler; başlığı
    /// olmayan konuşmaya "Branched session" adını verir. İkisi de sekme adı olarak bir şey söylemez: ek atılır, genel ad
    /// başlık sayılmaz.
    static func cleanTitle(_ title: String) -> String? {
        var text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        while let range = text.range(of: #"\s*\(Branch(?: \d+)?\)$"#, options: .regularExpression) { text.removeSubrange(range) }
        return text.isEmpty || text == "Branched session" ? nil : text
    }

    /// Sekme adı: Claude'un başlığı, yoksa kullanıcının ilk iletisi.
    static func displayTitle(of file: URL) -> String? {
        (sessionTitle(of: file) ?? title(of: file)).map { String($0.prefix(80)) }
    }

    /// En yeni konuşmalar önce. Başlık Claude'un özetidir; yoksa kullanıcının ilk iletisi.
    static func conversations(projectPath: String, configDir: String?, home: URL, limit: Int = 40) -> [Conversation] {
        let directory = directory(projectPath: projectPath, configDir: configDir, home: home)
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return [] }
        let dated = files.filter { $0.pathExtension == "jsonl" }.compactMap { file -> (URL, Date)? in
            guard let date = try? file.resourceValues(forKeys: Set(keys)).contentModificationDate else { return nil }
            return (file, date)
        }
        return dated.sorted { $0.1 > $1.1 }.prefix(limit).compactMap { file, date in
            guard let title = sessionTitle(of: file) ?? title(of: file) else { return nil }
            return Conversation(id: file.deletingPathExtension().lastPathComponent, title: title, modified: date)
        }
    }

    /// Projenin tüm hesaplardaki son konuşmaları, en yeni önce. Açık sekmelerdeki konuşmalar (`open`) listelenmez.
    /// Hesapların konuşma klasörleri bağlantıyla paylaşılıyorsa aynı kayıt bir kez listelenir: önce `preferred` hesabı,
    /// sonra listedeki sırayla ilk hesap kaydı sahiplenir. Ayrı klasörlerdeki kopyalar ayrı konuşmalardır, ikisi de kalır.
    static func recent(projectPath: String, accounts: [Account], excluding open: Set<String>, preferred: Account.ID? = nil,
                       home: URL, limit: Int = 12) -> [RecentConversation] {
        let ordered = accounts.filter { $0.id == preferred } + accounts.filter { $0.id != preferred }
        var seen: Set<String> = []
        var all: [RecentConversation] = []
        for account in ordered {
            let folder = directory(projectPath: projectPath, configDir: account.configDir, home: home).resolvingSymlinksInPath()
            for conversation in conversations(projectPath: projectPath, configDir: account.configDir, home: home)
            where !open.contains(conversation.id) {
                guard seen.insert(folder.appending(path: "\(conversation.id).jsonl").path(percentEncoded: false)).inserted else { continue }
                all.append(RecentConversation(conversationID: conversation.id, title: conversation.title, modified: conversation.modified,
                                              account: account.id, accountName: account.name))
            }
        }
        return Array(all.sorted { $0.modified > $1.modified }.prefix(limit))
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
