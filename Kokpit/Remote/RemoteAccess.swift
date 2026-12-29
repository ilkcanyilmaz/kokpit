import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Network
import OSLog


enum RemoteNetwork {
    static func verifiedAddress(status: Data, tunnelAddresses: Set<String>) -> String? {
        guard let info = try? JSONSerialization.jsonObject(with: status) as? [String: Any],
              info["BackendState"] as? String == "Running",
              let node = info["Self"] as? [String: Any], node["Online"] as? Bool == true,
              let ips = node["TailscaleIPs"] as? [String] else { return nil }
        return ips.first { isTailscale($0) && tunnelAddresses.contains($0) }
    }

    static func tailscaleAddress() async -> String? {
        await Task.detached(priority: .utility) {
            guard let status = tailscale(["status", "--json", "--peers=false"]) else { return nil }
            return verifiedAddress(status: status, tunnelAddresses: tunnelAddresses())
        }.value
    }

    /// Bu Mac'in Tailscale adı (`mac.tailnet.ts.net`, sondaki nokta olmadan); MagicDNS kapalıysa ya da ad geçersizse `nil`.
    static func tailnetName(status: Data) -> String? {
        guard let info = try? JSONSerialization.jsonObject(with: status) as? [String: Any],
              let node = info["Self"] as? [String: Any], var name = (node["DNSName"] as? String)?.lowercased() else { return nil }
        if name.hasSuffix(".") { name.removeLast() }
        return RemotePairing.isTailnetName(name) ? name : nil
    }

    static func tailscaleName() async -> String? {
        await Task.detached(priority: .utility) {
            tailscale(["status", "--json", "--peers=false"]).flatMap(tailnetName(status:))
        }.value
    }

    /// Ağdaki diğer çevrimiçi Mac'ler; telefon eşleştirme listesinde gösterir.
    static func macPeers() async -> [RemotePeer] {
        await Task.detached(priority: .utility) {
            tailscale(["status", "--json"]).map(RemotePeer.macs(inStatus:)) ?? []
        }.value
    }

    /// Tailscale'e göre bu adresteki cihazın adı ("iphone-12"); bilinmiyorsa `nil`.
    static func deviceName(at address: String) async -> String? {
        guard isTailscale(address) else { return nil }
        return await Task.detached(priority: .utility) {
            guard let data = tailscale(["whois", "--json", address]) else { return nil }
            return deviceName(whois: data)
        }.value
    }

    static func deviceName(whois data: Data) -> String? {
        guard let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let node = info["Node"] as? [String: Any] else { return nil }
        let computed = (node["ComputedName"] as? String) ?? (node["Name"] as? String)?.split(separator: ".").first.map(String.init)
        return computed.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Tailscale komut satırı aracını çalıştırır; 4 saniyede bitmezse durdurur.
    private nonisolated static func tailscale(_ arguments: [String]) -> Data? {
        let paths = ["/Applications/Tailscale.app/Contents/MacOS/Tailscale",
                     "/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale"]
        guard let path = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        return output(of: path, arguments)
    }

    /// `environment`: Kokpit'in ortamı; testlerde başkası verilir.
    nonisolated static func output(of path: String, _ arguments: [String],
                                   environment: [String: String] = ProcessInfo.processInfo.environment) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        // Tailscale.app'in programı hem pencereli uygulama hem komut satırı aracıdır ve ortamda TERM ya da SHLVL yoksa
        // pencereyi açmaya kalkar. Dock'tan ya da Finder'dan açılan Kokpit'te ikisi de yoktur.
        process.environment = environment.merging(["TAILSCALE_BE_CLI": "1"]) { $1 }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 4) {
            if process.isRunning { process.terminate() }
        }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? output : nil
    }

    private static func tunnelAddresses() -> Set<String> {
        var result = Set<String>()
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard String(cString: pointer.pointee.ifa_name).hasPrefix("utun"),
                  pointer.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  let address = pointer.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            result.insert(text)
        }
        return result
    }

    static func isTailscale(_ address: String) -> Bool { RemotePairing.isTailnetIPv4(address) }
}

