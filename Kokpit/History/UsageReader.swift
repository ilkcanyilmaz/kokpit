import Foundation

/// Claude Code'un konuşma kayıtlarından toplanan token sayıları. Limit yüzdesi değildir; yalnızca yerel kayıtların toplamıdır.
struct TokenUsage: Equatable, Sendable {
    var input = 0
    var output = 0
    var cacheWrite = 0
    var cacheRead = 0

    /// Önbellekten okunanlar hariç işlenen token.
    var processed: Int { input + output + cacheWrite }

    static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        TokenUsage(input: lhs.input + rhs.input, output: lhs.output + rhs.output,
                   cacheWrite: lhs.cacheWrite + rhs.cacheWrite, cacheRead: lhs.cacheRead + rhs.cacheRead)
    }
}

/// Bir Claude oturumunun konuşma kaydından okunan özet.
struct SessionStats: Equatable, Sendable {
    var model: String?
    var effort: String?
    /// Oturum boyunca harcanan toplam.
    var total = TokenUsage()
    /// Son yanıtta modele giden token sayısı: bağlamın o anki doluluğu.
    var context = 0
}

enum UsageReader {
    private static let marker = Data(#""usage":{"#.utf8)
    private static let newline = Data([0x0A])

    /// Dosyadaki her yanıt için zaman damgasını ve kullanımı verir. Kayıtlar gigabaytlarca olabildiği için dosya
    /// satırlara bölünmez: yalnızca kullanım içeren satırlar bulunur ve yalnızca onlar ayrıştırılır.
    /// Aynı yanıt birden çok satıra bölünüp kullanımı yinelediği için satırlar ileti kimliğine göre tekilleştirilir.
    static func scan(_ file: URL, _ body: (_ timestamp: String, _ usage: TokenUsage, _ model: String?, _ effort: String?) -> Void) {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return }
        var seen = Set<String>()
        var position = data.startIndex
        while position < data.endIndex, let hit = data.range(of: marker, in: position..<data.endIndex) {
            let lineStart = data.range(of: newline, options: .backwards, in: position..<hit.lowerBound)?.upperBound ?? position
            let lineEnd = data.range(of: newline, in: hit.upperBound..<data.endIndex)?.lowerBound ?? data.endIndex
            position = lineEnd
            guard let object = try? JSONSerialization.jsonObject(with: data[lineStart..<lineEnd]) as? [String: Any],
                  object["type"] as? String == "assistant",
                  let message = object["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any] else { continue }
            if let id = message["id"] as? String, !seen.insert(id).inserted { continue }
            body(object["timestamp"] as? String ?? "", TokenUsage(
                input: usage["input_tokens"] as? Int ?? 0,
                output: usage["output_tokens"] as? Int ?? 0,
                cacheWrite: usage["cache_creation_input_tokens"] as? Int ?? 0,
                cacheRead: usage["cache_read_input_tokens"] as? Int ?? 0
            ), message["model"] as? String, object["effort"] as? String)
        }
    }

    /// Kayıtlardaki zaman damgası biçimi (UTC, milisaniyeli); aynı biçimdeki metinler sıralı karşılaştırılabilir.
    private static func stamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    /// Tek konuşma dosyasının toplamı. `since` verilirse daha eski satırlar sayılmaz.
    static func usage(of file: URL, since: Date? = nil) -> TokenUsage {
        let limit = since.map(stamp)
        var total = TokenUsage()
        scan(file) { timestamp, usage, _, _ in
            if let limit, !timestamp.isEmpty, timestamp < limit { return }
            total = total + usage
        }
        return total
    }

    /// Kayıt yoksa ya da içinde henüz yanıt yoksa `nil`.
    static func sessionStats(of file: URL) -> SessionStats? {
        var stats = SessionStats()
        var found = false
        scan(file) { _, usage, model, effort in
            found = true
            if let effort { stats.effort = effort }
            stats.total = stats.total + usage
            stats.context = usage.input + usage.cacheRead + usage.cacheWrite
            // "<synthetic>" gibi yer tutucular model adı değildir.
            if let model, !model.hasPrefix("<") { stats.model = model }
        }
        return found ? stats : nil
    }

    /// Bir konuşmaya ait kayıt dosyası: konuşmanın kendisi ya da alt ajanlarından biri.
    struct RecordFile: Equatable, Sendable {
        /// `projects` altındaki klasörün adı (kodlanmış çalışma klasörü).
        var directory: String
        var conversationID: String
        var file: URL
    }

    /// Hesabın `earliest`ten beri değişmiş bütün kayıt dosyaları. Alt ajanların kayıtları
    /// (`<konuşma>/subagents/*.jsonl`) ait oldukları konuşmayla birlikte verilir.
    static func records(configDir: String?, home: URL, modifiedSince earliest: Date) -> [RecordFile] {
        let base = (configDir.map { URL(filePath: $0) } ?? home.appending(path: ".claude")).appending(path: "projects")
        let files = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey]
        func isRecent(_ file: URL) -> Bool {
            file.pathExtension == "jsonl" && ((try? file.resourceValues(forKeys: Set(keys)).contentModificationDate).flatMap { $0 } ?? .distantPast) >= earliest
        }
        var result: [RecordFile] = []
        for project in (try? files.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? [] {
            let directory = project.lastPathComponent
            for item in (try? files.contentsOfDirectory(at: project, includingPropertiesForKeys: keys)) ?? [] {
                if isRecent(item) {
                    result.append(RecordFile(directory: directory, conversationID: item.deletingPathExtension().lastPathComponent, file: item))
                } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    for agent in (try? files.contentsOfDirectory(at: item.appending(path: "subagents"), includingPropertiesForKeys: keys)) ?? [] where isRecent(agent) {
                        result.append(RecordFile(directory: directory, conversationID: item.lastPathComponent, file: agent))
                    }
                }
            }
        }
        return result
    }

