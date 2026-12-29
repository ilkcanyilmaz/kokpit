import AppKit
import Foundation
import Network
import Observation

/// Başka bir Mac'teki Kokpit'e bağlantı: telefon uygulamasıyla aynı protokol. Oradaki projelerin sekmeleri bu Mac'te
/// gösterilir ve yönetilir; süreçler o Mac'te çalışır.
@MainActor
@Observable
final class RemoteMacConnection {
    enum Phase: Equatable {
        case idle, connecting, connected
        case failed(String)
        /// Mac bağlantıyı reddetti (anahtar geçersiz ya da sürüm uyuşmuyor); kendiliğinden yeniden denenmez.
        case denied(String)
    }

    typealias OutputHandler = (_ data: Data, _ reset: Bool, _ cols: Int, _ rows: Int) -> Void

    let pairing: RemoteMacs.Saved
    private(set) var phase = Phase.idle
    private(set) var snapshot = RemoteSnapshot()
    /// Son bağlantı ne zaman koptu; bağlantı yokken ne kadar süredir ulaşılamadığını göstermek için.
    private(set) var lostAt: Date?
    var host: String { pairing.host }
    var name: String { snapshot.macName.isEmpty ? pairing.name : snapshot.macName }
    var isConnected: Bool { phase == .connected }
    /// Bağlantı koptu ve kendiliğinden yeniden deneniyor (reddedilmedi, kapatılmadı); son bilinen durum hâlâ gösterilebilir.
    var isReconnecting: Bool {
        switch phase {
        case .connecting, .failed: lostAt != nil && !isStopped
        case .idle, .connected, .denied: false
        }
    }
    @ObservationIgnored var onSnapshot: ((RemoteSnapshot) -> Void)?
    @ObservationIgnored private var socket: RemoteSocket?
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var lastMessage = ContinuousClock.now
    @ObservationIgnored private var isStopped = false
    /// İzleyen terminal görünümü (`owner`) ve işleyicisi: kapanan eski görünüm yenisinin aboneliğini bırakmasın.
    @ObservationIgnored private var handlers: [UUID: (owner: ObjectIdentifier, handle: OutputHandler)] = [:]
    /// Sekmelerin istediği boyut; yeniden bağlanınca Mac'e baştan bildirilir.
    @ObservationIgnored private var fits: [UUID: (cols: Int, rows: Int)] = [:]
    /// Yanıt bekleyen istek ve onu bekleyenler. Süresi dolan zamanlayıcı yalnızca kendi isteğini bitirsin diye kimliği var.
    private struct Request<Answer: Sendable> {
        let id = UUID()
        var waiters: [CheckedContinuation<Answer?, Never>] = []
    }

    /// Diff isteğinin yanıtı. `available` yanlışsa dosya o Mac'te artık değişmiş görünmüyor.
    struct Diff: Sendable {
        var lines: [RemoteDiffLine]
        var truncated: Bool
        var available: Bool
    }

    /// Bu Mac'ten istenen yeni sekme; açılınca ona geçilir. `known`: istek sırasında zaten var olan sekmeler.
    private struct Opening {
        let project: UUID
        let kind: String
        var known: Set<UUID>
        let deadline: ContinuousClock.Instant
    }

    /// Karşı Mac'in bildirdiği sonradan eklenmiş istekler; eski Kokpit hiçbirini bildirmez.
    private(set) var features: Set<String> = []
    /// O Mac değişiklikleri gösterebiliyor mu. Eski Kokpit isteği tanımaz ve bağlantıyı kapatırdı.
    var supportsChanges: Bool { features.contains(RemoteProtocol.changesFeature) }
    var supportsRestart: Bool { features.contains(RemoteProtocol.restartFeature) }
    /// Bu Mac'ten açılması istenen sekme o Mac'te açıldı.
    @ObservationIgnored var onOpened: ((_ project: UUID, _ session: UUID) -> Void)?
    @ObservationIgnored private var openings: [Opening] = []
    @ObservationIgnored private var changeRequests: [String: Request<RemoteChanges>] = [:]
    @ObservationIgnored private var diffRequests: [String: Request<Diff>] = [:]
    @ObservationIgnored private var restartRequests: [UUID: Request<Bool>] = [:]
    @ObservationIgnored private var attachWaiters: [UUID: CheckedContinuation<String?, Never>] = [:]
    /// Mac'in değişiklik, diff ve yeniden başlatma isteklerini yanıtlaması için tanınan süre.
    @ObservationIgnored var answerTimeout = Duration.seconds(15)
    /// Kapanan sekme görünümlerinin son ekranı. Sekme yeniden açılınca Mac'ten çıktı gelene kadar bu gösterilir; yalnızca
    /// bellekte durur, Mac'te kapanan sekmeninki atılır.
    @ObservationIgnored private var screens: [UUID: Data] = [:]
    /// Abone olunmuş ama Mac'ten henüz çıktısı gelmemiş sekmeler; ekranda yükleniyor göstergesi çıkar.
    private(set) var loading: Set<UUID> = []

