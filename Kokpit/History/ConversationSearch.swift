import Foundation

/// Bir konuşma kaydında bulunan eşleşme.
struct SearchHit: Identifiable, Equatable, Sendable {
    var conversationID: String
    /// Konuşmanın yapıldığı klasör (kayıttaki `cwd`).
    var directory: String
    var title: String
    var snippet: String
    var modified: Date
    /// Kayıt dosyasının bağlantılar çözülmüş yolu: hesaplar klasörlerini paylaşıyorsa aynı kayıt aynı yolu verir.
    var file: String = ""
    var id: String { directory + "|" + conversationID }
}

/// Bir hesabın bütün projelerindeki konuşma kayıtlarında tam metin arar. Yalnızca okur; sonuçlar ekranda gösterilir,
/// saklanmaz ve loglanmaz.
enum ConversationSearch {
    static let minimumLength = 3

    static func search(_ query: String, configDir: String?, home: URL, limit: Int = 25) async -> [SearchHit] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= minimumLength else { return [] }
        let root = (configDir.map { URL(filePath: $0) } ?? home.appending(path: ".claude")).appending(path: "projects")
        let rootPath = root.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: rootPath) else { return [] }
        // Sorgu argüman olarak değil dosyadan verilir: süreç argümanlarında Türkçe harfler ayrıştırılmış biçime
        // (ş → s + işaret) çevrilir ve kayıtlardaki yazımla eşleşmez.
        let scratch = FileManager.default.temporaryDirectory.appending(path: "kokpit-ara-\(UUID().uuidString)")
        let single = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let fixed = scratch.appending(path: "duz.txt"), pattern = scratch.appending(path: "desen.txt")
        do {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            try Data(single.utf8).write(to: fixed)
            try Data((".{0,50}" + escaped(single) + ".{0,70}").utf8).write(to: pattern)
        } catch {
            return []
        }
        defer { try? FileManager.default.removeItem(at: scratch) }
        // Kayıtlar gigabaytlarca olabilir: dosyalar boyuta göre dengeli öbeklere bölünür ve öbekler sınırlı sayıda
        // grep süreciyle aynı anda taranır. Görev iptal edilirse süreçler sonlandırılır.
        let patternPath = pattern.path(percentEncoded: false), fixedPath = fixed.path(percentEncoded: false)
        let matched = await withTaskGroup(of: [String].self) { group in
            for chunk in chunks(of: conversationFiles(in: root), count: parallelism) {
                group.addTask {
                    let output = await GitService.run(tool: "grep", ["-l", "-i", "-F", "-f", fixedPath, "--"] + chunk, in: rootPath)
                    return output.stdout.split(whereSeparator: \.isNewline).map(String.init)
                }
            }
            var all: [String] = []
            for await part in group { all += part }
            return all
        }
        guard !Task.isCancelled else { return [] }
        let dated = matched.map { URL(filePath: $0) }.compactMap { file -> (URL, Date)? in
            guard let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return nil }
            return (file, date)
        }
        var hits: [SearchHit] = []
        for (file, date) in dated.sorted(by: { $0.1 > $1.1 }).prefix(limit) {
            guard let directory = workingDirectory(of: file),
                  let title = HistoryReader.displayTitle(of: file) else { continue }
            let found = await GitService.run(tool: "grep", ["-i", "-o", "-m", "1", "-E", "-f", patternPath, file.path(percentEncoded: false)], in: rootPath)
            let raw = found.stdout.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            hits.append(SearchHit(conversationID: file.deletingPathExtension().lastPathComponent, directory: directory,
                                  title: title, snippet: clean(raw), modified: date,
                                  file: file.resolvingSymlinksInPath().path(percentEncoded: false)))
        }
        return hits
    }

    static let parallelism = 8

    /// Aynı kayıt dosyası birden çok hesapta bulunduysa (hesaplar konuşma klasörlerini paylaşıyorsa) bir kez kalır:
    /// `preferred` hesabınki, o yoksa ilk bulunan. Sıra korunur.
    nonisolated static func distinct(_ results: [(hit: SearchHit, account: Account.ID)],
                                     preferred: (SearchHit) -> Account.ID?) -> [(hit: SearchHit, account: Account.ID)] {
        var positions: [String: Int] = [:]
        var output: [(hit: SearchHit, account: Account.ID)] = []
        for result in results {
            if let position = positions[result.hit.file] {
                if result.account == preferred(result.hit) { output[position] = result }
            } else {
                positions[result.hit.file] = output.count
                output.append(result)
            }
        }
        return output
    }

    /// `projects/<proje>/<kimlik>.jsonl` dosyaları. Alt klasörlerdeki yardımcı ajan kayıtları alınmaz.
    static func conversationFiles(in root: URL) -> [(path: String, size: Int)] {
        let manager = FileManager.default
        let folders = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.flatMap { folder -> [(path: String, size: Int)] in
            let files = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            return files.filter { $0.pathExtension == "jsonl" }.map {
                ($0.path(percentEncoded: false), (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
    }

    /// Dosyaları toplam boyutu yakın `count` öbeğe dağıtır: en büyükten başlayıp her birini en hafif öbeğe koyar.
    static func chunks(of files: [(path: String, size: Int)], count: Int) -> [[String]] {
        var buckets = Array(repeating: (paths: [String](), size: 0), count: max(count, 1))
        for file in files.sorted(by: { $0.size > $1.size }) {
            let lightest = buckets.indices.min { buckets[$0].size < buckets[$1].size } ?? 0
            buckets[lightest].paths.append(file.path)
            buckets[lightest].size += file.size
        }
        return buckets.map(\.paths).filter { !$0.isEmpty }
    }

    /// Düzenli ifade özel karakterlerinin önüne ters bölü koyar.
    static func escaped(_ text: String) -> String {
        String(text.flatMap { #".[]{}()*+?^$|\\"#.contains($0) ? ["\\", $0] : [$0] })
    }

    /// Ham JSON parçasını okunur hale getirir: kaçışlar ve satır sonları boşluk olur.
    static func clean(_ raw: String) -> String {
        var text = raw
        for (old, new) in [("\\n", " "), ("\\t", " "), ("\\r", " "), ("\\\"", "\""), ("\\\\", "\\")] {
            text = text.replacingOccurrences(of: old, with: new)
        }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Kaydın başındaki `cwd` alanı: konuşmanın yapıldığı klasör.
    static func workingDirectory(of file: URL, maxBytes: Int = 131_072) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes) else { return nil }
        for line in data.split(separator: 0x0A) {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let directory = object["cwd"] as? String, directory.hasPrefix("/") else { continue }
            return directory
        }
        return nil
    }
}
