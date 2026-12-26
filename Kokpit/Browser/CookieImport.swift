import CommonCrypto
import CryptoKit
import Foundation
import Security
import SQLite3
import WebKit

/// Başka bir tarayıcıdan okunan çerez. Değeri oturum anahtarı sayılır: loglanmaz, diske yazılmaz.
struct ImportedCookie: Equatable, Sendable {
    /// Noktayla başlıyorsa alt alan adlarını da kapsar.
    var host: String
    var name: String
    var value: String
    var path = "/"
    var isSecure = false
    var isHTTPOnly = false
    /// `nil`: tarayıcı kapanınca biten oturum çerezi.
    var expires: Date?
    var sameSite: HTTPCookieStringPolicy?

    /// Sunucuların saydığı boyut: ad ve değerin bayt uzunluğu.
    var size: Int { name.utf8.count + value.utf8.count }

    var httpCookie: HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: host, .path: path.isEmpty ? "/" : path]
        if isSecure { properties[.secure] = "TRUE" }
        // Sayfadaki betikler bu çerezi okuyamamalı; işaret düşerse oturum sayfaya açılmış olurdu.
        if isHTTPOnly { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        if let expires { properties[.expires] = expires }
        if let sameSite { properties[.sameSitePolicy] = sameSite }
        guard let cookie = HTTPCookie(properties: properties), cookie.isHTTPOnly == isHTTPOnly, cookie.isSecure == isSecure else { return nil }
        return cookie
    }
}

/// Aynı siteye ait çerezlerin listedeki satırı.
struct CookieSite: Identifiable, Hashable, Sendable {
    var name: String
    var count: Int
    /// Çerezlerin ad ve değer boyutlarının toplamı (bayt). Chrome'da değer şifreli olduğundan tahminidir.
    var bytes = 0
    var id: String { name }