    init(pairing: RemoteMacs.Saved) {
        self.pairing = pairing
    }

    func connect() {
        guard !isStopped else { return }
        heartbeat?.cancel()
        retry?.cancel()
        socket?.close()
        socket = nil
        phase = .connecting
        attempt += 1
        let current = attempt
        let token = pairing.token
        let socket = RemoteSocket(host: pairing.host, port: pairing.port, token: token)
        self.socket = socket
        socket.onReady = { [weak socket] in
            let device = Host.current().localizedName ?? "Mac"
            if let data = RemoteCoding.encode(ClientMessage.hello(token: token, device: device, version: RemoteProtocol.version, language: AppLanguage.current)) {
                socket?.send(data)
            }
        }
        socket.onMessage = { [weak self, weak socket] data in
            guard let self, let socket, self.socket === socket,
                  let message = RemoteCoding.decode(ServerMessage.self, from: data) else { return }
            self.lastMessage = .now
            self.handle(message)
        }
        socket.onClose = { [weak self, weak socket] ending in
            guard let self, let socket, self.socket === socket else { return }
            self.socket = nil
            if case .denied = self.phase { return }
            self.lost(Self.text(for: ending, mac: self.name))
        }
        socket.start()
        // Mac uyuyorsa ya da ağ yoksa bağlantı ne kurulur ne düşer; süre dolunca kopmuş sayılır.
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, let self, current == self.attempt, self.phase == .connecting else { return }
            self.socket?.close()
            self.socket = nil
            self.lost(Self.text(for: nil, mac: self.name))
        }
    }

    /// Bağlantının bitişi için kullanıcıya gösterilen metin; `ending` yoksa süre dolmuştur. Sistemin hata metni
    /// ("POSIXErrorCode 61") yerine ne yapılacağı söylenir.
    static func text(for ending: RemoteSocket.Ending?, mac: String) -> String {
        switch ending {
        case .dropped: return String(localized: "Bağlantı kesildi")
        case .keyMismatch: return String(localized: "O Mac'in eşleştirme anahtarı değişmiş; yeniden eşleştir.")
        case .failed, nil: break
        }
        switch ConnectionProblem(ending, embedded: false, macIsOnline: true) {
        case .kokpitClosed:
            return String(localized: "\(mac) ağda ama Kokpit bağlantıyı kabul etmiyor: Kokpit kapalı ya da orada Ayarlar › Uzaktan erişim'de erişim kapalı")
        case .noRoute, .tailnetDown:
            return String(localized: "\(mac) adresine yol yok; bu Mac'te Tailscale açık mı?")
        case .noAnswer, .macOffline, .keyMismatch, .dropped:
            return String(localized: "\(mac) yanıt vermedi; Mac açık ve Tailscale'e bağlı mı?")
        }
    }

    /// Kullanıcı beklemek istemedi: hemen yeniden dener ve bekleme süresi baştan başlar. Reddedilmiş bağlantı da
    /// yeniden denenir (o Mac'te erişim sonradan açılmış olabilir).
    func retryNow() {
        guard !isStopped, phase != .connected else { return }
        failures = 0
        connect()
    }

    /// Bağlantı kopmuşsa hemen yeniden dener (uyandıktan sonra, ağ değişince).
    func reconnectIfNeeded() {
        switch phase {
        case .connected, .connecting, .denied: break
        case .idle, .failed: connect()
        }
    }

    func stop() {
        isStopped = true
        attempt += 1
        heartbeat?.cancel()
        retry?.cancel()
        socket?.close()
        socket = nil
        handlers = [:]
        fits = [:]
        failWaiters()
        phase = .idle
    }

    private func failWaiters() {
        for key in Array(changeRequests.keys) { finish(\.changeRequests, key, nil) }
        for key in Array(diffRequests.keys) { finish(\.diffRequests, key, nil) }
        for key in Array(restartRequests.keys) { finish(\.restartRequests, key, nil) }
        for id in Array(attachWaiters.keys) { finishAttach(id, String(localized: "Bağlantı koptu; dosya gönderilemedi.")) }
    }

    private func lost(_ reason: String) {
        heartbeat?.cancel()
        failWaiters()
        loading.removeAll()
        if phase == .connected || lostAt == nil { lostAt = .now }
        phase = .failed(reason)
        failures += 1
        retry?.cancel()
        // İlk denemeler hızlı, sonra seyrek: uzun süre ulaşılamayan Mac ağı boşuna meşgul etmesin.
        let delay = Duration.seconds(min(3 * failures, 30))
        retry = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, case .failed = self.phase else { return }
            self.connect()
        }
    }

    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self, self.phase == .connected, let socket = self.socket else { return }
                let start = ContinuousClock.now
                let alive = await socket.ping(timeout: .seconds(6))
                guard !alive, self.lastMessage < start, self.phase == .connected, self.socket === socket else { continue }
                socket.close()
                self.socket = nil
                self.lost(Self.text(for: nil, mac: self.name))
                return
            }
        }
    }

    private func handle(_ message: ServerMessage) {
        switch message {
        case .welcome(_, _, let features):
            self.features = Set(features ?? [])
            openings = []
            phase = .connected
            failures = 0
            lostAt = nil
            retry?.cancel()
            startHeartbeat()
            // Yeniden bağlanınca izlenen sekmeler baştan istenir; Mac son çıktıyı yeniden gönderir.
            for session in handlers.keys {
                loading.insert(session)
                send(.subscribe(session: session))
                if let fit = fits[session] { send(.fit(session: session, cols: fit.cols, rows: fit.rows)) }
            }
        case .denied(let reason):
            phase = .denied(reason)
            socket?.close()
            socket = nil
        case .snapshot(let snapshot):
            self.snapshot = snapshot
            let open = Set(snapshot.projects.flatMap { $0.sessions.map(\.id) })
            screens = screens.filter { open.contains($0.key) }
            onSnapshot?(snapshot)
            resolveOpenings()
        case .output(let session, let data, let reset, let cols, let rows):
            loading.remove(session)
            handlers[session]?.handle(data, reset, cols, rows)
        case .changes(let project, let session, let result):
            finish(\.changeRequests, Self.key(project, session), result)
        case .fileDiff(let project, let session, let path, let lines, let truncated, let available):
            finish(\.diffRequests, Self.key(project, session, path), Diff(lines: lines, truncated: truncated, available: available))
        case .restarted(let session, let accepted):
            finish(\.restartRequests, session, accepted)
        case .attached(let id, let error):
            finishAttach(id, error)
        case .notice, .transcript, .chat, .sleeping, .macs:
            break
        }
    }

    @discardableResult
    private func send(_ message: ClientMessage) -> Bool {
        guard phase == .connected, let socket, let data = RemoteCoding.encode(message) else { return false }
        socket.send(data)
        return true
    }

    // MARK: Sekmeler

    /// Sekmeyi izlemeye başlar. Daha önce gösterilmişse son ekranı hemen verilir; Mac'in gönderdiği ekran gelince
    /// onun yerini alır.
    func subscribe(_ session: UUID, owner: AnyObject, handler: @escaping OutputHandler) {
        handlers[session] = (ObjectIdentifier(owner), handler)
        if let screen = screens[session] { handler(screen, true, 0, 0) }
        if send(.subscribe(session: session)) { loading.insert(session) }
    }

    /// `screen`: görünümün son ekranı; sekme yeniden açılınca beklemeden gösterilir.
    func unsubscribe(_ session: UUID, owner: AnyObject, screen: Data? = nil) {
        guard handlers[session]?.owner == ObjectIdentifier(owner) else { return }
        handlers[session] = nil
        fits[session] = nil
        loading.remove(session)
        if let screen, !screen.isEmpty { screens[session] = screen }
        send(.unsubscribe(session: session))
    }

    /// Mac'teki terminal bu boyuta uyar; `cols` 0 ise eski boyutuna döner.
    func fit(_ session: UUID, owner: AnyObject, cols: Int, rows: Int) {
        guard handlers[session]?.owner == ObjectIdentifier(owner) else { return }
        fits[session] = cols > 0 ? (cols, rows) : nil
        send(.fit(session: session, cols: cols, rows: rows))
    }

    func input(_ session: UUID, _ data: Data) {
        send(.input(session: session, data: data))
    }

    // MARK: Değişiklikler

    /// Sekme de anahtara girer: ayrı çalışma kopyalarındaki aynı yol birbirinin yanıtını almasın.
    private static func key(_ project: UUID, _ session: UUID?, _ path: String = "") -> String {
        "\(project.uuidString)|\(session?.uuidString ?? "")|\(path)"
    }

    /// Mac'teki projenin (ya da sekmenin klasörünün) değişen dosyaları; Mac yanıt vermezse `nil`.
    func changes(in project: UUID, session: UUID?) async -> RemoteChanges? {
        guard supportsChanges else { return nil }
        return await ask(\.changeRequests, Self.key(project, session), .changes(project: project, session: session))
    }

    /// Dosyanın diff'i; Mac yanıt vermezse `nil`.
    func diff(of path: String, in project: UUID, session: UUID?) async -> Diff? {
        guard supportsChanges else { return nil }
        return await ask(\.diffRequests, Self.key(project, session, path), .fileDiff(project: project, session: session, path: path))
    }

    /// İsteği gönderip yanıtını bekler; aynı istek zaten yoldaysa onun yanıtı paylaşılır.
    private func ask<Key: Hashable & Sendable, Answer: Sendable>(_ requests: ReferenceWritableKeyPath<RemoteMacConnection, [Key: Request<Answer>]>,
                                                                 _ key: Key, _ message: ClientMessage) async -> Answer? {
        guard phase == .connected else { return nil }
        return await withCheckedContinuation { continuation in
            guard self[keyPath: requests][key] == nil else {
                self[keyPath: requests][key]?.waiters.append(continuation)
                return
            }
            let request = Request(waiters: [continuation])
            self[keyPath: requests][key] = request
            guard send(message) else {
                finish(requests, key, nil)
                return
            }
            let id = request.id, timeout = answerTimeout
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard let self, self[keyPath: requests][key]?.id == id else { return }
                self.finish(requests, key, nil)
            }
        }
    }

    private func finish<Key: Hashable, Answer: Sendable>(_ requests: ReferenceWritableKeyPath<RemoteMacConnection, [Key: Request<Answer>]>,
                                                         _ key: Key, _ answer: Answer?) {
        self[keyPath: requests].removeValue(forKey: key)?.waiters.forEach { $0.resume(returning: answer) }
    }

    // MARK: Dosyalar

    /// Dosyayı o Mac'e gönderir; Mac kaydedip yolunu sekmenin istem satırına yazar (telefondan paylaşmadaki gibi).
    /// Gönderildiyse `nil`, gönderilemediyse nedeni.
    func attach(_ data: Data, name: String, to session: UUID) async -> String? {
        guard !data.isEmpty, data.count <= RemoteProtocol.attachmentLimit else {
            return String(localized: "\(name) gönderilemedi: en fazla \(RemoteProtocol.attachmentLimit / 1_048_576) MB olabilir.")
        }
        guard phase == .connected else { return String(localized: "\(name) gönderilemedi: \(self.name) bağlı değil.") }
        let id = UUID()
        return await withCheckedContinuation { continuation in
            attachWaiters[id] = continuation
            guard send(.attach(id: id, session: session, name: name, data: data)) else {
                finishAttach(id, String(localized: "\(name) gönderilemedi: \(self.name) bağlı değil."))
                return
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(40))
                guard let self else { return }
                self.finishAttach(id, String(localized: "\(name) gönderilemedi: \(self.name) yanıt vermedi."))
            }
        }
    }

    private func finishAttach(_ id: UUID, _ error: String?) {
        attachWaiters.removeValue(forKey: id)?.resume(returning: error)
    }

    /// O Mac'te yeni sekme açar; sekme açılınca `onOpened` çağrılır.
    @discardableResult
    func newSession(in project: UUID, kind: String) -> Bool {
        guard send(.newSession(project: project, kind: kind)) else { return false }
        let known = snapshot.projects.first { $0.id == project }?.sessions.map(\.id) ?? []
        openings.append(Opening(project: project, kind: kind, known: Set(known), deadline: .now + .seconds(20)))
        return true
    }

    /// Bu Mac'ten istenen sekmeyi yeni durumda bulur. Başka bir cihazdan açılan sekmeye geçilmez: kullanıcı yazarken ekran
    /// ve klavye odağı değişirdi.
    private func resolveOpenings() {
        guard !openings.isEmpty else { return }
        var claimed: Set<UUID> = []
        openings.removeAll { opening in
            guard opening.deadline > .now else { return true }
            let sessions = snapshot.projects.first { $0.id == opening.project }?.sessions ?? []
            guard let opened = sessions.first(where: {
                $0.isRunning && $0.kind == opening.kind && !opening.known.contains($0.id) && !claimed.contains($0.id)
            }) else { return false }
            claimed.insert(opened.id)
            onOpened?(opening.project, opened.id)
            return true
        }
        // Art arda istenen sekmelerden kalan, bulunmuş olanı bir daha almasın.
        for index in openings.indices { openings[index].known.formUnion(claimed) }
    }

    /// Claude sekmesini o Mac'te yeniden başlatır; Claude konuşmayı (burada ilerlemiş haliyle) kayıttan sürdürür. Claude o
    /// sırada çalışıyorsa `false`; Mac yanıt vermezse ya da bu isteği tanımıyorsa `nil`.
    func restartSession(_ session: UUID) async -> Bool? {
        guard supportsRestart else { return nil }
        return await ask(\.restartRequests, session, .restartSession(session: session))
    }

    @discardableResult
    func closeSession(_ session: UUID) -> Bool {
        send(.closeSession(session: session))
    }
}

