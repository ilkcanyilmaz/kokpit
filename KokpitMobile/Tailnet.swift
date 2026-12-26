import Foundation
import Network
import Observation
import TailscaleKit

/// Uygulamanın içinde çalışan Tailscale düğümü: açıkken telefonda ayrı Tailscale uygulaması gerekmez.
/// Düğüm uygulamanın kendi sürecinde çalışır; Mac'e giden bağlantı onun yerel vekilinden geçer.
@MainActor
@Observable
final class Tailnet {
    enum State: Equatable {
        case off
        case starting
        /// Tailscale hesabıyla giriş bekleniyor; adres tarayıcıda açılır.
        case needsLogin(URL)
        /// Giriş yapıldı, ağın yöneticisi cihazı onaylamalı.
        case needsApproval
        case running(address: String)
        case failed(String)
    }

    private static let enabledKey = "embeddedTailnet"

    private(set) var state = State.off
    /// Ağdaki çevrimiçi Mac'ler; eşleştirme ekranında listelenir.
    private(set) var peers: [RemotePeer] = []
    private(set) var isEnabled = UserDefaults.standard.bool(forKey: Tailnet.enabledKey)
    /// Düğüm ağa katıldığında (ya da yeniden katıldığında) çağrılır.
    @ObservationIgnored var onRunning: (() -> Void)?
    @ObservationIgnored private var node: TailscaleNode?
    @ObservationIgnored private var watcher: Task<Void, Never>?
    /// Uygulama arka plandan döndü: iOS askıdaki uygulamanın yerel vekil kapısını geri almış olabilir.
    @ObservationIgnored private var suspectsProxy = false

    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if enabled { start() } else { stop() }
    }

    func startIfEnabled() {
        guard isEnabled else { return }
        if case .off = state { start() } else if case .failed = state { start() }
    }

    /// Bu telefonun Tailscale kimliğini siler; yeniden kullanmak için giriş gerekir.
    func forget() {
        stop(thenDeleteState: true)
        if isEnabled { start() }
    }

    /// Son başarılı bağlantıdan beri uygulama arka plana gitti.
    var wasBackgrounded: Bool { isEnabled && suspectsProxy }

    func noteBackground() {
        if isRunning { suspectsProxy = true }
    }

    func connectionSucceeded() {
        suspectsProxy = false
    }

    /// Bağlantı kurulamadı. Düğüm yeniden başlatılıyorsa `true` döner; bağlantı düğüm ağa katılınca yeniden denenir.
    func connectionFailed() -> Bool {
        guard isEnabled, suspectsProxy else { return false }
        suspectsProxy = false
        start()
        return true
    }

    /// Mac'e giden bağlantının geçeceği yerel vekil; düğüm ağda değilse `nil`.
    func proxy() async -> ProxyConfiguration? {
        guard let node, isRunning, let config = try? await node.loopback(), let host = config.ip,
              let port = config.port.flatMap({ UInt16(exactly: $0) }).flatMap({ NWEndpoint.Port(rawValue: $0) }) else { return nil }
        let proxy = ProxyConfiguration(socksv5Proxy: .hostPort(host: NWEndpoint.Host(host), port: port))
        proxy.applyCredential(username: "tsnet", password: config.proxyCredential)
        return proxy
    }

    // MARK: - Düğümün yaşam döngüsü

    private func start() {
        let previous = retire()
        state = .starting
        watcher = Task { [weak self] in
            await previous()
            guard !Task.isCancelled else { return }
            let node: TailscaleNode
            do {
                node = try await Task.detached { try Self.makeNode() }.value
            } catch {
                if !Task.isCancelled { self?.state = .failed(String(localized: "Tailscale başlatılamadı: \(error.localizedDescription)")) }
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.node = node
            while !Task.isCancelled {
                if let data = try? await node.statusJSON(), !Task.isCancelled { self.apply(data) }
                try? await Task.sleep(for: self.isRunning ? .seconds(10) : .seconds(1))
            }
        }
    }

    private func stop(thenDeleteState: Bool = false) {
        let previous = retire()
        state = .off
        peers = []
        suspectsProxy = false
        // Sıradaki başlatma bu görevin bitmesini bekler; kimlik düğüm kapandıktan sonra silinir.
        watcher = Task {
            await previous()
            if thenDeleteState { try? FileManager.default.removeItem(at: Self.directory) }
        }
    }

    /// Çalışan düğümü bırakır; dönen iş, düğüm gerçekten kapanana kadar bekler.
    private func retire() -> @Sendable () async -> Void {
        let oldWatcher = watcher
        let box = NodeBox(node)
        oldWatcher?.cancel()
        watcher = nil
        node = nil
        return {
            await oldWatcher?.value
            // Düğüm bırakılınca kapanır; kapanış ana iş parçacığını bekletmesin diye burada yapılır.
            await Task.detached { box.release() }.value
        }
    }

    private func apply(_ data: Data) {
        guard let status = try? JSONDecoder().decode(Status.self, from: data) else { return }
        let macs = status.BackendState == "Running" ? RemotePeer.macs(inStatus: data) : []
        if macs != peers { peers = macs }
        switch status.BackendState {
        case "Running":
            let address = status.TailscaleIPs?.first { $0.contains(".") } ?? status.TailscaleIPs?.first ?? ""
            let next = State.running(address: address)
            guard state != next else { return }
            let wasRunning = isRunning
            state = next
            if !wasRunning { onRunning?() }
        case "NeedsLogin":
            if let url = status.AuthURL.flatMap(URL.init(string:)), url.scheme == "https" { state = .needsLogin(url) } else { state = .starting }
        case "NeedsMachineAuth":
            state = .needsApproval
        case "Stopped":
            state = .failed(String(localized: "Tailscale durdu."))
        default:
            state = .starting
        }
    }

    private struct Status: Decodable {
        let BackendState: String
        let AuthURL: String?
        let TailscaleIPs: [String]?
    }

    /// Düğümün son başvurusunu başka bir iş parçacığında bırakabilmek için.
    private final class NodeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var node: TailscaleNode?
        init(_ node: TailscaleNode?) { self.node = node }
        func release() {
            lock.lock()
            let last = node
            node = nil
            lock.unlock()
            withExtendedLifetime(last) {}
        }
    }

    // MARK: - Kimlik

    /// Düğümün kimliği (özel anahtarı) burada durur: yedeğe girmez, telefon kilidi ilk açılana kadar şifrelidir.
    private nonisolated static var directory: URL {
        URL.applicationSupportDirectory.appending(path: "tailscale", directoryHint: .isDirectory)
    }

    private nonisolated static func makeNode() throws -> TailscaleNode {
        var directory = Self.directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        // `-tailnetEphemeral`: denemelerde düğüm geçici kurulur; kapanınca Tailscale onu kendiliğinden siler.
        let ephemeral = ProcessInfo.processInfo.arguments.contains("-tailnetEphemeral")
        let config = Configuration(hostName: "kokpit-iphone", path: directory.path(percentEncoded: false), authKey: nil,
                                   controlURL: kDefaultControlURL, ephemeral: ephemeral)
        return try TailscaleNode(config: config, logger: nil)
    }
}
