import Foundation
import Network
import CryptoKit
import Security

/// WebSocket bağlantısının iki uçta da kullanılan sarmalayıcısı. Bütün geri çağrılar ana iş parçacığında gelir.
@MainActor
final class RemoteSocket {
    /// Bağlantının nasıl bittiği. Sistemin hata metni kullanıcıya bir şey anlatmaz; ne yazılacağını bağlantıyı açan seçer.
    enum Ending: Equatable, Sendable {
        /// Kurulduktan sonra kapandı ya da koptu.
        case dropped
        /// Karşı ucun eşleştirme anahtarı farklı.
        case keyMismatch
        /// Hiç kurulamadı.
        case failed(NWError)
    }

    let connection: NWConnection
    var onMessage: ((Data) -> Void)?
    var onReady: (() -> Void)?
    var onClose: ((Ending) -> Void)?
    private var isClosed = false
    private var wasReady = false
    /// Gönderilmeyi bekleyen bayt sayısı; yavaş bağlantıda birikir.
    private(set) var pendingBytes = 0
    /// Biriken gönderim `drainLevel` altına inince çağrılır.
    var onDrain: (() -> Void)?
    static let drainLevel = 64 * 1024

    static func parameters(token: String) -> NWParameters {
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        options.maximumMessageSize = 8 * 1024 * 1024
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        // Yanıt vermeyen karşı uç (askıya alınmış telefon, kopmuş ağ) yaklaşık 35 saniyede düşürülür;
        // sistemin varsayılanı dakikalar sürer ve ölü bağlantılar birikir.
        tcp.keepaliveIdle = 20
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        tcp.noDelay = true
        // Ayrı bir TLS anahtarı türet. Eşleştirme anahtarı veya cihaz adı PSK kimliğine konmaz.
        let tls = NWProtocolTLS.Options()
        let security = tls.securityProtocolOptions
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(token.utf8)),
                                         info: Data("kokpit/tls/v1".utf8), outputByteCount: 32)
        let identity = Data("kokpit-v1".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        let secret = key.withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(security, secret as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(security, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        sec_protocol_options_set_tls_resumption_enabled(security, false)
        sec_protocol_options_set_tls_tickets_enabled(security, false)
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv12)
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        return parameters
    }

    /// Eşleştirme anahtarıyla kurulan TLS bağlantısı bekleniyor mu; eşleştirme isteği bağlantısında beklenmez.
    private let requiresKey: Bool

    init(connection: NWConnection, requiresKey: Bool = true) {
        self.connection = connection
        self.requiresKey = requiresKey
    }

    /// Eşleştirme isteği için şifresiz bağlantı (`PairingRequest`); host bir ad da olabilir.
    static func pairingRequest(host: String, port: UInt16, proxy: ProxyConfiguration? = nil) -> RemoteSocket {
        let fallback = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 80)
        let endpoint = URL(string: "ws://\(host):\(port)/").map { NWEndpoint.url($0) } ?? fallback
        let parameters = PairingRequest.parameters()
        if let proxy {
            let context = NWParameters.PrivacyContext(description: "kokpit-tailnet")
            context.proxyConfigurations = [proxy]
            parameters.setPrivacyContext(context)
        }
        return RemoteSocket(connection: NWConnection(to: endpoint, using: parameters), requiresKey: false)
    }

    /// Ağ yokken (`.waiting`) bağlantı hemen düşürülmesin mi. Ad ile bağlanırken iOS VPN'i açarken bağlantı bir süre
    /// bekler; VPN gelince kendiliğinden sürer. Süre sınırını çağıran koyar.
    private var waitsForNetwork = false

    /// `proxy` verilirse bağlantı onun üzerinden kurulur (telefonda gömülü Tailscale'in yerel vekili).
    convenience init(host: String, port: UInt16, token: String, proxy: ProxyConfiguration? = nil, waitsForNetwork: Bool = false) {
        // WebSocket el sıkışması adres ister; bu yüzden uç nokta `wss://` adresi olarak verilir.
        let fallback = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 80)
        let endpoint = URL(string: "wss://\(host):\(port)/").map { NWEndpoint.url($0) } ?? fallback
        let parameters = Self.parameters(token: token)
        if let proxy {
            let context = NWParameters.PrivacyContext(description: "kokpit-tailnet")
            context.proxyConfigurations = [proxy]
            parameters.setPrivacyContext(context)
        }
        self.init(connection: NWConnection(to: endpoint, using: parameters))
        self.waitsForNetwork = waitsForNetwork
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch state {
                case .ready:
                    guard !self.isClosed else { return }
                    guard !self.requiresKey ||
                          (self.connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata).map({
                              sec_protocol_metadata_get_negotiated_tls_ciphersuite($0.securityProtocolMetadata).rawValue == UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256)
                          }) == true
                    else { self.finish(.keyMismatch); return }
                    self.wasReady = true
                    self.onReady?()
                    self.receive()
                case .failed(let error): self.finish(self.ending(for: error))
                case .waiting(let error): if !self.waitsForNetwork { self.finish(self.ending(for: error)) }
                case .cancelled: self.finish(.dropped)
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func ending(for error: NWError) -> Ending {
        if wasReady { return .dropped }
        // Anahtarlar farklıysa karşı uç şifreli ilk kaydı çözemez ve bağlantıyı bu uyarıyla kapatır.
        if case .tls(errSSLPeerBadRecordMac) = error { return .keyMismatch }
        return .failed(error)
    }

    private func receive() {
        connection.receiveMessage { [weak self] data, context, _, error in
            MainActor.assumeIsolated {
                guard let self, !self.isClosed else { return }
                if error != nil {
                    self.finish(.dropped)
                    return
                }
                let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
                if metadata?.opcode == .close {
                    self.finish(.dropped)
                    return
                }
                if let data, !data.isEmpty, metadata?.opcode == .text || metadata?.opcode == .binary { self.onMessage?(data) }
                self.receive()
            }
        }
    }

    func send(_ data: Data) {
        guard !isClosed else { return }
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "ileti", metadata: [metadata])
        let count = data.count
        pendingBytes += count
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { [weak self] error in
            MainActor.assumeIsolated {
                guard let self else { return }
                let before = self.pendingBytes
                self.pendingBytes -= count
                if error != nil {
                    self.finish(.dropped)
                } else if before > Self.drainLevel, self.pendingBytes <= Self.drainLevel {
                    self.onDrain?()
                }
            }
        })
    }

    /// Karşı ucun hâlâ yanıt verip vermediğini sorar. `timeout` içinde yanıt gelmezse `false`: bağlantı açık görünse de ölüdür.
    func ping(timeout: Duration) async -> Bool {
        guard !isClosed else { return false }
        let metadata = NWProtocolWebSocket.Metadata(opcode: .ping)
        return await withCheckedContinuation { continuation in
            let answer = PingAnswer(continuation)
            metadata.setPongHandler(.main) { error in
                MainActor.assumeIsolated { answer.finish(error == nil) }
            }
            let context = NWConnection.ContentContext(identifier: "yoklama", metadata: [metadata])
            connection.send(content: Data(), contentContext: context, isComplete: true, completion: .contentProcessed { error in
                if error != nil { MainActor.assumeIsolated { answer.finish(false) } }
            })
            Task {
                try? await Task.sleep(for: timeout)
                answer.finish(false)
            }
        }
    }

    /// Yanıt, hata ve süre dolması aynı anda gelebilir; yalnızca ilki geçerlidir.
    @MainActor
    private final class PingAnswer {
        private var continuation: CheckedContinuation<Bool, Never>?
        init(_ continuation: CheckedContinuation<Bool, Never>) { self.continuation = continuation }
        func finish(_ alive: Bool) {
            continuation?.resume(returning: alive)
            continuation = nil
        }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        connection.cancel()
    }

    private func finish(_ ending: Ending) {
        guard !isClosed else { return }
        isClosed = true
        connection.cancel()
        onClose?(ending)
    }
}