    /// Verilen dosyaların her biri için, her başlangıç tarihinden beri kullanılan token; dosyalar koşut ve bir kez okunur.
    private static func totals(of list: [URL], since dates: [Date]) -> [[TokenUsage]] {
        let limits = dates.map(stamp)
        let box = PerFile(count: list.count, width: dates.count)
        DispatchQueue.concurrentPerform(iterations: list.count) { index in
            var partial = Array(repeating: TokenUsage(), count: limits.count)
            scan(list[index]) { timestamp, usage, _, _ in
                for (bucket, limit) in limits.enumerated() where timestamp.isEmpty || timestamp >= limit {
                    partial[bucket] = partial[bucket] + usage
                }
            }
            box.set(index, partial)
        }
        return box.result
    }

    private final class PerFile: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [[TokenUsage]]

        init(count: Int, width: Int) { values = Array(repeating: Array(repeating: TokenUsage(), count: width), count: count) }

        func set(_ index: Int, _ value: [TokenUsage]) {
            lock.lock()
            values[index] = value
            lock.unlock()
        }

        var result: [[TokenUsage]] {
            lock.lock()
            defer { lock.unlock() }
            return values
        }
    }

    /// Hesabın bütün projelerinde, verilen her başlangıç tarihinden beri kullanılan token (alt ajanlar dahil).
    static func usage(configDir: String?, home: URL, since dates: [Date]) -> [TokenUsage] {
        guard let earliest = dates.min() else { return [] }
        let files = records(configDir: configDir, home: home, modifiedSince: earliest).map(\.file)
        return totals(of: files, since: dates).reduce(into: Array(repeating: TokenUsage(), count: dates.count)) { sum, row in
            for index in sum.indices { sum[index] = sum[index] + row[index] }
        }
    }

    /// Bir konuşmanın (alt ajanlarıyla birlikte) verilen her başlangıç tarihinden beri kullandığı token.
    struct ConversationSpend: Equatable, Sendable {
        var directory: String
        var conversationID: String
        /// Konuşmanın kendi kaydı; yalnızca alt ajan kaydı bulunduysa `nil`.
        var file: URL?
        var periods: [TokenUsage]
    }

    /// Hesabın konuşma başına kullanımı; hiç kullanımı olmayan konuşmalar verilmez.
    static func spend(configDir: String?, home: URL, since dates: [Date]) -> [ConversationSpend] {
        guard let earliest = dates.min() else { return [] }
        let list = records(configDir: configDir, home: home, modifiedSince: earliest)
        let rows = totals(of: list.map(\.file), since: dates)
        var order: [String] = []
        var merged: [String: ConversationSpend] = [:]
        for (record, row) in zip(list, rows) {
            let key = "\(record.directory)/\(record.conversationID)"
            let isMain = record.file.deletingPathExtension().lastPathComponent == record.conversationID
            if var existing = merged[key] {
                for index in existing.periods.indices { existing.periods[index] = existing.periods[index] + row[index] }
                if isMain { existing.file = record.file }
                merged[key] = existing
            } else {
                order.append(key)
                merged[key] = ConversationSpend(directory: record.directory, conversationID: record.conversationID,
                                                file: isMain ? record.file : nil, periods: row)
            }
        }
        return order.compactMap { merged[$0] }.filter { $0.periods.contains { $0.processed > 0 } }
    }

    /// Kaydın başındaki çalışma klasörü (`"cwd":"…"`); Kokpit'te proje olmayan klasörlere ad vermek için.
    static func workingDirectory(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 64 * 1024) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        guard let match = text.firstMatch(of: /"cwd":"((?:[^"\\]|\\.)*)"/) else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data("\"\(match.1)\"".utf8), options: .fragmentsAllowed)) as? String
    }

    static func usage(configDir: String?, home: URL, since: Date) -> TokenUsage {
        usage(configDir: configDir, home: home, since: [since]).first ?? TokenUsage()
    }
}