    /// Sunucu adından site adı: `.gist.github.com` → `github.com`, `www.hurriyet.com.tr` → `hurriyet.com.tr`.
    static func name(of host: String) -> String {
        let clean = host.lowercased().drop { $0 == "." }
        let labels = clean.split(separator: ".")
        if labels.count <= 2 || labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) || clean.contains(":") { return String(clean) }
        let seconds: Set<Substring> = ["com", "co", "org", "net", "gov", "edu", "ac", "gen", "bel", "k12", "av", "dr", "web", "info", "biz", "mil", "or", "ne", "go"]
        let isSecondLevel = labels[labels.count - 1].count == 2 && seconds.contains(labels[labels.count - 2])
        return labels.suffix(isSecondLevel ? 3 : 2).joined(separator: ".")
    }

    static func group(_ cookies: some Sequence<(host: String, bytes: Int)>) -> [CookieSite] {
        var sites: [String: CookieSite] = [:]
        for cookie in cookies {
            let name = name(of: cookie.host)
            sites[name, default: CookieSite(name: name, count: 0)].count += 1
            sites[name]?.bytes += cookie.bytes
        }
        return sites.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

enum CookieImportError: Error, Equatable {
    case notFound(String)
    /// Safari'nin dosyası için Tam Disk Erişimi gerekir.
    case needsFullDiskAccess
    case keychainDenied
    case unreadable(String)

    var message: String {
        switch self {
        case .notFound(let browser): String(localized: "\(browser) bu Mac'te bulunamadı ya da hiç çerezi yok.")
        case .needsFullDiskAccess: String(localized: "macOS, Safari'nin çerezlerini yalnızca Tam Disk Erişimi verilen uygulamalara açar. Bu izin Kokpit'in terminallerinde çalışan komutları da kapsar. İzni verdikten sonra Kokpit'i yeniden başlat; aktarma bitince izni geri alabilirsin.")
        case .keychainDenied: String(localized: "Anahtar Zinciri izni verilmedi; hiçbir çerez aktarılmadı. Chrome çerezlerini bu izinle açılan bir anahtarla şifreler.")
        case .unreadable(let detail): String(localized: "Çerezler okunamadı: \(detail)")
        }
    }
}

// MARK: Chrome

/// Chrome'un çerez veritabanı. Site adları açık durur; değerler Anahtar Zinciri'ndeki anahtarla şifrelidir, o yüzden
/// izin yalnızca aktarma anında istenir.
enum ChromeCookies {
    struct Profile: Identifiable, Hashable, Sendable {
        var id: String
        var name: String
        var database: URL
    }

    static var root: URL { URL.applicationSupportDirectory.appending(path: "Google/Chrome") }

    static func profiles(root: URL = root) -> [Profile] {
        let state = (try? Data(contentsOf: root.appending(path: "Local State"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let names = (state?["profile"] as? [String: Any])?["info_cache"] as? [String: [String: Any]] ?? [:]
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? []
        return folders.filter { $0 == "Default" || $0.hasPrefix("Profile ") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.compactMap { folder in
            let candidates = ["Network/Cookies", "Cookies"].map { root.appending(path: "\(folder)/\($0)") }
            guard let database = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }) else { return nil }
            return Profile(id: folder, name: displayName(folder: folder, info: names[folder]), database: database)
        }
    }

    /// Chrome'un gösterdiği ad: profil varsayılan adındaysa ("Kişi 1") Google hesabındaki ad, değilse kullanıcının verdiği ad.
    /// Girişli profilde yanına e-posta eklenir; aynı adlı profiller böyle ayırt edilir.
    static func displayName(folder: String, info: [String: Any]?) -> String {
        func field(_ key: String) -> String? { (info?[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        let usesDefault = info?["is_using_default_name"] as? Bool ?? false
        let name = (usesDefault ? field("gaia_name") : nil) ?? field("name") ?? field("gaia_name") ?? folder
        guard let email = field("user_name"), email != name else { return name }
        return "\(name) · \(email)"
    }

    /// Aktarılabilecek çerezlerin siteleri. Değerler çözülmez: boyut şifreli uzunluktan tahmin edilir.
    static func sites(in database: URL, temporary: URL, now: Date = Date()) throws(CookieImportError) -> [CookieSite] {
        // Sürüm 24'ten beri değerin başında site adının 32 baytlık özeti durur.
        var isHashed = false
        try? query("SELECT value FROM meta WHERE key = 'version'", database, temporary) { isHashed = (Int(text($0, 0)) ?? 0) >= 24 }
        var found: [(host: String, bytes: Int)] = []
        try query("SELECT * FROM cookies", database, temporary) { row in
            var columns: [String: Int32] = [:]
            for index in 0..<sqlite3_column_count(row) { columns[String(cString: sqlite3_column_name(row, index))] = index }
            func string(_ name: String) -> String { columns[name].map { text(row, $0) } ?? "" }
            guard string("top_frame_site_key").isEmpty, !isExpired(columns["expires_utc"].map { sqlite3_column_int64(row, $0) } ?? 0, now: now) else { return }
            let value = string("value").utf8.count
            // Şifreli uzunluk: "v10" + (özet + değer), 16 bayta 1–16 baytla tamamlanmış; ortalama dolgu düşülür.
            let encrypted = columns["encrypted_value"].map { Int(sqlite3_column_bytes(row, $0)) } ?? 0
            let estimated = value > 0 || encrypted == 0 ? value : max(0, encrypted - 3 - 8 - (isHashed ? 32 : 0))
            found.append((string("host_key"), string("name").utf8.count + estimated))
        }
        return CookieSite.group(found)
    }

    private static func expiry(_ microseconds: Int64) -> Date? {
        microseconds == 0 ? nil : Date(timeIntervalSince1970: Double(microseconds) / 1_000_000 - 11_644_473_600)
    }

    private static func isExpired(_ microseconds: Int64, now: Date) -> Bool {
        expiry(microseconds).map { $0 <= now } ?? false
    }

    static func cookies(of sites: Set<String>, in database: URL, key: Data, temporary: URL, now: Date = Date()) throws(CookieImportError) -> [ImportedCookie] {
        var result: [ImportedCookie] = []
        try query("SELECT * FROM cookies", database, temporary) { row in
            var columns: [String: Int32] = [:]
            for index in 0..<sqlite3_column_count(row) { columns[String(cString: sqlite3_column_name(row, index))] = index }
            func string(_ name: String) -> String { columns[name].map { text(row, $0) } ?? "" }
            func number(_ name: String) -> Int64 { columns[name].map { sqlite3_column_int64(row, $0) } ?? 0 }
            let host = string("host_key")
            // Başka bir sitenin içine gömülü sayfaya ait (bölünmüş) çerezin burada karşılığı yoktur.
            guard sites.contains(CookieSite.name(of: host)), string("top_frame_site_key").isEmpty else { return }
            let expires = expiry(number("expires_utc"))
            if let expires, expires <= now { return }
            var value = string("value")
            if value.isEmpty, let index = columns["encrypted_value"], let bytes = sqlite3_column_blob(row, index) {
                guard let plain = decrypt(Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, index))), key: key, host: host) else { return }
                value = plain
            }
            let sameSite: HTTPCookieStringPolicy? = switch number("samesite") {
            case 1: .sameSiteLax
            case 2: .sameSiteStrict
            default: nil
            }
            result.append(ImportedCookie(host: host, name: string("name"), value: value, path: string("path"), isSecure: number("is_secure") != 0,
                                         isHTTPOnly: number("is_httponly") != 0, expires: expires, sameSite: sameSite))
        }
        return result
    }

    /// macOS izin penceresini gösterir ve yanıtı bekler; ana iş parçacığında çağrılmaz.
    static func keychainPassword() throws(CookieImportError) -> Data {
        let request: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "Chrome Safe Storage", kSecAttrAccount: "Chrome",
                                        kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { throw .notFound(String(localized: "Chrome'un şifreleme anahtarı")) }
        guard status == errSecSuccess, let data = item as? Data else { throw .keychainDenied }
        return data
    }

    static func key(from password: Data) -> Data {
        let salt = Array("saltysalt".utf8)
        var key = [UInt8](repeating: 0, count: 16)
        _ = password.withUnsafeBytes { bytes in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), bytes.bindMemory(to: CChar.self).baseAddress, bytes.count, salt, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003, &key, key.count)
        }
        return Data(key)
    }

    static func decrypt(_ data: Data, key: Data, host: String) -> String? {
        guard data.starts(with: Data("v10".utf8)), let plain = crypt(Data(data.dropFirst(3)), key: key, operation: kCCDecrypt) else { return nil }
        // Yeni sürümler değerin başına site adının özetini ekler.
        let digest = Data(SHA256.hash(data: Data(host.utf8)))
        return String(data: plain.starts(with: digest) ? Data(plain.dropFirst(digest.count)) : plain, encoding: .utf8)
    }

    static func crypt(_ data: Data, key: Data, operation: Int) -> Data? {
        let vector = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128), input = [UInt8](data), secret = [UInt8](key)
        var output = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128), count = 0
        let status = CCCrypt(CCOperation(operation), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), secret, secret.count, vector,
                             input, input.count, &output, output.count, &count)
        return status == kCCSuccess ? Data(output.prefix(count)) : nil
    }

    private static func text(_ row: OpaquePointer, _ index: Int32) -> String {
        sqlite3_column_text(row, index).map { String(cString: $0) } ?? ""
    }

    /// Chrome açıkken dosyayı kilitler; kopyası okunur ve hemen silinir. Chrome'un dosyasına yazılmaz.
    private static func query(_ sql: String, _ database: URL, _ temporary: URL, _ visit: (OpaquePointer) -> Void) throws(CookieImportError) {
        let folder = temporary.appending(path: "cerez-\(UUID().uuidString)"), manager = FileManager.default
        defer { try? manager.removeItem(at: folder) }
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try manager.copyItem(at: database, to: folder.appending(path: "Cookies"))
            for suffix in ["-journal", "-wal"] {
                try? manager.copyItem(at: URL(filePath: database.path(percentEncoded: false) + suffix), to: folder.appending(path: "Cookies" + suffix))
            }
        } catch {
            throw .unreadable(error.localizedDescription)
        }
        var handle: OpaquePointer?, statement: OpaquePointer?
        defer {
            sqlite3_finalize(statement)
            sqlite3_close(handle)
        }
        guard sqlite3_open_v2(folder.appending(path: "Cookies").path(percentEncoded: false), &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw .unreadable(handle.map { String(cString: sqlite3_errmsg($0)) } ?? String(localized: "veritabanı açılamadı"))
        }
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            visit(statement)
            step = sqlite3_step(statement)
        }
        if step != SQLITE_DONE { throw .unreadable(handle.map { String(cString: sqlite3_errmsg($0)) } ?? "") }
    }
}

