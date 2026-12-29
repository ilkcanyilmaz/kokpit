import Foundation

/// Tek bir paylaşımı Mac'e gönderir: bağlanır, anahtarı gösterir, dosyayı gönderir, yanıtı bekler ve bağlantıyı kapatır.
/// Bağlantı sistemin ağından gider (Tailscale uygulaması); Kokpit'in içindeki Tailscale yalnızca uygulamada çalışır.
@MainActor
final class AttachmentSender {
    enum Outcome: Equatable, Sendable {
        case sent
        /// Mac isteği aldı ama ekleyemedi (sekme kapalı, anahtar geçersiz…).
        case rejected(String)
        /// Mac'e ulaşılamadı; paylaşım sıraya alınabilir.
        case unreachable
    }

    private var socket: RemoteSocket?
    private var continuation: CheckedContinuation<Outcome, Never>?
    private var timeout: Task<Void, Never>?

    /// `tailnetName` verilirse önce Mac'in Tailscale adı denenir (iOS VPN'i açabilir; açılması birkaç saniye sürer),
    /// ulaşılamazsa IP adresi.
    static func send(_ data: Data, name: String, session: UUID?, to pairing: RemotePairing, device: String,
                     tailnetName: String? = nil, connectTimeout: Duration = .seconds(6)) async -> Outcome {
        let hosts = pairing.hosts(tailnetName: tailnetName, prefersName: tailnetName != nil)
        var outcome = Outcome.unreachable
        for host in hosts {
            let timeout = host == pairing.host ? connectTimeout : .seconds(10)
            outcome = await AttachmentSender().run(data, name: name, session: session, pairing: pairing, host: host, device: device,
                                                   connectTimeout: timeout)
            guard outcome == .unreachable else { return outcome }
        }
        return outcome
    }

    private func run(_ data: Data, name: String, session: UUID?, pairing: RemotePairing, host: String, device: String,
                     connectTimeout: Duration) async -> Outcome {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            let request = UUID()
            let socket = RemoteSocket(host: host, port: pairing.port, token: pairing.token, waitsForNetwork: host != pairing.host)
            self.socket = socket
            socket.onReady = { [weak self] in
                guard let hello = RemoteCoding.encode(ClientMessage.hello(token: pairing.token, device: device, version: RemoteProtocol.version, language: AppLanguage.current))
                else { self?.finish(.unreachable); return }
                self?.socket?.send(hello)
            }
            socket.onMessage = { [weak self] message in
                guard let self, let message = RemoteCoding.decode(ServerMessage.self, from: message) else { return }
                switch message {
                case .welcome:
                    // Bağlantı kuruldu: yükleme büyük olabilir, süre uzatılır.
                    self.arm(.seconds(40))
                    guard let attach = RemoteCoding.encode(ClientMessage.attach(id: request, session: session, name: name, data: data)) else {
                        self.finish(.rejected(String(localized: "Görsel gönderilemedi.")))
                        return
                    }
                    self.socket?.send(attach)
                case .attached(let id, let error) where id == request:
                    self.finish(error.map(Outcome.rejected) ?? .sent)
                case .denied(let reason):
                    self.finish(.rejected(reason))
                default:
                    break
                }
            }
            socket.onClose = { [weak self] _ in self?.finish(.unreachable) }
            arm(connectTimeout)
            socket.start()
        }
    }

    private func arm(_ duration: Duration) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.finish(.unreachable)
        }
    }

    private func finish(_ outcome: Outcome) {
        timeout?.cancel()
        guard let continuation else { return }
        self.continuation = nil
        socket?.close()
        socket = nil
        continuation.resume(returning: outcome)
    }
}