extension UsageReader {
    /// "O günden beri" toplamlarını (bugünden geriye) günlük değerlere çevirir: [bugün, dünden beri, …] → [bugün, dün, …].
    static func daily(fromCumulative totals: [Int]) -> [Int] {
        totals.enumerated().map { index, total in max(total - (index > 0 ? totals[index - 1] : 0), 0) }
    }
}

extension Int {
    /// "184 B", "4,2 Mn" (İngilizcede "184K", "4.2M") gibi kısa gösterim.
    var compactTokens: String {
        formatted(.number.notation(.compactName).locale(AppLanguage.locale))
    }
}

/// Hangi proje ve konuşma ne kadar token harcadı: bugün ve son 7 gün, hesap hesap. Yalnızca ekranda gösterilir.
struct SpendReport: Equatable, Sendable {
    enum Period: String, CaseIterable, Sendable {
        case today, week

        var title: String {
            switch self {
            case .today: String(localized: "Bugün")
            case .week: String(localized: "Son 7 gün")
            }
        }
    }

    struct Item: Equatable, Sendable, Identifiable {
        var account: Account.ID
        /// `projects` altındaki klasör adı.
        var directory: String
        var conversationID: String
        var title: String?
        var today: Int
        var week: Int

        var id: String { "\(account)|\(directory)|\(conversationID)" }
        func tokens(_ period: Period) -> Int { period == .today ? today : week }
    }

    /// Kokpit'teki bir proje ve konuşma kayıtlarının bulunabileceği klasör adları (proje klasörü ve çalışma kopyaları).
    struct Folder: Equatable, Sendable {
        var name: String
        var directories: Set<String>
    }

    struct Group: Equatable, Sendable, Identifiable {
        var id: String
        var name: String
        /// Kokpit'te proje olarak ekli mi; değilse ad klasörden türetilmiştir.
        var isProject: Bool
        var items: [Item]

        func tokens(_ period: Period) -> Int { items.reduce(0) { $0 + $1.tokens(period) } }

        /// Hesap başına toplam; verilen hesap sırasıyla, kullanımı olmayanlar hariç.
        func byAccount(_ period: Period, order: [Account.ID]) -> [(account: Account.ID, tokens: Int)] {
            order.compactMap { id in
                let total = items.filter { $0.account == id }.reduce(0) { $0 + $1.tokens(period) }
                return total > 0 ? (id, total) : nil
            }
        }

        /// En çok harcayan konuşmalar başta; o dönemde kullanımı olmayanlar hariç.
        func top(_ period: Period, limit: Int) -> [Item] {
            Array(items.filter { $0.tokens(period) > 0 }.sorted { $0.tokens(period) > $1.tokens(period) }.prefix(limit))
        }
    }

    var groups: [Group] = []

    func total(_ period: Period) -> Int { groups.reduce(0) { $0 + $1.tokens(period) } }

    /// O dönemde kullanımı olan gruplar, en çok harcayan başta.
    func sorted(_ period: Period) -> [Group] {
        groups.filter { $0.tokens(period) > 0 }.sorted { $0.tokens(period) > $1.tokens(period) }
    }

    /// Kayıt klasörünün ait olduğu proje: klasör projenin kendisiyse, bilinen bir çalışma kopyasıysa ya da Claude Code'un
    /// proje altında açtığı çalışma kopyalarından biriyse (`<proje>/.claude/worktrees/…`).
    static func owner(of directory: String, in folders: [Folder]) -> Folder? {
        folders.first { $0.directories.contains(directory) }
            ?? folders.first { folder in folder.directories.contains { directory.hasPrefix($0 + "--claude-worktrees-") } }
    }

    /// - `names`: projeye ait olmayan klasörlerin okunabilir adı (çalışma klasörünün son parçası).
    static func build(items: [Item], folders: [Folder], names: [String: String]) -> SpendReport {
        var order: [String] = []
        var groups: [String: Group] = [:]
        for item in items where item.week > 0 || item.today > 0 {
            let folder = owner(of: item.directory, in: folders)
            let id = folder.map { "proje:\($0.name)" } ?? "klasör:\(item.directory)"
            if groups[id] == nil {
                order.append(id)
                groups[id] = Group(id: id, name: folder?.name ?? names[item.directory] ?? item.directory, isProject: folder != nil, items: [])
            }
            groups[id]?.items.append(item)
        }
        return SpendReport(groups: order.compactMap { groups[$0] })
    }
}