// MARK: Safari

enum SafariCookies {
    static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies")
    }

    static func read(_ file: URL = file, now: Date = Date()) throws(CookieImportError) -> [ImportedCookie] {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            throw .needsFullDiskAccess
        } catch {
            throw .notFound("Safari")
        }
        guard let cookies = parse(data) else { throw .unreadable(String(localized: "dosya biçimi tanınmadı")) }
        return cookies.filter { $0.expires.map { $0 > now } ?? true }
    }

    /// `Cookies.binarycookies`: başlık ve sayfa boyutları büyük uçlu, sayfaların içi küçük uçludur.
    static func parse(_ data: Data) -> [ImportedCookie]? {
        let bytes = [UInt8](data)
        func big(_ at: Int) -> Int? { at >= 0 && at + 4 <= bytes.count ? bytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } : nil }
        func little(_ at: Int) -> Int? { at >= 0 && at + 4 <= bytes.count ? bytes[at..<at + 4].reversed().reduce(0) { $0 << 8 | Int($1) } : nil }
        guard bytes.starts(with: Array("cook".utf8)), let pages = big(4), pages <= bytes.count / 4 else { return nil }
        var start = 8 + pages * 4
        var result: [ImportedCookie] = []
        for page in 0..<pages {
            guard let size = big(8 + page * 4), start + size <= bytes.count, let count = little(start + 4), count <= size / 4 else { return nil }
            for index in 0..<count {
                guard let offset = little(start + 8 + index * 4), let length = little(start + offset), length >= 56, offset + length <= size else { return nil }
                let base = start + offset
                func string(_ field: Int) -> String? {
                    guard let relative = little(base + field), relative < length, let end = bytes[(base + relative)..<(base + length)].firstIndex(of: 0) else { return nil }
                    return String(decoding: bytes[(base + relative)..<end], as: UTF8.self)
                }
                guard let host = string(16), let name = string(20), let path = string(24), let value = string(28), let flags = little(base + 8) else { continue }
                let seconds = Double(bitPattern: bytes[(base + 40)..<(base + 48)].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
                result.append(ImportedCookie(host: host, name: name, value: value, path: path, isSecure: flags & 1 != 0, isHTTPOnly: flags & 4 != 0,
                                             expires: seconds > 0 ? Date(timeIntervalSinceReferenceDate: seconds) : nil))
            }
            start += size
        }
        return result
    }
}

