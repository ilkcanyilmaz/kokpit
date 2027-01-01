import Foundation
import Network
import Observation
import UIKit

/// Bir Mac'teki Kokpit'e bağlantı: durumu alır, komut gönderir, terminal çıktısını izleyen görünüme iletir.
/// Eşleştirilen her Mac'in kendi bağlantısı vardır; hepsi `MacFleet` içinde durur.
@MainActor
@Observable
final class RemoteClient {
    enum Phase: Equatable {
        case idle, connecting, connected
        /// Bağlanılamadı ya da bağlantı koptu; nedeni `problem`. Kendiliğinden yeniden denenir.
        case failed
        /// Mac bağlantıyı reddetti (anahtar geçersiz ya da sürüm uyuşmuyor); yeniden denenmez.
        case denied(String)
    }

    struct ServerTranscript: Sendable {
        var text: String
        var truncated: Bool
    }

    typealias OutputHandler = (_ data: Data, _ reset: Bool, _ cols: Int, _ rows: Int) -> Void

    private(set) var phase = Phase.idle
    /// Son denemenin neden başarısız olduğu. Yeniden denenirken de durur: ileti her denemede kaybolup geri gelmesin.
    private(set) var problem: ConnectionProblem?
    private(set) var snapshot = RemoteSnapshot()
    private(set) var pairing: RemotePairing?
    /// Mac'in tanıdığı sonradan eklenmiş istekler; eski Mac tanımadığı iletide bağlantıyı kapatır.
    private(set) var features: Set<String> = []
    /// Hesap telefondan değiştirilebilir mi: Mac destekliyor ve geçilecek başka hesap var.
    var canSwitchAccounts: Bool { features.contains(RemoteProtocol.accountFeature) && snapshot.accounts.count > 1 }
    /// Bu Mac'in Tailscale'ine göre ağdaki diğer Mac'ler; eşleştirme ekranında önerilir.
    private(set) var nearby: [RemotePeer] = []
    var notice: String?
    /// Uygulamanın içindeki Tailscale; açıksa bağlantı onun üzerinden kurulur. Bütün Mac'ler aynı düğümü kullanır.
    let tailnet: Tailnet
    /// Mac'ten yeni durum gelince çağrılır: paylaşım eklentisinin listesi ve önerileri güncellenir.
    @ObservationIgnored var onSnapshot: ((RemoteSnapshot) -> Void)?
    /// Bağlantı kurulunca çağrılır: bekleyen paylaşımlar gönderilir.
    @ObservationIgnored var onConnected: (() -> Void)?
    /// Bir sekmeye istem gönderildi.
    @ObservationIgnored var onPrompt: ((UUID) -> Void)?
    @ObservationIgnored private var attachWaiters: [UUID: CheckedContinuation<AttachmentSender.Outcome, Never>] = [:]
    @ObservationIgnored private var attempt = 0
    /// Son denemede Tailscale adı kullanıldı ve bağlantı kurulamadı; sıradaki deneme IP adresiyle yapılır.
    @ObservationIgnored private var nameFailed = false
    @ObservationIgnored private var usedName = false
    @ObservationIgnored private var socket: RemoteSocket?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    /// Mac'ten en son ileti geldiği an; çıktı akarken yoklamanın gecikmesi kopukluk sayılmaz.
    @ObservationIgnored private var lastMessage = ContinuousClock.now
    /// İzleyen görünüm (`owner`) ve işleyicisi: kapanan eski görünüm, aynı sekmeyi açan yenisinin aboneliğini bırakmasın.
    @ObservationIgnored private var handlers: [UUID: (owner: ObjectIdentifier, handle: OutputHandler)] = [:]
    /// Sekmelerin istediği boyut; yeniden bağlanınca Mac'e baştan bildirilir.
    @ObservationIgnored private var fits: [UUID: (cols: Int, rows: Int)] = [:]
    @ObservationIgnored private var feeds: [UUID: ChatFeed] = [:]
    @ObservationIgnored private var transcriptWaiters: [UUID: [CheckedContinuation<ServerTranscript?, Never>]] = [:]
    /// Mac'siz demo; açıkken ağa bağlanılmaz ve anahtar zincirine yazılmaz.
    @ObservationIgnored private var demo: DemoServer?
    /// Demo açık mı. `pairing` ile birlikte değiştiği için görünümler yeniden çizilir.
    var isDemo: Bool { demo != nil }