/// Eşleştirme anahtarı. Yalnızca bu kullanıcının okuyabildiği bir dosyada durur; Kokpit'in durum dosyasına yazılmaz.
enum RemoteToken {
    static func fileURL(workspace: URL) -> URL { workspace.deletingLastPathComponent().appending(path: "remote-token") }

    static func generate() -> String {
        let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max) }
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func load(from url: URL) -> String? {
        guard let data = PrivateFile.read(url), let token = String(data: data, encoding: .utf8),
              RemotePairing.validToken(token) else { return nil }
        return token
    }

    @discardableResult
    static func save(_ token: String, to url: URL) -> Bool {
        guard RemotePairing.validToken(token) else { return false }
        do {
            try PrivateFile.write(Data(token.utf8), to: url)
            return load(from: url) == token
        } catch { return false }
    }

    /// Süresi sabit karşılaştırma: yanıt süresinden anahtar hakkında bilgi sızmasın.
    static func matches(_ candidate: String, _ token: String) -> Bool {
        let a = Array(candidate.utf8), b = Array(token.utf8)
        var difference = UInt8(a.count == b.count ? 0 : 1)
        for index in 0..<max(a.count, b.count) { difference |= (index < a.count ? a[index] : 0) ^ (index < b.count ? b[index] : 0) }
        return difference == 0
    }
}

enum RemoteQR {
    static func image(for text: String, scale: CGFloat = 6) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

/// Uzaktan erişimin açılıp kapanması, eşleştirme anahtarı ve sunucu. Tercih kapalıyken hiçbir şey dinlemez ve çıktı yakalanmaz.
@MainActor
@Observable
final class RemoteAccess {
    private let store: WorkspaceStore
    private let usage: UsageMonitor
    private let sleepLock: SleepLock?
    private let tokenURL: URL
    private let tapBase: String
    private var server: RemoteServer?
    private var desk: PairingDesk?
    private var beacon: PairingBeacon?
    private let approver: PairingDesk.Approver
    private var capture: TerminalCapture?
    private var watcher: Task<Void, Never>?
    private let addressProvider: @Sendable () async -> String?
    private let nameProvider: @Sendable () async -> String?
    private var token: String?
    /// Dinlenen adresler; boşsa sunucu kapalı.
    private(set) var addresses: [String] = []
    private(set) var tailscale: String?
    private(set) var failure: String?
    var clientCount: Int { server?.clientCount ?? 0 }
    var port: UInt16 = RemoteProtocol.defaultPort

    init(store: WorkspaceStore, usage: UsageMonitor, workspace: URL, temporary: URL, sleepLock: SleepLock? = nil,
         addressProvider: @escaping @Sendable () async -> String? = { await RemoteNetwork.tailscaleAddress() },
         nameProvider: @escaping @Sendable () async -> String? = { await RemoteNetwork.tailscaleName() },
         approver: @escaping PairingDesk.Approver = PairingDesk.ask) {
        self.addressProvider = addressProvider
        self.nameProvider = nameProvider
        self.approver = approver
        self.store = store
        self.usage = usage
        self.sleepLock = sleepLock
        tokenURL = RemoteToken.fileURL(workspace: workspace)
        tapBase = temporary.appending(path: "tap").path(percentEncoded: false)
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-remoteport"), ProcessInfo.processInfo.arguments.indices.contains(index + 1),
           let value = UInt16(ProcessInfo.processInfo.arguments[index + 1]) { port = value }
    }

    var pairing: RemotePairing? {
        guard let token, let host = tailscale else { return nil }
        return RemotePairing(host: host, port: port, token: token)
    }

    /// Tercihe göre sunucuyu açar ya da kapatır.
    func apply() {
        if store.preferences.remoteAccess { start() } else if watcher != nil { stop() }
    }