/// Bu Mac'in bağlandığı başka Mac'ler. Eşleştirmeler (adres ve anahtar) yalnızca bu kullanıcının okuyabildiği bir
/// dosyada durur; Kokpit'in durum dosyasına yazılmaz.
@MainActor
@Observable
final class RemoteMacs {
    struct Saved: Codable, Equatable, Sendable {
        var host: String
        var port: UInt16
        var token: String
        var name: String
    }

    private(set) var connections: [RemoteMacConnection] = []
    /// Tailscale ağındaki, henüz eşleşmemiş Mac'ler.
    private(set) var nearby: [RemotePeer] = []
    private(set) var isEnabled = false
    private(set) var failure: String?
    @ObservationIgnored private let store: WorkspaceStore
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private let peers: @Sendable () async -> [RemotePeer]

    init(store: WorkspaceStore, workspace: URL,
         peers: @escaping @Sendable () async -> [RemotePeer] = { await RemoteNetwork.macPeers() }) {
        self.store = store
        fileURL = workspace.deletingLastPathComponent().appending(path: "remote-macs")
        self.peers = peers
    }

    static func load(from url: URL) -> [Saved] {
        guard let data = PrivateFile.read(url), let saved = try? JSONDecoder().decode([Saved].self, from: data) else { return [] }
        return saved.filter { RemotePairing.isTailnetIPv4($0.host) && RemotePairing.validToken($0.token) && $0.port > 0 }
    }

