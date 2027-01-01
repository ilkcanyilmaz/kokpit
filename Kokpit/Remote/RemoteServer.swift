import Foundation
import Network
import OSLog

/// Telefondaki Kokpit'in bağlandığı sunucu: durumu yayınlar, terminal çıktısını akıtır, gelen komutları depoya uygular.
@MainActor
@Observable
final class RemoteServer {
    /// Bir telefonun izlediği konuşma: hangi kayıttan, nereye kadar gönderildi.
    private struct Follow {
        /// Aynı sekme yeniden izlenmeye başlanırsa süren eski okumanın sonucu yenisine karışmasın diye.
        let id = UUID()
        var file: URL?
        var offset = 0
        /// Kaydın olmadığı telefona bildirildi; yinelenmez.
        var saidMissing = false
        var isReading = false
    }

    private final class Client {
        let socket: RemoteSocket
        var isAuthenticated = false
        var rejected = false
        var device = ""
        /// Telefonun dili; Mac'in ona yazdığı metinler bu dildedir.
        var language = AppLanguage.turkish
        var subscriptions: Set<UUID> = []
        /// Bu telefonun daralttığı sekmeler ve istediği boyut; `order` büyük olan istek daha yenidir.
        var fits: [UUID: (fit: TerminalFit, order: Int)] = [:]
        /// Bağlantı yavaş olduğu için çıktısı atlanan sekmeler; birikenler gidince ekranları baştan kurulur.
        var stale: Set<UUID> = []
        /// Konuşması canlı izlenen sekmeler.
        var follows: [UUID: Follow] = [:]
        init(socket: RemoteSocket) { self.socket = socket }
    }