// MARK: Kokpit tarayıcısına yazma

/// Hesabın çerez deposuna yazar ve aktarılan sitelerin adını tutar; böylece aktarılanlar sonradan topluca silinebilir.
@MainActor
enum CookieStore {
    private static func legacyKey(_ account: Account) -> String { "importedCookieSites.\(account.id.uuidString)" }
    private static func indexKey(_ account: Account) -> String { "importedCookieIndex.\(account.id.uuidString)" }

    static func legacySites(for account: Account, defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: legacyKey(account)) ?? [])
    }

    // Ad, alan adı ve yol birlikte çerezi tanımlar. Değer veya değerin özeti kaydedilmez.
    private static func identifier(_ cookie: HTTPCookie) -> String {
        let fields = [cookie.domain.lowercased(), cookie.path, cookie.name].joined(separator: "\0")
        return Data(SHA256.hash(data: Data(fields.utf8))).base64EncodedString()
    }

    private static func index(_ account: Account, _ defaults: UserDefaults) -> [String: String] {
        defaults.dictionary(forKey: indexKey(account)) as? [String: String] ?? [:]
    }

    static func importedSites(for account: Account, defaults: UserDefaults = .standard) -> Set<String> {
        legacySites(for: account, defaults: defaults).union(index(account, defaults).values)
    }

    static func add(_ cookies: [ImportedCookie], for account: Account, in store: WKWebsiteDataStore? = nil, defaults: UserDefaults = .standard) async -> Int {
        let target = (store ?? BrowserController.dataStore(for: account)).httpCookieStore
        var entries = [String: String]()
        for cookie in cookies {
            guard let converted = cookie.httpCookie else { continue }
            entries[identifier(converted)] = CookieSite.name(of: cookie.host)
            await target.setCookie(converted)
        }
        let current = index(account, defaults).merging(entries) { _, new in new }
        defaults.set(current, forKey: indexKey(account))
        return entries.count
    }

    static func clearBrowserData(for account: Account, defaults: UserDefaults = .standard) async -> Bool {
        guard !account.isDefault else { return false }
        let store = BrowserController.dataStore(for: account)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await store.removeData(ofTypes: types, modifiedSince: .distantPast)
        guard await store.dataRecords(ofTypes: types).isEmpty,
              await store.httpCookieStore.allCookies().isEmpty else { return false }
        defaults.removeObject(forKey: legacyKey(account))
        defaults.removeObject(forKey: indexKey(account))
        return true
    }

    static func removeImported(for account: Account, in store: WKWebsiteDataStore? = nil, defaults: UserDefaults = .standard) async {
        let target = (store ?? BrowserController.dataStore(for: account)).httpCookieStore
        let legacy = legacySites(for: account, defaults: defaults)
        let entries = index(account, defaults)
        for cookie in await target.allCookies() {
            if entries[identifier(cookie)] != nil || legacy.contains(CookieSite.name(of: cookie.domain)) {
                await target.deleteCookie(cookie)
            }
        }
        let remaining = await target.allCookies()
        let sites = legacy.intersection(remaining.map { CookieSite.name(of: $0.domain) })
        let ids = Set(remaining.map { identifier($0) })
        let kept = index(account, defaults).filter { entries[$0.key] == nil || ids.contains($0.key) }
        defaults.set(sites.isEmpty ? nil : sites.sorted(), forKey: legacyKey(account))
        defaults.set(kept.isEmpty ? nil : kept, forKey: indexKey(account))
    }
}