    init(tailnet: Tailnet) {
        self.tailnet = tailnet
    }

    func tailnetCameUp() {
        guard pairing != nil, tailnet.isEnabled, phase != .connected else { return }
        if case .denied = phase { return }
        connect()
    }

    /// Kayıtlı eşleştirmeyle bağlanır.
    func restore(_ saved: RemotePairing) {
        guard pairing == nil else { return }
        pairing = saved
        connect()
    }

    /// Eşleşmemiş telefonda demoyu açar: kurgusal bir Mac bağlıymış gibi davranır.
    func startDemo() {
        guard demo == nil, pairing == nil else { return }
        let demo = DemoServer()
        self.demo = demo
        notice = nil
        pairing = DemoServer.pairing
        demo.greeting.forEach(handle)
    }

    func pair(_ pairing: RemotePairing) -> Bool {
        guard self.pairing == nil, PairingStore.save(pairing) else { return false }
        self.pairing = pairing
        connect()
        return true
    }

    func unpair() {
        if demo != nil {
            demo = nil
            heartbeat?.cancel()
            pairing = nil
            snapshot = RemoteSnapshot()
            phase = .idle
            return
        }
        guard let host = pairing?.host, PairingStore.clear(host: host) else {
            notice = String(localized: "Eşleştirme Anahtar Zinciri’nden silinemedi. Tekrar dene veya Mac’te eşleştirmeyi sıfırla.")
            return
        }
        // Süren bir bağlanma denemesi eşleştirme kaldırıldıktan sonra sonuçlanmasın.
        attempt += 1
        heartbeat?.cancel()
        retry?.cancel()
        socket?.close()
        socket = nil
        pairing = nil
        for id in Array(transcriptWaiters.keys) { finishTranscript(id, nil) }
        for id in Array(attachWaiters.keys) { finishAttach(id, .unreachable) }
        feeds.removeAll()
        handlers.removeAll()
        fits.removeAll()
        notice = nil
        nearby = []
        snapshot = RemoteSnapshot()
        problem = nil
        phase = .idle
    }

    /// Ağdaki Mac'leri yeniden sorar.
    func refreshNearby() {
        send(.listMacs)
    }

    /// Uygulama öne geldi. Gömülü Tailscale açıkken arka planda kalan bağlantıya güvenilmez:
    /// iOS askıdaki uygulamanın yerel kapılarını geri alır ve kopukluk ancak çok sonra fark edilir.
    func becameActive() {
        guard pairing != nil else { return }
        if tailnet.wasBackgrounded, phase == .connected || phase == .connecting {
            connect()
        } else if phase == .connected {
            // Askıdayken kopan bağlantı hâlâ açık görünür; terminal donuk kalmasın diye hemen yoklanır.
            Task { await probe(timeout: .seconds(3)) }
        } else {
            reconnectIfNeeded()
        }
    }