    @ObservationIgnored private let store: WorkspaceStore
    @ObservationIgnored private let usage: UsageMonitor
    @ObservationIgnored private let token: String
    /// "Hep uyanık" ayarı; `nil` ise telefona uyku denetimi sunulmaz.
    @ObservationIgnored private let sleepLock: SleepLock?
    /// Mac'i uyutan işlem; testlerde sahtesi verilir.
    @ObservationIgnored private let sleeper: @MainActor () -> Void
    /// Uyku isteği alındı, yanıt telefona gidiyor; ikinci istek yok sayılır.
    @ObservationIgnored private var isGoingToSleep = false
    /// Yanıt gönderildikten sonra uyumadan önce beklenen süre: ileti ağda yolda kalmasın.
    static let sleepDelay = Duration.seconds(1)
    @ObservationIgnored private var listeners: [String: NWListener] = [:]
    /// Dinleyicisi bekleyen adresler: adres o an Mac'te yoksa (Tailscale kapanıp açılıyor) sistem dinleyiciyi kapatmaz,
    /// bekletir; adres dönse de telefon bağlanamayabilir.
    @ObservationIgnored private var stalled: Set<String> = []
    @ObservationIgnored private var clients: [ObjectIdentifier: Client] = [:]
    /// Bağlantısı yeni kopan telefonlar: çoğu birkaç saniyede geri döner, terminal o arada Mac boyutuna açılıp kapanmasın.
    @ObservationIgnored private var departed: [Client] = []
    @ObservationIgnored private var fitOrder = 0
    @ObservationIgnored private var activity: (any NSObjectProtocol)?
    @ObservationIgnored private let macName = Host.current().localizedName ?? "Mac"
    /// Mac'in Tailscale adı; değişince bağlı telefonlara yeni durum gider.
    var tailnetName: String?
    /// Ağdaki diğer Mac'ler; testlerde sahtesi verilir.
    @ObservationIgnored var peers: @Sendable () async -> [RemotePeer] = { await RemoteNetwork.macPeers() }
    static let departureGrace = Duration.seconds(8)
    /// Bir telefona gönderilmeyi bekleyen bayt bunu aşarsa terminal çıktısı atlanır.
    static let backlogLimit = 768 * 1024
    @ObservationIgnored private var buffers: [UUID: ReplayBuffer] = [:]
    @ObservationIgnored private var lastSnapshot: RemoteSnapshot?
    @ObservationIgnored private var isStopped = false
    @ObservationIgnored private var followLoop: Task<Void, Never>?
    /// Bekleyen sekmelerin ekranından okunan sorular.
    @ObservationIgnored private var prompts: [UUID: RemotePrompt] = [:]
    /// Ekranında giriş satırı yerine soru olan sekmeler; istem gönderilemez.
    @ObservationIgnored private var asking: Set<UUID> = []
    @ObservationIgnored private var promptRefresh: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "app.kokpit", category: "remote")
    private(set) var clientCount = 0
    /// Bağlı telefon sayısı değişince, telefona ilk yanıt gitmeden önce çağrılır.
    @ObservationIgnored var onClientsChanged: ((Int) -> Void)?

    init(store: WorkspaceStore, usage: UsageMonitor, token: String, sleepLock: SleepLock? = nil,
         sleeper: @escaping @MainActor () -> Void = { SleepLock.sleepNow() }) {
        self.store = store
        self.usage = usage
        self.token = token
        self.sleepLock = sleepLock
        self.sleeper = sleeper
    }

    func listen(host: String, port: UInt16) throws {
        guard !isStopped, host == "127.0.0.1" || RemoteNetwork.isTailscale(host),
              port > 0, let endpointPort = NWEndpoint.Port(rawValue: port) else { throw URLError(.badURL) }
        let parameters = RemoteSocket.parameters(token: token)
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: endpointPort)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self, weak listener] connection in
            MainActor.assumeIsolated {
                guard let self, !self.isStopped, let listener, self.listeners[host] === listener,
                      case .hostPort(.ipv4(let peer), _) = connection.endpoint,
                      host == "127.0.0.1" ? peer == .loopback : RemoteNetwork.isTailscale(peer.rawValue.map { String($0) }.joined(separator: "."))
                else { connection.cancel(); return }
                self.accept(connection)
            }
        }
        let log = log
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            MainActor.assumeIsolated {
                guard let self, let listener, self.listeners[host] === listener else { return }
                // Listeden düşen ya da bekleyen adres bir sonraki denetimde yeniden dinlenir.
                switch state {
                case .ready:
                    self.stalled.remove(host)
                case .waiting(let error):
                    log.error("Dinleyici bekliyor: \(error.localizedDescription, privacy: .public)")
                    self.stalled.insert(host)
                case .failed(let error):
                    log.error("Dinleyici kapandı: \(error.localizedDescription, privacy: .public)")
                    listener.cancel()
                    self.listeners[host] = nil
                default:
                    break
                }
            }
        }
        listener.start(queue: .main)
        listeners[host]?.cancel()
        listeners[host] = listener
        stalled.remove(host)
    }

    func isListening(on host: String) -> Bool { listeners[host] != nil && !stalled.contains(host) }

    /// Artık bu Mac'in olmayan adresi bırakır.
    func stopListening(on host: String) {
        listeners.removeValue(forKey: host)?.cancel()
    }

    func stop() {
        isStopped = true
        promptRefresh?.cancel()
        buffers = [:]
        prompts = [:]
        asking = []
        lastSnapshot = nil
        followLoop?.cancel()
        listeners.values.forEach { $0.cancel() }
        listeners = [:]
        let all = Array(clients.values) + departed
        clients = [:]
        departed = []
        all.forEach { release($0) }
        all.forEach { $0.socket.close() }
        updateCount()
    }

    // MARK: Bağlantılar

    private func accept(_ connection: NWConnection) {
        let socket = RemoteSocket(connection: connection)
        let client = Client(socket: socket)
        let key = ObjectIdentifier(client)
        clients[key] = client
        socket.onMessage = { [weak self, weak client] data in
            guard let self, let client else { return }
            self.handle(data, from: client)
        }
        socket.onClose = { [weak self, weak client] _ in
            guard let self, let client else { return }
            self.clients[key] = nil
            self.updateCount()
            self.depart(client)
        }
        socket.onDrain = { [weak self, weak client] in
            guard let self, let client else { return }
            let sessions = client.stale
            client.stale = []
            for session in sessions where client.subscriptions.contains(session) { self.sendReplay(of: session, to: client) }
        }
        socket.start()
        // Anahtarını göndermeyen bağlantı açık tutulmaz.
        Task { [weak self, weak client] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, let client, !client.isAuthenticated else { return }
            client.socket.close()
            self.clients[key] = nil
        }
    }

    private func release(_ client: Client) {
        let sessions = client.fits.keys
        client.fits = [:]
        client.follows = [:]
        for session in sessions { applyFit(to: session) }
    }

    /// Kopan telefon kısa süre içinde dönmezse daralttığı sekmeler Mac boyutuna açılır.
    private func depart(_ client: Client) {
        client.follows = [:]
        guard !client.fits.isEmpty else { return }
        departed.append(client)
        Task { [weak self] in
            try? await Task.sleep(for: Self.departureGrace)
            guard let self, let index = self.departed.firstIndex(where: { $0 === client }) else { return }
            self.departed.remove(at: index)
            self.release(client)
        }
    }

    /// Sekmeyi izleyen telefonlardan en son isteyenin boyutu geçerlidir. Ölü bir bağlantının geç kapanması, aynı
    /// telefonun yeni bağlantısıyla istediği boyutu silmez.
    private func applyFit(to session: UUID) {
        let newest = (Array(clients.values) + departed).compactMap { client in client.fits[session].map { (request: $0, device: client.device) } }
            .max { $0.request.order < $1.request.order }
        store.setRemoteFit(newest?.request.fit, for: session, viewer: newest?.device)
        // Gizli pencerede SwiftUI yerleşimi bekletebilir; telefon o sırada eski boyutu görürdü.
        DispatchQueue.main.async {
            guard let window = TerminalPane.views[session]?.window, !window.occlusionState.contains(.visible) else { return }
            window.contentView?.layoutSubtreeIfNeeded()
        }
    }

    /// Telefon sekmeden çıktı ya da Mac boyutunu istedi; yeni kopmuş eski bağlantılarının isteği de düşer.
    private func dropFit(_ session: UUID, of client: Client) {
        client.fits[session] = nil
        for old in departed where old.device == client.device { old.fits[session] = nil }
        applyFit(to: session)
    }

    private func sendReplay(of session: UUID, to client: Client) {
        let size = TerminalPane.sizes[session]
        send(.output(session: session, data: replay(of: session), reset: true, cols: size?.cols ?? 0, rows: size?.rows ?? 0), to: client)
        // Saklanan çıktı tam ekran programın ekranını taşımayabilir; program ekranı baştan çizer, izleyici boş ekran görmez.
        // Düz kabukta gerek yok: satırlar zaten saklanan çıktıda. Claude sekmesi her durumda yeniden çizilir; satır içi
        // görünümü de saklanan çıktının ortasından başlayınca yarım kalabilir.
        let isClaude = store.project(containing: session)?.sessions.first { $0.id == session }?.kind == .claude
        guard isClaude || buffers[session]?.isAlternateScreen == true else { return }
        TerminalPane.views[session]?.repaintForViewer { TerminalPane.sizes[session] }
    }

    private func updateCount() {
        let count = clients.values.filter(\.isAuthenticated).count
        if count != clientCount {
            clientCount = count
            onClientsChanged?(count)
        }
        // Telefon bağlıyken Mac boşta uyumaz ve sistem arka plandaki Kokpit'i yavaşlatmaz (App Nap): yoksa çıktı takılır.
        if count > 0, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Telefon Kokpit'e bağlı")
        } else if count == 0, let current = activity {
            ProcessInfo.processInfo.endActivity(current)
            activity = nil
        }
    }

    private func send(_ message: ServerMessage, to client: Client) {
        if let data = RemoteCoding.encode(message) { client.socket.send(data) }
    }

    private func notify(_ client: Client, _ text: LocalizedStringResource) {
        send(.notice(text: String(text, in: client.language)), to: client)
    }

    private func handle(_ data: Data, from client: Client) {
        guard !isStopped, clients[ObjectIdentifier(client)] === client, !client.rejected else { return }
        guard client.isAuthenticated || data.count <= 4096,
              let message = RemoteCoding.decode(ClientMessage.self, from: data) else {
            client.rejected = true
            clients[ObjectIdentifier(client)] = nil
            updateCount()
            release(client)
            client.socket.close()
            return
        }
        guard client.isAuthenticated else {
            if case .hello(_, _, _, let language) = message { client.language = AppLanguage(phone: language) }
            guard case .hello(let candidate, let device, let version, _) = message, RemoteToken.matches(candidate, token) else {
                client.rejected = true
                send(.denied(reason: String("Eşleştirme anahtarı geçersiz. Mac'teki Kokpit'ten yeniden eşleştir.", in: client.language)), to: client)
                Task { [weak client] in
                    try? await Task.sleep(for: .seconds(1))
                    client?.socket.close()
                }
                return
            }
            guard RemoteProtocol.acceptedVersions.contains(version) else {
                client.rejected = true
                send(.denied(reason: String("Sürümler uyuşmuyor: Mac \(RemoteProtocol.version), telefon \(version). İkisini de güncelle.", in: client.language)), to: client)
                return
            }
            client.isAuthenticated = true
            client.device = device
            updateCount()
            readPrompts()
            let snapshot = snapshot(in: client.language)
            send(.welcome(version: RemoteProtocol.version, macName: snapshot.macName, features: RemoteProtocol.macFeatures), to: client)
            send(.snapshot(snapshot), to: client)
            return
        }
        apply(message, from: client)
    }

    // MARK: Komutlar

    private func apply(_ message: ClientMessage, from client: Client) {
        switch message {
        case .hello:
            break
        case .subscribe(let session):
            client.subscriptions.insert(session)
            client.stale.remove(session)
            sendReplay(of: session, to: client)
        case .unsubscribe(let session):
            client.subscriptions.remove(session)
            client.stale.remove(session)
            dropFit(session, of: client)
        case .fit(let session, let cols, let rows):
            if let fit = TerminalFit(cols: cols, rows: rows), store.project(containing: session) != nil {
                fitOrder += 1
                client.fits[session] = (fit, fitOrder)
                applyFit(to: session)
            } else {
                dropFit(session, of: client)
            }
        case .input(let session, let data):
            guard store.isRunning(session), !data.isEmpty else { return }
            TerminalPane.views[session]?.send(data: ArraySlice([UInt8](data)))
        case .prompt(let session, let text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\u{1B}", with: "")
            guard store.isRunning(session), !trimmed.isEmpty, let view = TerminalPane.views[session] else { return }
            // Claude kapalıysa sekmede kabuk vardır: istem komut olarak çalışırdı. Açılış onayındaysa Return onu onaylardı.
            guard store.canPrompt(session) else {
                notify(client, "Claude bu sekmede hazır değil; istem gönderilmedi. Terminalden duruma bak.")
                return
            }
            // Ekranda numaralı bir soru varken gönderilen istemin Return'ü seçili yanıtı (çoğunlukla "Evet") onaylardı.
            if store.isAsking(session) {
                notify(client, "Claude bir soruya yanıt bekliyor; istem gönderilmedi. Önce soruyu yanıtla.")
                return
            }
            // Yapıştırma kipinde yazılır (satır sonları gönderme sayılmaz), Return ayrı gelir.
            view.send(txt: "\u{1B}[200~" + trimmed + "\u{1B}[201~")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self, weak client, weak view] in
                guard let self, !self.isStopped, let client, self.clients[ObjectIdentifier(client)] === client,
                      let view, TerminalPane.views[session] === view, self.store.canPrompt(session), !self.store.isAsking(session) else { return }
                view.send(txt: "\r")
            }
        case .answer(let session, let allow):
            store.answer(session, allow: allow)
        case .setModel(let session, let model):
            if store.canSendCommand(to: session) { store.setModel(model, for: session) } else { notify(client, "Claude çalışırken model değiştirilemez.") }
        case .setEffort(let session, let effort):
            if store.canSendCommand(to: session) { store.setEffort(effort, for: session) } else { notify(client, "Claude çalışırken efor değiştirilemez.") }
        case .selectSession(let session):
            if let project = store.project(containing: session) { store.selectSession(session, in: project.id) }
        case .newSession(let project, let kind):
            guard let kind = Session.Kind(rawValue: kind) else { return }
            store.addSession(kind, to: project)
        case .closeSession(let session):
            store.closeSession(session)
        case .transcript(let session):
            let file = store.transcriptFile(for: session), language = client.language
            // Kayıt büyük olabilir; ana iş parçacığının dışında okunur.
            Task { [weak self, weak client] in
                let result = await Task.detached { TranscriptText.$phoneLanguage.withValue(language) { file.flatMap { TranscriptText.render(file: $0) } } }.value
                guard let self, let client else { return }
                self.send(.transcript(session: session, text: result?.text, truncated: result?.truncated ?? false), to: client)
            }
        case .follow(let session, let on):
            guard on else {
                client.follows[session] = nil
                return
            }
            client.follows[session] = Follow()
            refreshFollow(session, of: client)
            startFollowLoop()
        case .setKeepAwake(let on):
            guard let sleepLock else {
                notify(client, "Bu Mac uyku ayarını telefondan değiştirmeye izin vermiyor.")
                return
            }
            Task { [weak self, weak client] in
                // Telefondan istenince Mac'te parola penceresi açılmaz; parolasız izin yoksa telefona bildirilir.
                guard let failure = await sleepLock.set(on, allowsPrompt: false), let self, let client,
                      !self.isStopped, self.clients[ObjectIdentifier(client)] === client else { return }
                self.notify(client, failure)
            }
        case .sleepNow:
            goToSleep(for: client)
        case .attach(let id, let session, let name, let data):
            attach(data, name: name, to: session ?? store.activeSession?.id, request: id, from: client)
        case .changes(let projectID, let sessionID):
            guard let directory = directory(of: projectID, session: sessionID) else {
                send(.changes(project: projectID, session: sessionID, result: RemoteChanges()), to: client)
                return
            }
            Task { [weak self, weak client] in
                let result = await GitService.changes(in: directory)
                guard let self, let client, !self.isStopped, self.clients[ObjectIdentifier(client)] === client else { return }
                self.send(.changes(project: projectID, session: sessionID, result: Self.remote(result)), to: client)
            }
        case .fileDiff(let projectID, let sessionID, let path):
            let directory = directory(of: projectID, session: sessionID)
            Task { [weak self, weak client] in
                // Yalnızca o an değişmiş görünen dosya: istek başka bir dosyanın içeriğini okutamaz. Yanıt her durumda gider;
                // gitmeseydi izleyen Mac önceki dosyanın diff'iyle beklerdi.
                var lines: [DiffLine]?
                if let directory, let file = await GitService.changes(in: directory).files.first(where: { $0.path == path }) {
                    lines = await GitService.diff(of: file, in: directory)
                }
                guard let self, let client, !self.isStopped, self.clients[ObjectIdentifier(client)] === client else { return }
                let (kept, truncated) = Self.limit(lines ?? [])
                self.send(.fileDiff(project: projectID, session: sessionID, path: path, lines: kept, truncated: truncated, available: lines != nil), to: client)
            }
        case .restartSession(let sessionID):
            let session = store.project(containing: sessionID)?.sessions.first { $0.id == sessionID }
            let accepted = session?.kind == .claude && store.isRunning(sessionID) && store.status(of: sessionID) != .working
            if accepted { store.restart(sessionID) }
            send(.restarted(session: sessionID, accepted: accepted), to: client)
        case .setAccount(let project, let account, let tabs):
            setAccount(account, for: project, tabs: tabs, from: client)
        case .cancelAccountSwitch(let session):
            store.cancelPendingSwitch(session)
        case .listMacs:
            Task { [weak self, weak client, peers] in
                let macs = await peers()
                guard let self, let client, !self.isStopped, self.clients[ObjectIdentifier(client)] === client else { return }
                self.send(.macs(macs), to: client)
            }
        }
    }

    // MARK: Hesap

    /// Mac'teki hesap menüsünün telefondaki karşılığı. Mac'te soru açılmaz: açık sekmelere ne olacağı telefonda seçilmiştir.
    private func setAccount(_ accountID: UUID, for projectID: UUID, tabs: RemoteAccountMove, from client: Client) {
        guard let project = store.projects.first(where: { $0.id == projectID }), store.accounts.contains(where: { $0.id == accountID }) else {
            notify(client, "Proje ya da hesap Mac'te artık yok; hesap değiştirilmedi.")
            return
        }
        // Zaten bu hesaptaki sekmenin başka hesaba sıradaki geçişi yeni seçimle çelişir.
        for session in project.sessions where store.pendingSwitches[session.id] != nil && store.account(session.accountID).id == accountID {
            store.cancelPendingSwitch(session.id)
        }
        guard tabs != .newTabsOnly else {
            store.setAccount(accountID, for: projectID)
            return
        }
        store.moveProject(projectID, to: accountID, fresh: tabs == .fresh, home: store.switchHome)
        // Nedeni Mac'in ekranında yazar; telefondaki kullanıcı onu göremez.
        let failed = store.sessionsToMove(in: projectID, to: accountID).filter { store.pendingSwitches[$0.id] != accountID }
        if !failed.isEmpty {
            notify(client, "Bazı sekmeler yeni hesaba geçirilemedi ve eski hesapta kaldı. Nedeni Mac'in ekranında yazıyor.")
        }
    }

    // MARK: Değişiklikler

    /// İstenen projenin ya da sekmenin (ayrı çalışma kopyası olabilir) klasörü; proje bilinmiyorsa `nil`.
    private func directory(of projectID: UUID, session sessionID: UUID?) -> String? {
        guard let project = store.projects.first(where: { $0.id == projectID }) else { return nil }
        if let sessionID, let session = project.sessions.first(where: { $0.id == sessionID }) {
            return store.gitDirectory(of: session, in: project)
        }
        return project.path
    }

    /// Listenin sınırı: `node_modules` gibi izlenmeyen bir klasör on binlerce dosya getirebilir; soketin sınırını aşan ileti
    /// bağlantıyı düşürürdü.
    static let changeCountLimit = 2000
    static let changeByteLimit = 2 * 1024 * 1024

    static func remote(_ set: ChangeSet) -> RemoteChanges {
        var files: [RemoteChange] = []
        var bytes = 0
        for file in set.files.prefix(changeCountLimit) {
            bytes += file.path.utf8.count + (file.oldPath?.utf8.count ?? 0) + 80
            guard bytes <= changeByteLimit else { break }
            files.append(RemoteChange(path: file.path, status: file.status, oldPath: file.oldPath, added: file.added, removed: file.removed))
        }
        return RemoteChanges(isRepository: set.isRepository, branch: set.branch, files: files,
                             total: files.count < set.files.count ? set.files.count : nil)
    }

    /// Diff iletisi soketin sınırına sığsın diye kısaltılır: satır ve toplam boyut sınırı.
    static let diffByteLimit = 2 * 1024 * 1024

    static func limit(_ lines: [DiffLine]) -> ([RemoteDiffLine], Bool) {
        var result: [RemoteDiffLine] = []
        var bytes = 0
        for line in lines {
            let text = line.text.count > 4000 ? String(line.text.prefix(4000)) + "…" : line.text
            bytes += text.utf8.count + 24
            guard bytes <= diffByteLimit else { return (result, true) }
            let kind: RemoteDiffLine.Kind = switch line.kind {
            case .header: .header
            case .hunk: .hunk
            case .added: .added
            case .removed: .removed
            case .context: .context
            }
            result.append(RemoteDiffLine(kind: kind, text: text))
        }
        return (result, false)
    }

    // MARK: Paylaşılan dosyalar

    /// Telefondan paylaşılan dosyayı kaydeder ve yolunu sekmenin istem satırına yazar, terminale bırakılmış gibi.
    /// İstem gönderilmez; sekme Mac'te öne getirilir.
    private func attach(_ data: Data, name: String, to session: UUID?, request: UUID, from client: Client) {
        guard let session, store.isRunning(session), let view = TerminalPane.views[session] else {
            send(.attached(id: request, error: String("Görselin gideceği sekme Mac'te açık değil.", in: client.language)), to: client)
            return
        }
        guard let file = RemoteAttachment.save(data, name: name, in: KokpitTerminalView.dropDirectory),
              let text = KokpitTerminalView.dropText(for: [file]) else {
            send(.attached(id: request, error: String("Görsel Mac'e kaydedilemedi.", in: client.language)), to: client)
            return
        }
        view.pasteText(text)
        if let project = store.project(containing: session) { store.selectSession(session, in: project.id) }
        send(.attached(id: request, error: nil), to: client)
    }

    // MARK: Uyku

    /// Önce bütün telefonlara Mac'in uyuyacağı bildirilir; gönderim bitip kısa bir süre geçince Mac uyutulur.
    /// Hemen uyunsaydı yanıt ağa çıkmadan bağlantı donar, telefon ne olduğunu bilemezdi.
    private func goToSleep(for client: Client) {
        if sleepLock?.isOn == true {
            notify(client, "Hep uyanık açıkken Mac uyumaz. Önce bu ayarı kapat.")
            return
        }
        guard !isGoingToSleep else { return }
        isGoingToSleep = true
        let phones = clients.values.filter(\.isAuthenticated)
        for phone in phones { send(.sleeping, to: phone) }
        Task { [weak self] in
            let deadline = ContinuousClock.now + .seconds(3)
            while phones.contains(where: { $0.socket.pendingBytes > 0 }), ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
            try? await Task.sleep(for: Self.sleepDelay)
            guard let self else { return }
            self.isGoingToSleep = false
            guard !self.isStopped else { return }
            self.log.info("Telefonun isteğiyle Mac uyutuluyor")
            self.sleeper()
        }
    }

    // MARK: Konuşma

    /// İzlenen kayıtlar saniyede bir yoklanır; izleyen kalmayınca döngü biter.
    private func startFollowLoop() {
        guard followLoop == nil else { return }
        followLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                let followers = self.clients.values.filter { $0.isAuthenticated && !$0.follows.isEmpty }
                guard !followers.isEmpty else {
                    self.followLoop = nil
                    return
                }
                for client in followers { for session in client.follows.keys { self.refreshFollow(session, of: client) } }
            }
        }
    }

    /// Kayıt değiştiyse (yeni konuşma) baştan, değilse yalnızca eklenen satırları gönderir. Okuma ana iş parçacığının dışındadır.
    private func refreshFollow(_ session: UUID, of client: Client) {
        guard var follow = client.follows[session], !follow.isReading else { return }
        let file = store.transcriptFile(for: session)
        let restarts = follow.file == nil || follow.file != file
        let offset = follow.offset, id = follow.id, language = client.language
        follow.isReading = true
        client.follows[session] = follow
        Task { [weak self, weak client] in
            let tail = await Task.detached { () -> TranscriptText.Tail? in
                guard let file else { return nil }
                return TranscriptText.$phoneLanguage.withValue(language) {
                    restarts ? TranscriptText.tail(file: file) : TranscriptText.appended(file: file, from: offset)
                }
            }.value
            guard let self, let client, var follow = client.follows[session], follow.id == id else { return }
            follow.isReading = false
            if let tail {
                follow.file = file
                follow.offset = tail.offset
                follow.saidMissing = false
                if restarts || !tail.items.isEmpty {
                    self.send(.chat(session: session, items: tail.items, reset: restarts, truncated: tail.truncated, available: true), to: client)
                }
            } else {
                // Kayıt yok ya da küçüldü: bir sonraki yoklamada baştan okunur.
                follow.file = nil
                follow.offset = 0
                if !follow.saidMissing {
                    follow.saidMissing = true
                    self.send(.chat(session: session, items: [], reset: true, truncated: false, available: false), to: client)
                }
            }
            client.follows[session] = follow
        }
    }

    // MARK: Terminal çıktısı

    func output(_ sessionID: UUID, _ data: Data) {
        guard !isStopped else { return }
        buffers[sessionID, default: ReplayBuffer()].append(data)
        let size = TerminalPane.sizes[sessionID]
        let message = ServerMessage.output(session: sessionID, data: data, reset: false, cols: size?.cols ?? 0, rows: size?.rows ?? 0)
        for client in clients.values where client.isAuthenticated && client.subscriptions.contains(sessionID) {
            // Yavaş bağlantıda çıktı birikirse telefon dakikalarca geriden gelir ve donmuş görünür. Biriken kısım
            // atlanır; gönderim boşalınca ekran saklanan son çıktıdan kurulur.
            if client.stale.contains(sessionID) { continue }
            if client.socket.pendingBytes > Self.backlogLimit {
                client.stale.insert(sessionID)
            } else {
                send(message, to: client)
            }
        }
        // Beklerken ekran değiştiyse (soru çizildi, seçenek değişti) soru yeniden okunur.
        // Boştayken de okunur: önerilen istem turun bitiminden biraz sonra çizilir.
        if clientCount > 0, promptRefresh == nil, store.status(of: sessionID) != .working,
           store.project(containing: sessionID)?.sessions.first(where: { $0.id == sessionID })?.kind == .claude {
            promptRefresh = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                self?.promptRefresh = nil
                self?.publish()
            }
        }
    }

    /// Bekleyen sekmelerin sorularını ekrandan okur; beklemeyenlerinki atılır.
    private func readPrompts() {
        var fresh: [UUID: RemotePrompt] = [:]
        for project in store.projects {
            for session in project.sessions where session.kind == .claude {
                fresh[session.id] = PromptReader.current(for: session.id, in: store)
            }
        }
        prompts = fresh
        asking = Set(fresh.filter { !$0.value.options.isEmpty && store.isAsking($0.key) }.keys)
    }

    /// Sekme kapandı: saklanan çıktısı bırakılır.
    func forget(_ sessionID: UUID) {
        buffers[sessionID] = nil
        for client in Array(clients.values) + departed {
            client.subscriptions.remove(sessionID)
            client.stale.remove(sessionID)
            client.follows[sessionID] = nil
            client.fits[sessionID] = nil
        }
        store.setRemoteFit(nil, for: sessionID)
    }

    /// Sekme (yeniden) başladı: saklanan çıktı atılır, izleyen telefonların ekranı temizlenir.
    func reset(_ sessionID: UUID) {
        buffers[sessionID] = ReplayBuffer()
        for client in clients.values where client.isAuthenticated && client.subscriptions.contains(sessionID) {
            send(.output(session: sessionID, data: Data(), reset: true, cols: 0, rows: 0), to: client)
        }
    }

    /// Çıktı yakalanmaya başladı: saklanan çıktı sekmenin o anki ekranıyla başlar.
    func seed(_ sessionID: UUID, with data: Data) {
        var buffer = ReplayBuffer()
        buffer.append(data)
        buffers[sessionID] = buffer
    }

    /// Telefona gönderilecek ekran.
    func replay(of sessionID: UUID) -> Data { buffers[sessionID]?.replay ?? Data() }

    /// Çıktı yakalama durdu: eskiyen ekranlar bırakılır.
    func dropBuffers() { buffers = [:] }

    // MARK: Durum

    /// `language`: limit adlarının dili; telefon arayüzünün diliyle aynıdır.
    func snapshot(in language: AppLanguage = .turkish, now: Date = Date()) -> RemoteSnapshot {
        let accounts = store.accounts.map { account in
            RemoteAccount(id: account.id, name: account.name, tint: account.tint.rawValue, limits: (usage.limits[account.id]?.named ?? []).compactMap { item in
                guard let window = item.window, window.isCurrent(at: now) else { return nil }
                return RemoteLimit(label: item.name.label(in: language), percent: window.percent, resetsAt: window.resetsAt)
            }, limitsFetchedAt: usage.limits[account.id]?.fetchedAt)
        }
        let projects = store.projects.map { project in
            RemoteProject(id: project.id, name: project.name, path: project.path, accountID: store.account(for: project).id,
                          selectedSessionID: project.selectedSessionID, sessions: project.sessions.map { session in
                let stats = usage.sessions[session.id], choice = store.choices[session.id]
                var remote = RemoteSession(id: session.id, kind: session.kind.rawValue, title: store.title(for: session))
                switch store.status(of: session.id) {
                case .idle: remote.status = .idle
                case .working: remote.status = .working
                case .done: remote.status = .done
                case .waiting(let text):
                    remote.status = .waiting
                    remote.waitingText = text
                    remote.prompt = prompts[session.id]
                    remote.blocksPrompt = asking.contains(session.id) ? true : nil
                }
                remote.accountID = store.account(session.accountID).id
                remote.pendingAccountID = store.pendingSwitches[session.id]
                remote.model = choice?.model ?? stats?.model
                remote.effort = choice?.effort ?? stats?.effort
                remote.suggestion = store.suggestions[session.id]
                remote.isRunning = store.isRunning(session.id)
                remote.acceptsCommands = store.canSendCommand(to: session.id)
                if session.kind == .claude, session.worktreePath == nil { remote.conversationID = store.conversationID(of: session) }
                return remote
            })
        }
        return RemoteSnapshot(macName: macName, tailnetName: tailnetName, power: sleepLock.map { RemotePower(keepAwake: $0.isOn, isChanging: $0.isChanging) },
                              projects: projects, accounts: accounts,
                              selectedProjectID: store.selectedProject?.id, models: ClaudeOption.models, modelVersions: ClaudeOption.versions, efforts: ClaudeOption.efforts)
    }

    /// Depo ya da limitler değişince yeni durumu bağlı telefonlara gönderir.
    func observe() {
        guard !isStopped else { return }
        withObservationTracking {
            _ = snapshot()
        } onChange: { [weak self] in
            Task { @MainActor in
                // Art arda gelen değişiklikler tek gönderimde toplanır.
                try? await Task.sleep(for: .milliseconds(150))
                self?.publish()
                self?.observe()
            }
        }
    }

    func publish() {
        guard !isStopped else { return }
        if clientCount > 0 { readPrompts() }
        // Değişiklik tek dilde aranır; diller arasında yalnızca limit adları farklıdır.
        let snapshot = snapshot()
        guard snapshot != lastSnapshot else { return }
        lastSnapshot = snapshot
        for (language, clients) in Dictionary(grouping: clients.values.filter(\.isAuthenticated), by: \.language) {
            let message = ServerMessage.snapshot(language == .turkish ? snapshot : self.snapshot(in: language))
            for client in clients { send(message, to: client) }
        }
    }
}
