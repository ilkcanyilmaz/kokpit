import Foundation

/// Uygulama ile paylaşım eklentisinin ortak klasörü (App Group). Uygulama bağlı Mac'leri ve sekmelerini buraya yazar,
/// eklenti listeyi buradan gösterir. Eklentinin Mac'e ulaşamadığı paylaşımlar da burada sıraya girer; uygulama Mac'e
/// bağlanınca gönderir.
enum ShareBox {
    /// Eklentide gösterilen bir sekme.
    struct Target: Codable, Equatable, Sendable, Identifiable {
        var session: UUID
        var project: String
        var title: String
        var isClaude: Bool
        var isWorking: Bool
        var id: UUID { session }
    }

    struct Mac: Codable, Equatable, Sendable, Identifiable {
        var host: String
        var name: String
        var targets: [Target]
        /// Mac'in Tailscale adı; eklenti, ayar açıksa önce bununla bağlanır.
        var tailnetName: String?
        var id: String { host }
    }

    /// Mac'e ulaşamayan paylaşım; dosyası yanındaki `data` dosyasındadır.
    struct Pending: Codable, Equatable, Sendable, Identifiable {
        var id: UUID
        var host: String
        var session: UUID?
        var name: String
        var created: Date
    }

    static var container: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "KokpitAppGroup") as? String, !group.isEmpty else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    // MARK: Mac'ler ve sekmeler

    static func saveMacs(_ macs: [Mac], in folder: URL? = container) {
        guard let file = folder?.appending(path: "macs.json"), let data = try? JSONEncoder().encode(macs) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func loadMacs(in folder: URL? = container) -> [Mac] {
        guard let file = folder?.appending(path: "macs.json"), let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Mac].self, from: data)) ?? []
    }

    /// Son bilinen Tailscale adı; Mac henüz bağlanmadıysa önceki açılıştan kalan kayıttan okunur.
    static func tailnetName(host: String, in folder: URL? = container) -> String? {
        loadMacs(in: folder).first { $0.host == host }?.tailnetName
    }

    // MARK: Bekleyen paylaşımlar

    private static func outbox(in folder: URL?) -> URL? { folder?.appending(path: "outbox") }

    @discardableResult
    static func enqueue(_ data: Data, name: String, host: String, session: UUID?, in folder: URL? = container) -> Bool {
        guard let outbox = outbox(in: folder) else { return false }
        let item = Pending(id: UUID(), host: host, session: session, name: name, created: .now)
        let place = outbox.appending(path: item.id.uuidString)
        do {
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try data.write(to: place.appending(path: "data"), options: .completeFileProtectionUntilFirstUserAuthentication)
            try JSONEncoder().encode(item).write(to: place.appending(path: "item.json"), options: .atomic)
            return true
        } catch {
            try? FileManager.default.removeItem(at: place)
            return false
        }
    }

    /// Bekleyen paylaşımlar, eskisi önce.
    static func pending(in folder: URL? = container) -> [Pending] {
        guard let outbox = outbox(in: folder),
              let places = try? FileManager.default.contentsOfDirectory(at: outbox, includingPropertiesForKeys: nil) else { return [] }
        return places.compactMap { place in
            (try? Data(contentsOf: place.appending(path: "item.json"))).flatMap { try? JSONDecoder().decode(Pending.self, from: $0) }
        }.sorted { $0.created < $1.created }
    }

    static func data(of item: Pending, in folder: URL? = container) -> Data? {
        outbox(in: folder).flatMap { try? Data(contentsOf: $0.appending(path: item.id.uuidString).appending(path: "data")) }
    }

    static func remove(_ item: Pending, in folder: URL? = container) {
        guard let outbox = outbox(in: folder) else { return }
        try? FileManager.default.removeItem(at: outbox.appending(path: item.id.uuidString))
    }

    /// Eşleştirmesi kaldırılan Mac'in bekleyen paylaşımlarını siler; artık gönderilemezler.
    static func removePending(host: String, in folder: URL? = container) {
        for item in pending(in: folder) where item.host == host { remove(item, in: folder) }
    }

    // MARK: Paylaşım önerileri

    /// iOS'a bildirilmiş öneriler, Mac adresine göre. Saklanır ki uygulama kapalıyken kapanan sekmelerin önerileri
    /// sonraki açılışta silinebilsin.
    static func saveDonated(_ donated: [String: Set<String>], in folder: URL? = container) {
        guard let file = folder?.appending(path: "donated.json"), let data = try? JSONEncoder().encode(donated) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func loadDonated(in folder: URL? = container) -> [String: Set<String>] {
        guard let file = folder?.appending(path: "donated.json"), let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: Set<String>].self, from: data)) ?? [:]
    }

    /// Paylaşım menüsünde önerilen sekmenin kimliği: hangi Mac'in hangi sekmesi.
    static func conversationID(host: String, session: UUID) -> String { "\(host)|\(session.uuidString)" }

    static func target(conversationID: String) -> (host: String, session: UUID)? {
        let parts = conversationID.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let session = UUID(uuidString: parts[1]) else { return nil }
        return (parts[0], session)
    }
}
