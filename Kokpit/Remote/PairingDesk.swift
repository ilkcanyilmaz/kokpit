import AppKit
import Foundation
import Network
import OSLog

/// Telefondan gelen eşleştirme isteklerini dinler (`PairingRequest`). Her istek Mac'teki kişiye sorulur; onaylanırsa
/// eşleştirme anahtarı şifrelenerek telefona gönderilir. Aynı anda tek istek beklenir, diğerleri reddedilir. Onaylanmayan
/// istekten sonra aynı adres bir süre yeniden soramaz; ağdaki bir cihaz pencereyi art arda açtıramaz.
@MainActor
final class PairingDesk {
    /// Onay sorusu: telefonun adı (Tailscale'e göre, yoksa telefonun söylediği) verilir; yanıt `true` ise onaylandı.
    /// Dönen işlem soruyu geri çeker (telefon vazgeçti ya da süre doldu).
    typealias Approver = @MainActor (_ device: String, _ answer: @escaping @MainActor (Bool) -> Void) -> (() -> Void)

    private final class Request {
        let socket: RemoteSocket
        let address: String
        /// Telefonun dili; isteğiyle birlikte gelir.
        var language = AppLanguage.turkish
        var isAsking = false
        var isDone = false
        var isApproved = false
        var withdraw: (() -> Void)?
        init(socket: RemoteSocket, address: String) {
            self.socket = socket
            self.address = address
        }
    }

    private let grant: PairingRequest.Grant
    private let approver: Approver
    private let deviceName: @Sendable (String) async -> String?
    private let cooldown: Duration
    /// Onaylanmayan isteklerin adresleri ve yeniden sorabilecekleri an.
    private var blocked: [String: ContinuousClock.Instant] = [:]
    private var listener: NWListener?
    /// Dinleyici adresin dönmesini bekliyor; `RemoteServer.stalled` gibi.
    private var isStalled = false
    private var current: Request?
    /// Meşgulken reddedilen bağlantılar; yanıt gidene kadar tutulur.
    private var refused: [ObjectIdentifier: RemoteSocket] = [:]
    private var isStopped = false
    private let log = Logger(subsystem: "app.kokpit", category: "pairing")

    init(grant: PairingRequest.Grant, approver: @escaping Approver = PairingDesk.ask,
         deviceName: @escaping @Sendable (String) async -> String? = { await RemoteNetwork.deviceName(at: $0) },
         cooldown: Duration = .seconds(60)) {
        self.grant = grant
        self.approver = approver
        self.deviceName = deviceName
        self.cooldown = cooldown
    }

