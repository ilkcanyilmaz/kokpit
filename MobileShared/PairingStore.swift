import Foundation
import Security

/// Eşleştirilen Mac'lerin bilgisini (adres ve anahtar) telefonun Anahtar Zinciri'nde saklar; her Mac adresiyle ayrı bir
/// kayıttır. Kayıtlar uygulama ile paylaşım eklentisinin ortak anahtar zinciri grubundadır.
enum PairingStore {
    private static let service = "app.kokpit.mobile.pairing"
    /// Tek Mac'li eski sürümün kaydı; ilk okumada adresli kayda taşınır.
    private static let legacyAccount = "mac"

    private static func query(account: String? = nil) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    /// Eşleştirilen bütün Mac'ler, ilk eşleştirilen önce.
    static func loadAll() -> [RemotePairing] {
        migrateLegacy()
        var request = query()
        request[kSecReturnData as String] = true
        request[kSecReturnAttributes as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.sorted {
            ($0[kSecAttrCreationDate as String] as? Date ?? .distantPast) < ($1[kSecAttrCreationDate as String] as? Date ?? .distantPast)
        }.compactMap { item in
            (item[kSecValueData as String] as? Data).flatMap { RemotePairing(link: String(decoding: $0, as: UTF8.self)) }
        }
    }

    /// Aynı adresteki Mac yeniden eşleştirilirse kaydı güncellenir.
    static func save(_ pairing: RemotePairing) -> Bool {
        let attributes: [String: Any] = [
            kSecValueData as String: Data(pairing.link.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let result = SecItemUpdate(query(account: pairing.host) as CFDictionary, attributes as CFDictionary)
        guard result == errSecItemNotFound else { return result == errSecSuccess }
        let request = query(account: pairing.host).merging(attributes) { _, value in value }
        return SecItemAdd(request as CFDictionary, nil) == errSecSuccess
    }

    static func clear(host: String) -> Bool {
        let result = SecItemDelete(query(account: host) as CFDictionary)
        return result == errSecSuccess || result == errSecItemNotFound
    }

    private static func migrateLegacy() {
        var request = query(account: legacyAccount)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
              let pairing = RemotePairing(link: String(decoding: data, as: UTF8.self)), save(pairing) else { return }
        SecItemDelete(query(account: legacyAccount) as CFDictionary)
    }
}