    /// Mac yanıt vermiyorsa bağlantıyı baştan kurar.
    private func probe(timeout: Duration) async {
        guard phase == .connected, let socket else { return }
        let start = ContinuousClock.now
        let alive = await socket.ping(timeout: timeout)
        guard !alive, lastMessage < start, phase == .connected, self.socket === socket else { return }
        connect()
    }

    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self, self.phase == .connected else { return }
                await self.probe(timeout: .seconds(6))
            }
        }
    }

    func reconnectIfNeeded() {
        guard pairing != nil else { return }
        switch phase {
        case .connected, .connecting, .denied: break
        case .idle, .failed: connect()
        }
    }

    func connect() {
        if demo != nil { return }
        guard let pairing else { return }
        heartbeat?.cancel()
        retry?.cancel()
        socket?.close()
        socket = nil
        phase = .connecting
        attempt += 1
        guard tailnet.isEnabled else {
            // Sistemin Tailscale'i kullanılıyorsa önce ad denenir: iOS VPN'i ada bağlanınca açabilir. Ad başarısız
            // olursa bir sonraki deneme IP'yle yapılır, o da olmazsa yeniden ad.
            let name = snapshot.tailnetName ?? ShareBox.tailnetName(host: pairing.host)
            let hosts = pairing.hosts(tailnetName: name, prefersName: MobileSettings.connectsByTailnetName)
            usedName = hosts.count > 1 && !nameFailed
            nameFailed = false
            open(pairing, proxy: nil, host: usedName ? hosts[0] : pairing.host)
            watchHandshake(attempt)
            return
        }
        usedName = false
        // Düğüm henüz ağda değilse beklenir; ağa katılınca `tailnetCameUp` yeniden dener.
        tailnet.startIfEnabled()
        guard tailnet.isRunning else { return }
        let current = attempt
        Task { [weak self] in
            guard let self else { return }
            let proxy = await self.tailnet.proxy()
            guard current == self.attempt else { return }
            if let proxy {
                self.open(pairing, proxy: proxy)
                self.watchHandshake(current)
            } else {
                self.fail(.tailnetDown)
            }
        }
    }

    private func open(_ pairing: RemotePairing, proxy: ProxyConfiguration?, host: String? = nil) {
        let host = host ?? pairing.host
        let socket = RemoteSocket(host: host, port: pairing.port, token: pairing.token, proxy: proxy, waitsForNetwork: host != pairing.host)
        self.socket = socket
        socket.onReady = { [weak self, weak socket] in
            guard let self, let socket, self.socket === socket else { return }
            guard let data = RemoteCoding.encode(ClientMessage.hello(token: pairing.token, device: UIDevice.current.name, version: RemoteProtocol.version, language: AppLanguage.current)) else { return }
            socket.send(data)
        }
        socket.onMessage = { [weak self, weak socket] data in
            guard let self, let socket, self.socket === socket, let message = RemoteCoding.decode(ServerMessage.self, from: data) else { return }
            self.lastMessage = .now
            self.handle(message)
        }
        socket.onClose = { [weak self, weak socket] ending in
            guard let self, let socket, self.socket === socket else { return }
            self.socket = nil
            if case .denied = self.phase { return }
            self.lost(ending)
        }
        socket.start()
    }

    /// `ending` yoksa Mac süresinde yanıt vermedi.
    private func lost(_ ending: RemoteSocket.Ending?) {
        fail(ConnectionProblem(ending, embedded: tailnet.isEnabled, macIsOnline: tailnet.peers.contains { $0.host == pairing?.host }))
    }

    private func fail(_ problem: ConnectionProblem) {
        heartbeat?.cancel()
        if usedName, phase == .connecting { nameFailed = true }
        // Vekil ölmüşse düğüm yeniden başlar ve ağa katılınca bağlanılır.
        if tailnet.connectionFailed(proxyIsDown: problem == .tailnetDown) {
            self.problem = nil
            phase = .connecting
        } else {
            self.problem = problem
            phase = .failed
            scheduleRetry()
        }
    }

    /// Mac uyuyorsa ya da vekilin ardındaki düğüm ölmüşse bağlantı ne kurulur ne düşer; süre dolunca kopmuş sayılır.
    private func watchHandshake(_ current: Int) {
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, let self, current == self.attempt, self.phase == .connecting else { return }
            self.socket?.close()
            self.socket = nil
            self.lost(nil)
        }
    }

    private func scheduleRetry() {
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, case .failed = self.phase else { return }
            self.connect()
        }
    }

    private func handle(_ message: ServerMessage) {
        switch message {
        case .welcome(_, _, let features):
            self.features = Set(features ?? [])
            phase = .connected
            problem = nil
            retry?.cancel()
            startHeartbeat()
            tailnet.connectionSucceeded()
            // Yeniden bağlanınca izlenen sekmeler baştan istenir; Mac son çıktıyı yeniden gönderir.
            for session in handlers.keys {
                send(.subscribe(session: session))
                // Boyut isteği bağlantıyla birlikte düşer; yinelenmezse ekran Mac'in (masaüstü) boyutunda kalır.
                if let fit = fits[session] { send(.fit(session: session, cols: fit.cols, rows: fit.rows)) }
            }
            for session in feeds.keys { send(.follow(session: session, on: true)) }
            send(.listMacs)
            onConnected?()
        case .denied(let reason):
            phase = .denied(reason)
            problem = nil
            socket?.close()
            socket = nil
        case .snapshot(let snapshot):
            self.snapshot = snapshot
            onSnapshot?(snapshot)
        case .output(let session, let data, let reset, let cols, let rows):
            handlers[session]?.handle(data, reset, cols, rows)
        case .notice(let text):
            notice = text
        case .transcript(let session, let text, let truncated):
            finishTranscript(session, text.map { ServerTranscript(text: $0, truncated: truncated) })
        case .chat(let session, let items, let reset, let truncated, let available):
            feeds[session]?.apply(items, reset: reset, truncated: truncated, available: available)
        case .sleeping:
            notice = String(localized: "Mac uykuya geçiyor. Mac uyandığında bağlantı kendiliğinden yeniden kurulur.")
        case .attached(let id, let error):
            finishAttach(id, error.map(AttachmentSender.Outcome.rejected) ?? .sent)
        case .macs(let macs):
            nearby = macs
        case .changes, .fileDiff, .restarted:
            break
        }
    }

    /// Dosyayı Mac'teki sekmenin istem satırına ekletir; `session` yoksa Mac'te seçili sekme.
    func attach(_ data: Data, name: String, to session: UUID?) async -> AttachmentSender.Outcome {
        guard phase == .connected else { return .unreachable }
        let id = UUID()
        return await withCheckedContinuation { continuation in
            attachWaiters[id] = continuation
            guard send(.attach(id: id, session: session, name: name, data: data)) else {
                finishAttach(id, .unreachable)
                return
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(40))
                self?.finishAttach(id, .unreachable)
            }
        }
    }

    private func finishAttach(_ id: UUID, _ outcome: AttachmentSender.Outcome) {
        attachWaiters.removeValue(forKey: id)?.resume(returning: outcome)
    }

    /// Claude sekmesindeki konuşmanın düz metnini Mac'ten ister. Mac yanıt vermezse (eski sürüm, kopuk bağlantı) `nil`.
    func transcript(of session: UUID) async -> ServerTranscript? {
        guard phase == .connected else { return nil }
        return await withCheckedContinuation { continuation in
            let first = transcriptWaiters[session] == nil
            transcriptWaiters[session, default: []].append(continuation)
            guard first else { return }
            send(.transcript(session: session))
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                self?.finishTranscript(session, nil)
            }
        }
    }

    private func finishTranscript(_ session: UUID, _ result: ServerTranscript?) {
        guard let waiters = transcriptWaiters.removeValue(forKey: session) else { return }
        waiters.forEach { $0.resume(returning: result) }
    }

    /// Bağlantı kurulmadan ileti gönderilmez: Mac ilk iletinin eşleştirme anahtarı olmasını bekler, başkasını reddeder.
    @discardableResult
    func send(_ message: ClientMessage) -> Bool {
        if let demo {
            guard phase == .connected else { return false }
            // Mac'in yanıtı gibi sonradan gelir: görünüm aboneliğini kurmadan çıktı işlenmesin.
            let replies = demo.reply(to: message)
            DispatchQueue.main.async { [weak self] in replies.forEach { self?.handle($0) } }
            return true
        }
        guard phase == .connected, let socket, let data = RemoteCoding.encode(message) else { return false }
        socket.send(data)
        if case .prompt(let session, _) = message { onPrompt?(session) }
        return true
    }

    /// Sekmenin konuşmasını canlı izler; Mac önce son kısmı, sonra eklenenleri gönderir.
    func follow(_ session: UUID) -> ChatFeed {
        let feed = ChatFeed()
        feeds[session] = feed
        send(.follow(session: session, on: true))
        return feed
    }

    /// `feed`: bırakan görünümün akışı. Aynı sekme bu arada yeniden açıldıysa yenisinin akışı sürer.
    func unfollow(_ session: UUID, feed: ChatFeed?) {
        guard let feed, feeds[session] === feed else { return }
        feeds[session] = nil
        send(.follow(session: session, on: false))
    }

    func subscribe(_ session: UUID, owner: AnyObject, handler: @escaping OutputHandler) {
        handlers[session] = (ObjectIdentifier(owner), handler)
        send(.subscribe(session: session))
    }

    func unsubscribe(_ session: UUID, owner: AnyObject) {
        guard handlers[session]?.owner == ObjectIdentifier(owner) else { return }
        handlers[session] = nil
        fits[session] = nil
        send(.unsubscribe(session: session))
    }

    /// Mac'teki sekmenin daralacağı boyut; `cols` 0 ise Mac kendi boyutuna döner.
    func fit(_ session: UUID, owner: AnyObject, cols: Int, rows: Int) {
        guard handlers[session]?.owner == ObjectIdentifier(owner) else { return }
        fits[session] = cols > 0 ? (cols, rows) : nil
        send(.fit(session: session, cols: cols, rows: rows))
    }
}