    func listen(host: String, port: UInt16) throws {
        guard !isStopped, host == "127.0.0.1" || RemoteNetwork.isTailscale(host),
              port > 0, let endpointPort = NWEndpoint.Port(rawValue: port) else { throw URLError(.badURL) }
        let parameters = PairingRequest.parameters()
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: endpointPort)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self, weak listener] connection in
            MainActor.assumeIsolated {
                guard let self, !self.isStopped, let listener, self.listener === listener,
                      case .hostPort(.ipv4(let peer), _) = connection.endpoint else { connection.cancel(); return }
                let address = peer.rawValue.map { String($0) }.joined(separator: ".")
                guard host == "127.0.0.1" ? peer == .loopback : RemoteNetwork.isTailscale(address) else { connection.cancel(); return }
                self.accept(connection, from: address)
            }
        }
        let log = log
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            MainActor.assumeIsolated {
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .ready:
                    self.isStalled = false
                case .waiting(let error):
                    log.error("Eşleştirme dinleyicisi bekliyor: \(error.localizedDescription, privacy: .public)")
                    self.isStalled = true
                case .failed(let error):
                    log.error("Eşleştirme dinleyicisi kapandı: \(error.localizedDescription, privacy: .public)")
                    listener.cancel()
                    self.listener = nil
                default:
                    break
                }
            }
        }
        listener.start(queue: .main)
        self.listener?.cancel()
        self.listener = listener
        isStalled = false
    }

    var isListening: Bool { listener != nil && !isStalled }

    func stop() {
        isStopped = true
        listener?.cancel()
        listener = nil
        if let current { finish(current) }
        refused.values.forEach { $0.close() }
        refused = [:]
    }

    private func accept(_ connection: NWConnection, from address: String) {
        let socket = RemoteSocket(connection: connection, requiresKey: false)
        blocked = blocked.filter { $0.value > .now }
        guard blocked[address] == nil else {
            refuse(socket, reason: "Bu telefonun isteği az önce onaylanmadı. Bir dakika sonra tekrar dene.")
            return
        }
        guard current == nil else {
            refuse(socket, reason: "Mac başka bir eşleştirme isteğini bekliyor. Biraz sonra tekrar dene.")
            return
        }
        let request = Request(socket: socket, address: address)
        current = request
        socket.onMessage = { [weak self, weak request] data in
            guard let self, let request else { return }
            self.handle(data, from: address, request: request)
        }
        socket.onClose = { [weak self, weak request] _ in
            guard let self, let request else { return }
            self.finish(request)
        }
        socket.start()
        // İsteğini göndermeyen ya da onay beklerken sonuçlanmayan bağlantı kapatılır.
        Task { [weak self, weak request] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, let request, !request.isAsking else { return }
            self.finish(request)
        }
        Task { [weak self, weak request] in
            try? await Task.sleep(for: PairingRequest.approvalTimeout)
            guard let self, let request else { return }
            if !request.isDone { Self.decline(request.socket, "Mac’te zamanında onaylanmadı.", in: request.language) }
            self.finish(request)
        }
    }

    /// İsteği sormadan, kısa bir yanıtla kapatır. Telefon bağlanır bağlanmaz isteğini gönderir; yanıt onun dilinde yazılsın
    /// diye istek beklenir. Yanıt gidene kadar bağlantı tutulur.
    private func refuse(_ socket: RemoteSocket, reason: LocalizedStringResource) {
        let key = ObjectIdentifier(socket)
        refused[key] = socket
        socket.onMessage = { [weak socket] data in
            guard let socket else { return }
            socket.onMessage = nil
            guard data.count <= 4096, case .request(_, _, _, let language)? = RemoteCoding.decode(PairingRequest.PhoneMessage.self, from: data) else { return }
            Self.decline(socket, reason, in: AppLanguage(phone: language))
        }
        socket.onClose = { [weak self] _ in self?.refused[key] = nil }
        socket.start()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.refused.removeValue(forKey: key)?.close()
        }
    }

    private func handle(_ data: Data, from address: String, request: Request) {
        guard current === request, !request.isAsking, !request.isDone, data.count <= 4096,
              case .request(let claimed, let phoneKey, let version, let language)? = RemoteCoding.decode(PairingRequest.PhoneMessage.self, from: data)
        else { finish(request); return }
        request.language = AppLanguage(phone: language)
        guard version == RemoteProtocol.version else {
            Self.decline(request.socket, "Sürümler uyuşmuyor: Mac \(RemoteProtocol.version), telefon \(version). İkisini de güncelle.", in: request.language)
            finish(request, after: .seconds(1))
            return
        }
        let exchange = PairingRequest.Exchange()
        let macKey = exchange.publicKey
        guard let secret = exchange.secret(peer: phoneKey, phone: phoneKey, mac: macKey) else { finish(request); return }
        request.isAsking = true
        Self.send(.key(macKey), on: request.socket)
        let fallback = Self.cleanName(claimed)
        Task { [weak self, weak request] in
            let known = await self?.deviceName(address)
            guard let self, let request, self.current === request, !request.isDone else { return }
            let name = [known, fallback.isEmpty ? nil : fallback].compactMap { $0 }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            let label = name.isEmpty ? address : name.joined(separator: " · ")
            request.withdraw = self.approver(label) { [weak self, weak request] approved in
                guard let self, let request, self.current === request, !request.isDone else { return }
                request.withdraw = nil
                request.isApproved = approved
                if approved, let sealed = PairingRequest.seal(self.grant, with: secret) {
                    Self.send(.approved(sealed: sealed), on: request.socket)
                    self.log.info("Eşleştirme isteği onaylandı")
                } else {
                    Self.decline(request.socket, "Mac’te reddedildi.", in: request.language)
                }
                self.finish(request, after: .seconds(1))
            }
        }
    }

    /// İsteği bitirir; yanıt yoldayken bağlantı hemen kesilmesin diye `after` kadar beklenebilir.
    private func finish(_ request: Request, after delay: Duration? = nil) {
        guard !request.isDone else { return }
        request.isDone = true
        // Soru gösterildi ama onaylanmadı (reddedildi, süresi doldu ya da telefon vazgeçti).
        if request.isAsking, !request.isApproved { blocked[request.address] = .now + cooldown }
        request.withdraw?()
        request.withdraw = nil
        if current === request { current = nil }
        guard let delay else { request.socket.close(); return }
        Task {
            try? await Task.sleep(for: delay)
            request.socket.close()
        }
    }

    private static func send(_ message: PairingRequest.MacMessage, on socket: RemoteSocket) {
        if let data = RemoteCoding.encode(message) { socket.send(data) }
    }

    private static func decline(_ socket: RemoteSocket, _ reason: LocalizedStringResource, in language: AppLanguage) {
        send(.declined(reason: String(reason, in: language)), on: socket)
    }

    /// Telefonun gönderdiği ad yalnızca gösterilir: denetim karakterleri atılır ve kısaltılır.
    static func cleanName(_ name: String) -> String {
        let visible = String(String.UnicodeScalarView(name.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !CharacterSet.illegalCharacters.contains($0) && $0.properties.generalCategory != .format
        }))
        return String(visible.trimmingCharacters(in: .whitespacesAndNewlines).prefix(PairingRequest.deviceNameLimit))
    }

    // MARK: Onay penceresi

    /// Pencere, kullanıcı terminale yazarken kendiliğinden açılır. Yazılmakta olan Enter ya da boşluk izin vermesin diye
    /// "İzin Ver" hiçbir tuşa bağlı değildir ve odak "Reddet"te başlar; Esc reddeder.
    static func alert(device: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(device)” bu Mac’e bağlanmak istiyor")
        alert.informativeText = String(localized: "İzin verirsen bu cihaz Mac’teki sekmeleri görebilir ve terminalde komut çalıştırabilir. İsteği sen göndermediysen reddet.")
        let allow = alert.addButton(withTitle: String(localized: "İzin Ver"))
        let decline = alert.addButton(withTitle: String(localized: "Reddet"))
        alert.layout()
        allow.keyEquivalent = ""
        decline.keyEquivalent = "\u{1b}"
        alert.window.defaultButtonCell = nil
        alert.window.initialFirstResponder = decline
        return alert
    }

    /// Onayı Kokpit'in penceresinde sorar ve Kokpit'i öne getirir.
    static func ask(device: String, answer: @escaping @MainActor (Bool) -> Void) -> (() -> Void) {
        let alert = alert(device: device)
        NSApp.activate()
        NSApp.requestUserAttention(.criticalRequest)
        let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
        var answered = false
        let reply: (NSApplication.ModalResponse) -> Void = { response in
            guard !answered else { return }
            answered = true
            answer(response == .alertFirstButtonReturn)
        }
        if let window {
            alert.beginSheetModal(for: window) { response in MainActor.assumeIsolated { reply(response) } }
            return { [weak window] in
                guard !answered else { return }
                answered = true
                window?.endSheet(alert.window, returnCode: .abort)
            }
        }
        // Açık pencere yok: ayrı bir pencere olarak gösterilir.
        alert.window.level = .modalPanel
        alert.window.center()
        alert.window.makeKeyAndOrderFront(nil)
        let observer = AlertButtons(alert: alert, reply: reply)
        return {
            guard !answered else { return }
            answered = true
            observer.close()
        }
    }

    /// Pencereye bağlı olmayan onay sorusunun düğmeleri.
    @MainActor private final class AlertButtons: NSObject {
        private let alert: NSAlert
        private let reply: (NSApplication.ModalResponse) -> Void
        private var keepAlive: AlertButtons?

        init(alert: NSAlert, reply: @escaping (NSApplication.ModalResponse) -> Void) {
            self.alert = alert
            self.reply = reply
            super.init()
            for (index, button) in alert.buttons.enumerated() {
                button.tag = NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + index
                button.target = self
                button.action = #selector(pressed(_:))
            }
            keepAlive = self
        }

        @objc private func pressed(_ sender: NSButton) {
            reply(NSApplication.ModalResponse(sender.tag))
            close()
        }

        func close() {
            alert.window.orderOut(nil)
            keepAlive = nil
        }
    }
}