    private func start() {
        guard watcher == nil else { return }
        if let existing = RemoteToken.load(from: tokenURL) {
            token = existing
        } else {
            let fresh = RemoteToken.generate()
            guard !FileManager.default.fileExists(atPath: tokenURL.path),
                  RemoteToken.save(fresh, to: tokenURL) else { storageFailed(); return }
            token = fresh
        }
        failure = nil
        watcher = Task { [weak self, addressProvider] in
            while !Task.isCancelled {
                let address = await addressProvider()
                guard !Task.isCancelled, let self else { return }
                self.updateAddress(address)
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func storageFailed() {
        stop()
        store.preferences.remoteAccess = false
        failure = String(localized: "Eşleştirme anahtarı güvenle okunamadı veya kaydedilemedi. Erişim kapalı. Dosya izinlerini kontrol et veya eşleştirmeyi sıfırla.")
    }

    private func updateAddress(_ address: String?) {
        guard let token, store.preferences.remoteAccess else { stop(); return }
        if let address, tailscale == address, server?.isListening(on: address) == true {
            applyPairingRequests()
            return
        }
        disconnect()
        guard let address, RemoteNetwork.isTailscale(address) else {
            failure = String(localized: "Tailscale doğrulanamadı. Mac’te Tailscale ve komut satırı aracını kontrol et.")
            return
        }
        let server = RemoteServer(store: store, usage: usage, token: token, sleepLock: sleepLock)
        do { try server.listen(host: address, port: port) } catch {
            failure = error.localizedDescription
            return
        }
        failure = nil
        tailscale = address
        addresses = [address]
        self.server = server
        // Ad, telefona giden duruma girer; telefon onunla bağlanınca VPN'i iOS açabilir.
        Task { [weak server, nameProvider] in
            let name = await nameProvider()
            server?.tailnetName = name
        }
        applyPairingRequests()
        let tap = TerminalTap(base: tapBase) { [weak server] sessionID, data in
            // Parçalar sırayla işlenmek zorundadır; ana kuyruk sırayı korur.
            DispatchQueue.main.async { MainActor.assumeIsolated { server?.output(sessionID, data) } }
        }
        let capture = TerminalCapture(tap: tap, server: server)
        self.capture = capture
        TerminalPane.onViewCreated = { [weak capture] in capture?.viewCreated($0, $1) }
        server.onClientsChanged = { [weak capture] in capture?.phonesChanged($0) }
        server.observe()
    }

    /// Eşleştirme isteği dinleyicisini tercihe göre açar ya da kapatır.
    func applyPairingRequests() {
        guard store.preferences.remoteAccess, store.preferences.pairingRequests, let token, let address = tailscale, server != nil else {
            desk?.stop()
            desk = nil
            beacon?.stop()
            beacon = nil
            return
        }
        if desk?.isListening == true { return }
        desk?.stop()
        beacon?.stop()
        beacon = nil
        let desk = PairingDesk(grant: PairingRequest.Grant(host: address, port: port, token: token), approver: approver)
        do { try desk.listen(host: address, port: PairingRequest.port(for: port)) } catch {
            self.desk = nil
            return
        }
        self.desk = desk
        beacon = PairingBeacon(name: Host.current().localizedName ?? "Mac", host: address, port: PairingRequest.port(for: port))
    }

    /// Sekme kapandı: yakalanan çıktısı silinir.
    func forget(_ sessionID: UUID) {
        capture?.forget(sessionID)
        server?.forget(sessionID)
    }

    func stop() {
        watcher?.cancel()
        watcher = nil
        token = nil
        disconnect()
    }

    private func disconnect() {
        if let capture {
            TerminalPane.onViewCreated = nil
            server?.onClientsChanged = nil
            capture.stop()
            self.capture = nil
        }
        desk?.stop()
        desk = nil
        beacon?.stop()
        beacon = nil
        server?.stop()
        server = nil
        addresses = []
        tailscale = nil
        failure = nil
    }

    func resetPairing() {
        stop()
        guard RemoteToken.save(RemoteToken.generate(), to: tokenURL) else { storageFailed(); return }
        apply()
    }
}
