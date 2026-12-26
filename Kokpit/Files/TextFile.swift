import CryptoKit
import Foundation

/// Dosyanın kendi kodlaması ve satır sonu; kaydederken aynısı yazılır.
struct TextFormat: Equatable, Codable, Sendable {
    enum Encoding: String, Codable, Sendable {
        case utf8, utf8BOM, utf16LE, utf16BE, windows1254

        var label: String {
            switch self {
            case .utf8: "UTF-8"
            case .utf8BOM: "UTF-8 BOM"
            case .utf16LE: "UTF-16 LE"
            case .utf16BE: "UTF-16 BE"
            case .windows1254: "Windows-1254"
            }
        }

        var mark: [UInt8] {
            switch self {
            case .utf8BOM: [0xEF, 0xBB, 0xBF]
            case .utf16LE: [0xFF, 0xFE]
            case .utf16BE: [0xFE, 0xFF]
            case .utf8, .windows1254: []
            }
        }

        var foundation: String.Encoding {
            switch self {
            case .utf8, .utf8BOM: .utf8
            case .utf16LE: .utf16LittleEndian
            case .utf16BE: .utf16BigEndian
            case .windows1254: .windowsCP1254
            }
        }
    }

    /// `mixed`: dosyada birden çok satır sonu var; metin olduğu gibi tutulur ki dokunulmayan satırlar değişmesin.
    enum LineEnding: String, Codable, Sendable {
        case lf, crlf, cr, mixed

        var label: String {
            switch self {
            case .lf: "LF"
            case .crlf: "CRLF"
            case .cr: "CR"
            case .mixed: String(localized: "Karışık satır sonu")
            }
        }
    }

    var encoding = Encoding.utf8
    var lineEnding = LineEnding.lf
}

/// Diskteki dosyanın ucuz imzası; değişmediyse içerik yeniden okunmaz.
struct FileStamp: Equatable, Sendable {
    var size: Int
    var modified: Date
    var inode: UInt64

    /// Sembolik bağlantıda hedefin imzası döner. Dosya yoksa `nil`.
    init?(path: String) {
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        size = Int(info.st_size)
        modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
        inode = info.st_ino
    }
}

struct LoadedText: Equatable, Sendable {
    /// Satır sonları `\n`; karışıksa dosyadaki gibi.
    var text: String
    var format: TextFormat
    /// Dosyanın baytlarının özeti; kaydetmeden önce diskin değişip değişmediği bununla anlaşılır.
    var digest: String
    var stamp: FileStamp
    /// Dosyanın yalnızca başı okundu.
    var isTruncated = false
    /// Metin baytlara birebir geri çevrilemiyor; kaydedilirse bozulacağı için salt okunur açılır.
    var isLossy = false
}

enum FileContent: Equatable, Sendable {
    case text(LoadedText)
    case image, pdf
    case binary(size: Int)
    case missing
    case unreadable(String)
}

enum TextFileError: Error, Equatable {
    /// Dosya son okunduğundan beri diskte değişti.
    case changedOnDisk
    case missing
    /// Metin dosyanın kodlamasında yazılamıyor.
    case notEncodable(TextFormat.Encoding)
    case failed(String)

    var message: String {
        switch self {
        case .changedOnDisk: String(localized: "Dosya bu arada diskte değişti.")
        case .missing: String(localized: "Dosya diskte yok.")
        case .notEncodable(let encoding): String(localized: "Metinde \(encoding.label) kodlamasında olmayan bir karakter var. Dosya kaydedilmedi.")
        case .failed(let text): String(localized: "Kaydedilemedi: \(text)")
        }
    }
}

/// Kullanıcının dosyalarını okur ve yazar. Yazarken izinler, sembolik bağlantı, kodlama ve satır sonu korunur.
enum TextFile {
    /// Bundan büyük dosya renklendirilmez.
    static let plainLimit = 2_000_000
    /// Bundan büyük dosyanın yalnızca başı, salt okunur gösterilir.
    static let readLimit = 20_000_000

    private static let images: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp", "ico", "icns"]

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func load(_ path: String, limit: Int = readLimit) -> FileContent {
        guard let stamp = FileStamp(path: path) else { return .missing }
        let kind = (path as NSString).pathExtension.lowercased()
        if images.contains(kind) { return .image }
        if kind == "pdf" { return .pdf }
        let data: Data
        do {
            let handle = try FileHandle(forReadingFrom: URL(filePath: path))
            defer { try? handle.close() }
            data = try handle.read(upToCount: limit + 1) ?? Data()
        } catch {
            return .unreadable(error.localizedDescription)
        }
        let isTruncated = data.count > limit
        // Kesilen dosyada yarım kalan son satır gösterilmez; böylece çok baytlı bir harf de ortasından bölünmez.
        var shown = isTruncated ? Data(data.prefix(limit)) : data
        if isTruncated, let end = shown.lastIndex(of: 0x0A) { shown = Data(shown[...end]) }
        guard let (text, format) = decode(shown) else { return .binary(size: stamp.size) }
        let isLossy = !isTruncated && encode(text, format) != shown
        return .text(LoadedText(text: text, format: format, digest: digest(shown), stamp: stamp, isTruncated: isTruncated, isLossy: isLossy))
    }

