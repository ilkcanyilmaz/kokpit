import CryptoKit
import Foundation
import Network

/// QR kodsuz eşleştirme: telefon, Tailscale ağındaki Mac'ten anahtarını ister; Mac'teki kişi isteği onaylarsa anahtar gönderilir.
///
/// İstek ayrı bir kapıdan (`port(for:)`) şifresiz WebSocket ile gelir: telefonun henüz anahtarı yoktur. Bağlantıyı
/// Tailscale şifreler ve karşı ucu doğrular; ayrıca iki uç geçici X25519 anahtarı değiş tokuş eder ve anahtar bu ortak
/// sırla şifrelenerek gönderilir, düz metin olarak hiçbir katmanda görünmez.
enum PairingRequest {
    /// Eşleştirme isteklerinin dinlendiği kapı: telefon bağlantısının bir üstü.
    static func port(for remotePort: UInt16) -> UInt16 { remotePort &+ 1 }
    /// Onay bu süre içinde verilmezse istek düşer.
    static let approvalTimeout = Duration.seconds(90)
    /// Telefon adı kısaltılır; Mac'teki onay penceresi taşmasın.
    static let deviceNameLimit = 60

    enum PhoneMessage: Codable, Equatable, Sendable {
        /// `language`: telefonun arayüz dili; `ClientMessage.hello` ile aynı.
        case request(device: String, key: Data, version: Int, language: String? = nil)
    }

    enum MacMessage: Codable, Equatable, Sendable {
        /// Mac'in geçici anahtarı; ardından onay beklenir.
        case key(Data)
        /// Onaylandı: `sealed`, ortak sırla şifrelenmiş `Grant`.
        case approved(sealed: Data)
        case declined(reason: String)
    }

    /// Onayla telefona giden bilgiler: eşleştirme bağlantısındakilerin aynısı.
    struct Grant: Codable, Equatable, Sendable {
        var host: String
        var port: UInt16
        var token: String

        var pairing: RemotePairing? {
            guard RemotePairing.isTailnetIPv4(host), port > 0, RemotePairing.validToken(token) else { return nil }
            return RemotePairing(host: host, port: port, token: token)
        }
    }

    /// Bir ucun geçici anahtarı ve karşı uçla vardığı ortak sır.
    struct Exchange: Sendable {
        let privateKey = Curve25519.KeyAgreement.PrivateKey()
        var publicKey: Data { privateKey.publicKey.rawRepresentation }

        /// `phone` ve `mac`, iki ucun açık anahtarları; şifre ikisine birden bağlıdır.
        func secret(peer: Data, phone: Data, mac: Data) -> SymmetricKey? {
            guard let peerKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peer),
                  let shared = try? privateKey.sharedSecretFromKeyAgreement(with: peerKey) else { return nil }
            return shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: phone + mac,
                                                  sharedInfo: Data("kokpit/pair/v1".utf8), outputByteCount: 32)
        }
    }

    static func seal(_ grant: Grant, with secret: SymmetricKey) -> Data? {
        guard let plain = try? JSONEncoder().encode(grant) else { return nil }
        return try? ChaChaPoly.seal(plain, using: secret).combined
    }

    static func open(_ sealed: Data, with secret: SymmetricKey) -> Grant? {
        guard let box = try? ChaChaPoly.SealedBox(combined: sealed),
              let plain = try? ChaChaPoly.open(box, using: secret) else { return nil }
        return try? JSONDecoder().decode(Grant.self, from: plain)
    }

    /// Şifresiz WebSocket: anahtar zaten ortak sırla şifrelenir, Tailscale de bağlantıyı şifreler.
    static func parameters() -> NWParameters {
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        options.maximumMessageSize = 16 * 1024
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        return parameters
    }
}

/// Tailscale ağındaki bir Mac: telefonda eşleştirme listesinde gösterilir.
struct RemotePeer: Codable, Equatable, Hashable, Sendable {
    /// Cihazın adı ("Ayşe'nin MacBook'u").
    var name: String
    /// Tailscale'deki kısa adı; aynı adlı iki Mac'i ayırır.
    var dnsName: String
    var host: String

    /// Tailscale durum çıktısındaki (`tailscale status --json`) çevrimiçi Mac'ler; bu cihaz hariç.
    static func macs(inStatus data: Data) -> [RemotePeer] {
        guard let status = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let peers = status["Peer"] as? [String: Any] else { return [] }
        return peers.values.compactMap { value -> RemotePeer? in
            guard let peer = value as? [String: Any], peer["OS"] as? String == "macOS", peer["Online"] as? Bool == true,
                  let host = (peer["TailscaleIPs"] as? [String])?.first(where: RemotePairing.isTailnetIPv4) else { return nil }
            let dnsName = (peer["DNSName"] as? String)?.split(separator: ".").first.map(String.init) ?? ""
            let name = (peer["HostName"] as? String).flatMap { $0.isEmpty || $0 == "localhost" ? nil : $0 } ?? dnsName
            return RemotePeer(name: name.isEmpty ? host : name, dnsName: dnsName, host: host)
        }
        .sorted { ($0.name, $0.dnsName) < ($1.name, $1.dnsName) }
    }
}
