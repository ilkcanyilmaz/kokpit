import CryptoKit
import Foundation
import Network

/// Ağdaki bir Mac'ten QR kodsuz eşleştirme ister (telefondan ya da başka bir Mac'ten) (`PairingRequest`): Mac'teki kişi onaylarsa eşleştirme bilgisi gelir.
@MainActor
final class PairingRequester {
    enum Outcome: Equatable {
        case approved(RemotePairing)
        case declined(String)
        case unreachable(String)
    }

    private var socket: RemoteSocket?
    private var continuation: CheckedContinuation<Outcome, Never>?
    private let exchange = PairingRequest.Exchange()
    private var secret: SymmetricKey?

    /// `host`: Mac'in Tailscale adresi. `device`: Mac'teki onay penceresinde görünen ad (Tailscale adı bilinmiyorsa).
    /// Mac'te onay beklenirken `onAsking` çağrılır.
    func request(host: String, remotePort: UInt16 = RemoteProtocol.defaultPort, device: String, proxy: ProxyConfiguration?,
                 onAsking: @escaping @MainActor () -> Void) async -> Outcome {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            let socket = RemoteSocket.pairingRequest(host: host, port: PairingRequest.port(for: remotePort), proxy: proxy)
            self.socket = socket
            let phoneKey = exchange.publicKey
            socket.onReady = { [weak self, weak socket] in
                guard let self, let socket, self.socket === socket else { return }
                let device = String(device.prefix(PairingRequest.deviceNameLimit))
                if let data = RemoteCoding.encode(PairingRequest.PhoneMessage.request(device: device, key: phoneKey, version: RemoteProtocol.version, language: AppLanguage.current)) {
                    socket.send(data)
                }
            }
            socket.onMessage = { [weak self] data in
                guard let self, let message = RemoteCoding.decode(PairingRequest.MacMessage.self, from: data) else { return }
                switch message {
                case .key(let macKey):
                    guard let secret = self.exchange.secret(peer: macKey, phone: phoneKey, mac: macKey) else {
                        self.finish(.declined(String(localized: "Mac’in yanıtı anlaşılamadı.")))
                        return
                    }
                    self.secret = secret
                    onAsking()
                case .approved(let sealed):
                    guard let secret = self.secret, let pairing = PairingRequest.open(sealed, with: secret)?.pairing else {
                        self.finish(.declined(String(localized: "Mac’in yanıtı anlaşılamadı.")))
                        return
                    }
                    self.finish(.approved(pairing))
                case .declined(let reason):
                    self.finish(.declined(reason))
                }
            }
            socket.onClose = { [weak self] _ in
                guard let self else { return }
                if self.secret == nil {
                    self.finish(.unreachable(Self.unreachable))
                } else {
                    self.finish(.declined(String(localized: "Mac bağlantıyı kapattı.")))
                }
            }
            socket.start()
            // Bağlantı hiç kurulamazsa (Mac uyuyor, kapı kapalı) beklemede kalınmaz.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(8))
                guard let self, self.secret == nil else { return }
                self.finish(.unreachable(Self.unreachable))
            }
            Task { [weak self] in
                try? await Task.sleep(for: PairingRequest.approvalTimeout + .seconds(5))
                self?.finish(.declined(String(localized: "Mac’te zamanında onaylanmadı.")))
            }
        }
    }

    func cancel() {
        finish(.declined(String(localized: "Vazgeçildi.")))
    }

    private func finish(_ outcome: Outcome) {
        socket?.onClose = nil
        socket?.close()
        socket = nil
        continuation?.resume(returning: outcome)
        continuation = nil
    }

    private static let unreachable = String(localized: "Mac’e ulaşılamadı. Mac açık mı ve Kokpit › Ayarlar › Uzaktan erişim’de “Cihazlar kodsuz eşleştirme isteyebilsin” açık mı?")
}
