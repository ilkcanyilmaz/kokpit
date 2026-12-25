import Foundation

/// Konuşma başlıklarını bellekte tutar. Kayıtlar yüzlerce MB olabilir ve başlığı olmayan kayıtta bütün dosya aranır;
/// değişmeyen dosya bir daha açılmaz, sonuna satır eklenen dosyanın yalnızca yeni satırlarına bakılır.
final class TitleCache: @unchecked Sendable {
    static let shared = TitleCache()

    /// Bir başlık türünün son bulunan değeri ve o türün nereye kadar arandığı.
    private struct Mark {
        var scanned = 0
        var title: String?
    }

    private struct Entry {
        var inode: UInt64
        var size: Int
        var modified: Date
        var custom = Mark()
        var generated = Mark()
        /// Claude'un başlığı yoksa kullanıcının ilk iletisi; henüz bakılmadıysa dıştaki `nil`.
        var first: String??
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var bytes = 0

    /// Başlık aramak için taranan toplam bayt; ölçüm ve testler için.
    var scannedBytes: Int { lock.withLock { bytes } }

    /// Claude Code'un konuşmaya verdiği ad: önce kullanıcının /rename ile verdiği, yoksa Claude'un ürettiği özet başlık.
    func sessionTitle(of file: URL) -> String? {
        entry(for: file).flatMap { $0.custom.title ?? $0.generated.title }
    }

    /// Claude'un başlığı, yoksa kullanıcının ilk iletisi.
    func title(of file: URL) -> String? {
        guard var entry = entry(for: file) else { return nil }
        if let title = entry.custom.title ?? entry.generated.title { return title }
        if let first = entry.first { return first }
        let first = HistoryReader.title(of: file)
        entry.first = .some(first)
        lock.withLock { entries[file.path(percentEncoded: false)] = entry }
        return first
    }

    private func entry(for file: URL) -> Entry? {
        let path = file.path(percentEncoded: false)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.resolvingSymlinksInPath().path(percentEncoded: false)),
              let size = attributes[.size] as? Int, let modified = attributes[.modificationDate] as? Date,
              let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value else { return nil }
        let known = lock.withLock { entries[path] }
        if let known, known.inode == inode, known.size == size, known.modified == modified { return known }
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        // Claude Code kayda yalnızca ekler: aynı dosya büyüdüyse eski satırlar yeniden aranmaz.
        var entry = Entry(inode: inode, size: size, modified: modified)
        if let known, known.inode == inode, known.size < size, known.custom.scanned <= data.count, known.generated.scanned <= data.count {
            entry.custom = known.custom
            entry.generated = known.generated
        }
        var read = advance(&entry.custom, in: data, type: "custom-title", key: "customTitle")
        if entry.custom.title == nil { read += advance(&entry.generated, in: data, type: "ai-title", key: "aiTitle") }
        lock.withLock {
            entries[path] = entry
            bytes += read
        }
        return entry
    }

    /// Henüz bakılmamış satırlarda türün son satırını sondan arar. Kayıt çok büyük olabildiği için satırlara bölünmez.
    /// Yarım yazılmış son satır bir sonraki bakışta yeniden okunur.
    private func advance(_ mark: inout Mark, in data: Data, type: String, key: String) -> Int {
        let newline = Data([0x0A])
        let tail = mark.scanned..<data.count
        guard !tail.isEmpty else { return 0 }
        var read = tail.count
        if let hit = data.range(of: Data(#""type":"\#(type)""#.utf8), options: .backwards, in: tail) {
            read = data.count - hit.lowerBound
            let start = data.range(of: newline, options: .backwards, in: tail.lowerBound..<hit.lowerBound)?.upperBound ?? tail.lowerBound
            let end = data.range(of: newline, in: hit.upperBound..<data.count)?.lowerBound ?? data.count
            let object = (try? JSONSerialization.jsonObject(with: data[start..<end])) as? [String: Any]
            mark.title = object?["type"] as? String == type ? (object?[key] as? String).flatMap(HistoryReader.cleanTitle) : nil
        }
        mark.scanned = data.range(of: newline, options: .backwards, in: tail)?.upperBound ?? tail.lowerBound
        return read
    }
}