    /// Metin değilse `nil`.
    static func decode(_ data: Data) -> (text: String, format: TextFormat)? {
        var encoding = TextFormat.Encoding.utf8
        var raw: String?
        if let marked = [TextFormat.Encoding.utf8BOM, .utf16LE, .utf16BE].first(where: { data.starts(with: $0.mark) }) {
            encoding = marked
            raw = String(data: data.dropFirst(marked.mark.count), encoding: marked.foundation)
        } else {
            if data.prefix(8000).contains(0) { return nil }
            raw = String(data: data, encoding: .utf8)
            if raw == nil {
                encoding = .windows1254
                raw = String(data: data, encoding: .windowsCP1254)
            }
        }
        guard let raw else { return nil }
        let ending = lineEnding(of: raw)
        let text = switch ending {
        case .crlf: raw.replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
        case .cr: raw.replacingOccurrences(of: "\r", with: "\n", options: .literal)
        case .lf, .mixed: raw
        }
        return (text, TextFormat(encoding: encoding, lineEnding: ending))
    }

    private static func lineEnding(of text: String) -> TextFormat.LineEnding {
        var lf = 0, crlf = 0, cr = 0
        var previous: UInt8 = 0
        for byte in text.utf8 {
            if byte == 0x0A {
                if previous == 0x0D { crlf += 1; cr -= 1 } else { lf += 1 }
            } else if byte == 0x0D {
                cr += 1
            }
            previous = byte
        }
        switch (lf > 0, crlf > 0, cr > 0) {
        case (_, false, false): return .lf
        case (false, true, false): return .crlf
        case (false, false, true): return .cr
        default: return .mixed
        }
    }

    /// Kodlamada karşılığı olmayan karakter varsa `nil`.
    static func encode(_ text: String, _ format: TextFormat) -> Data? {
        let body = switch format.lineEnding {
        // Yapıştırılan metinde "\r\n" kalmış olabilir; ikilenmesin.
        case .crlf: text.replacingOccurrences(of: "\r\n", with: "\n", options: .literal).replacingOccurrences(of: "\n", with: "\r\n", options: .literal)
        case .cr: text.replacingOccurrences(of: "\n", with: "\r", options: .literal)
        case .lf, .mixed: text
        }
        guard let data = body.data(using: format.encoding.foundation, allowLossyConversion: false) else { return nil }
        return Data(format.encoding.mark) + data
    }

    /// - expected: diskte olması beklenen içeriğin özeti. `nil`: dosya yeniden oluşturuluyor, diskte olmamalı.
    static func save(_ text: String, format: TextFormat, to path: String, expected: String?) throws(TextFileError) -> (digest: String, stamp: FileStamp) {
        guard let data = encode(text, format) else { throw .notEncodable(format.encoding) }
        // Bağlantının kendisi değil gösterdiği dosya yazılır.
        let target = URL(filePath: path).resolvingSymlinksInPath()
        let file = target.path(percentEncoded: false)
        let existing = FileStamp(path: file)
        if let expected {
            guard existing != nil else { throw .missing }
            guard let current = try? Data(contentsOf: target) else { throw .failed(String(localized: "Dosya okunamadı.")) }
            guard digest(current) == expected else { throw .changedOnDisk }
        } else if existing != nil {
            throw .changedOnDisk
        }
        do {
            if existing == nil {
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: target, options: .withoutOverwriting)
            } else {
                try replace(target, with: data)
            }
        } catch {
            throw .failed(error.localizedDescription)
        }
        guard let stamp = FileStamp(path: file) else { throw .missing }
        return (digest(data), stamp)
    }

    private static func replace(_ target: URL, with data: Data) throws {
        let file = target.path(percentEncoded: false)
        guard access(file, W_OK) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        var info = stat()
        guard stat(file, &info) == 0 else { throw CocoaError(.fileNoSuchFile) }
        // Birden çok adı olan dosyada (hard link) yeni dosya öteki adları eski içerikte bırakırdı; yerinde yazılır.
        if info.st_nlink > 1 {
            let handle = try FileHandle(forWritingTo: target)
            defer { try? handle.close() }
            try handle.write(contentsOf: data)
            try handle.truncate(atOffset: UInt64(data.count))
            return
        }
        // Önce yanına yazılır, sonra tek adımda yerine geçer: yazma yarıda kalırsa eski dosya durur.
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appending(path: target.lastPathComponent)
        try data.write(to: copy)
        _ = try FileManager.default.replaceItemAt(target, withItemAt: copy)
        // Kendi yazdığımız dosyada izinler değişmesin (çalıştırılabilir betikler).
        chmod(file, info.st_mode & 0o7777)
    }
}

/// Kaydedilmemiş metnin diskteki yedeği. Uygulama kapansa da dosya yeniden açılınca geri gelir.
struct FileDraft: Codable, Equatable, Sendable {
    var path: String
    var text: String
    var format: TextFormat
    /// Taslağın üzerine yazıldığı içeriğin özeti; disk bu arada değiştiyse uyarı çıkar.
    var digest: String

    /// Dosyanın çalışma alanının yanındaki klasörü; yalnızca kullanıcı okuyabilir.
    @MainActor static var folder: URL { WorkspaceStore.defaultFileURL.deletingLastPathComponent().appending(path: "drafts", directoryHint: .isDirectory) }

    private static func file(for path: String, in folder: URL) -> URL {
        folder.appending(path: TextFile.digest(Data(path.utf8)) + ".json")
    }

    static func load(_ path: String, in folder: URL) -> FileDraft? {
        guard let data = PrivateFile.read(file(for: path, in: folder)), let draft = try? JSONDecoder().decode(FileDraft.self, from: data), draft.path == path else { return nil }
        return draft
    }

    func save(in folder: URL) throws {
        try PrivateFile.write(JSONEncoder().encode(self), to: Self.file(for: path, in: folder), privateDirectory: true)
    }

    static func remove(_ path: String, in folder: URL) {
        try? FileManager.default.removeItem(at: file(for: path, in: folder))
    }
}