    /// Tercihe göre bağlantıları açar ya da kapatır.
    func apply() {
        let enabled = store.preferences.remoteMacs
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            connections = Self.load(from: fileURL).map(makeConnection)
            connections.forEach { $0.connect() }
            let center = NSWorkspace.shared.notificationCenter
            observers = [center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.connections.forEach { $0.reconnectIfNeeded() } }
            }]
        } else {
            observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
            observers = []
            connections.forEach { $0.stop() }
            connections = []
            nearby = []
        }
    }

    func connection(for host: String) -> RemoteMacConnection? {
        connections.first { $0.host == host }
    }

    /// Mac'in görünen adı; bağlantı yoksa eşleştirirken kaydedilen ad.
    func name(of host: String) -> String {
        connection(for: host)?.name ?? host
    }

    func refreshNearby() async {
        guard isEnabled else { return }
        let found = await peers()
        let paired = Set(connections.map(\.host))
        nearby = found.filter { !paired.contains($0.host) }
    }

    /// Mac'ten eşleştirme ister; Mac'te onaylanırsa kaydedilir ve bağlanılır.
    func requestPairing(with peer: RemotePeer, onAsking: @escaping @MainActor () -> Void) async -> PairingRequester.Outcome {
        let requester = PairingRequester()
        let outcome = await requester.request(host: peer.host, device: Host.current().localizedName ?? "Mac", proxy: nil, onAsking: onAsking)
        guard case .approved(let pairing) = outcome else { return outcome }
        let saved = Saved(host: pairing.host, port: pairing.port, token: pairing.token, name: peer.name)
        var all = Self.load(from: fileURL).filter { $0.host != saved.host }
        all.append(saved)
        guard write(all) else { return .declined(String(localized: "Eşleştirme kaydedilemedi. Dosya izinlerini kontrol et.")) }
        connection(for: saved.host)?.stop()
        connections.removeAll { $0.host == saved.host }
        adopt(saved)
        nearby.removeAll { $0.host == saved.host }
        return outcome
    }

    /// Eşleştirmeyi siler; o Mac'ten eklenen projeler kenar çubuğundan çıkar.
    func remove(host: String) {
        guard write(Self.load(from: fileURL).filter { $0.host != host }) else { return }
        connection(for: host)?.stop()
        connections.removeAll { $0.host == host }
        store.removeRemoteProjects(host: host)
    }

    private func write(_ saved: [Saved]) -> Bool {
        guard let data = try? JSONEncoder().encode(saved) else { return false }
        do {
            try PrivateFile.write(data, to: fileURL)
            failure = nil
            return true
        } catch {
            failure = String(localized: "Eşleştirmeler kaydedilemedi: \(error.localizedDescription)")
            return false
        }
    }

    /// Mac'i listeye ekler ve bağlanır.
    @discardableResult
    func adopt(_ saved: Saved) -> RemoteMacConnection {
        let connection = makeConnection(saved)
        connections.append(connection)
        connection.connect()
        return connection
    }

    private func makeConnection(_ saved: Saved) -> RemoteMacConnection {
        let connection = RemoteMacConnection(pairing: saved)
        connection.onSnapshot = { [weak store] snapshot in
            store?.refreshRemoteProjects(host: saved.host, projects: snapshot.projects)
        }
        connection.onOpened = { [weak store] project, session in
            store?.remoteSessionSelection[RemoteProjectLink.id(host: saved.host, projectID: project)] = session
        }
        return connection
    }

    /// ⌘T ve ⌥⌘T: ekranda uzak proje varsa sekme o Mac'te, yoksa seçili yerel projede açılır.
    func openSession(_ kind: Session.Kind) {
        guard let link = store.selectedRemote else {
            store.addSession(kind)
            return
        }
        if connection(for: link.host)?.newSession(in: link.projectID, kind: kind.rawValue) != true { NSSound.beep() }
    }

    // MARK: Eve dönüş

    /// "Eve dön"ünce yeniden başlayacak sekmelerden hâlâ çalışanı var mı; Mac çalışan Claude'u yeniden başlatmaz.
    func isBusyAtHome(_ link: RemoteProjectLink) -> Bool {
        sessionsToRestart(link).contains { $0.status == .working }
    }

    private func sessionsToRestart(_ link: RemoteProjectLink) -> [RemoteSession] {
        let continued = Set(store.continuedConversations(link.id))
        let sessions = connection(for: link.host)?.snapshot.projects.first { $0.id == link.projectID }?.sessions ?? []
        return sessions.filter { $0.isClaude && $0.isRunning && $0.conversationID.map(continued.contains) == true }
    }

    /// Bu Mac'te sürdürülen konuşmaları o Mac'e geri verir: önce oradaki Claude sekmeleri yeniden başlar, sonra buradakiler
    /// kapanır. Oradaki sekme yeniden başlatılamadıysa buradaki açık kalır ve nedeni söylenir.
    func returnHome(_ linkID: RemoteProjectLink.ID) async {
        guard let link = store.remoteProjects.first(where: { $0.id == linkID }), let connection = connection(for: link.host), connection.isConnected else { return }
        var kept: Set<String> = []
        for session in sessionsToRestart(link) {
            if await connection.restartSession(session.id) != true, let conversation = session.conversationID { kept.insert(conversation) }
        }
        store.returnToRemote(linkID, keeping: kept)
        guard !kept.isEmpty else { return }
        store.errorMessage = connection.supportsRestart
            ? String(localized: "\(connection.name) üzerindeki Claude yeniden başlatılamadı; hâlâ çalışıyor olabilir. Buradaki sekmesi açık bırakıldı: oradaki Claude bitince yeniden “Eve dön”.")
            : String(localized: "\(connection.name) üzerindeki Kokpit, Claude'u uzaktan yeniden başlatamıyor. Buradaki sekmeler açık bırakıldı: o Mac'te Kokpit'i güncelleyip yeniden “Eve dön”.")
    }
}
