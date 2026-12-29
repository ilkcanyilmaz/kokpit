import Foundation
import Network
import Observation
import UIKit

/// Eşleştirilen bütün Mac'ler. Her Mac'in kendi bağlantısı vardır ve hepsi aynı anda bağlı kalır: ekranda biri
/// gösterilir, paylaşım menüsü hepsinin sekmelerini önerir.
@MainActor
@Observable
final class MacFleet {
    /// Uygulamanın içindeki Tailscale; bütün Mac'lere giden bağlantılar onu paylaşır.
    let tailnet = Tailnet()
    /// Aynı Wi-Fi'de kendini duyuran Mac'ler; eşleştirme ekranı açıkken aranır.
    let localMacs = LocalMacBrowser()
    private(set) var clients: [RemoteClient] = []
    /// Ekranda gösterilen Mac'in adresi; uygulama yeniden açılınca hatırlanır.
    var selectedHost: String? = UserDefaults.standard.string(forKey: MacFleet.selectedKey) {
        didSet { UserDefaults.standard.set(selectedHost, forKey: Self.selectedKey) }
    }
    private static let selectedKey = "selectedMac"
    /// Mac'in ekleyemediği, hedefi seçilmeyi bekleyen görseller.
    private(set) var rejected: [ShareBox.Pending] = []
    @ObservationIgnored private var donated = ShareBox.loadDonated() {
        didSet { if donated != oldValue { ShareBox.saveDonated(donated) } }
    }
    @ObservationIgnored private var isSendingPending = false

    var selected: RemoteClient? {
        clients.first { $0.pairing?.host == selectedHost } ?? clients.first
    }

    var isDemo: Bool { clients.contains(where: \.isDemo) }

    init() {
        tailnet.onRunning = { [weak self] in self?.clients.forEach { $0.tailnetCameUp() } }
    }

    func restore() {
        if DemoServer.isRequested {
            startDemo()
            return
        }
        tailnet.startIfEnabled()
        let known = Set(clients.compactMap { $0.pairing?.host })
        for pairing in PairingStore.loadAll() where !known.contains(pairing.host) {
            let client = makeClient()
            clients.append(client)
            client.restore(pairing)
        }
        publish()
    }

    /// Yeni Mac ekler; aynı adresteki Mac yeniden eşleştirilirse eski bağlantı yenisiyle değişir.
    func pair(_ pairing: RemotePairing) -> Bool {
        if let demo = clients.first(where: \.isDemo) { remove(demo) }
        if let existing = clients.first(where: { $0.pairing?.host == pairing.host }) {
            existing.unpair()
            clients.removeAll { $0 === existing }
        }
        let client = makeClient()
        guard client.pair(pairing) else { return false }
        clients.append(client)
        selectedHost = pairing.host
        publish()
        return true
    }

    func contains(_ pairing: RemotePairing) -> Bool {
        clients.contains { $0.pairing == pairing }
    }

    /// Ağda görülen ama henüz eşleşmemiş Mac'ler: gömülü Tailscale'in listesi, aynı Wi-Fi'dekiler ve bağlı Mac'lerin bildirdikleri.
    var nearbyMacs: [RemotePeer] {
        let paired = Set(clients.compactMap { $0.pairing?.host })
        var seen = Set<String>()
        return (tailnet.peers + clients.flatMap(\.nearby) + localMacs.macs).filter { !paired.contains($0.host) && seen.insert($0.host).inserted }
    }

    /// Mac'ten QR kodsuz eşleştirme ister; Mac'te onaylanırsa Mac eklenir. `host` Mac'in Tailscale adresidir.
    func requestPairing(host: String, onAsking: @escaping @MainActor () -> Void) async -> PairingRequester.Outcome {
        clients.forEach { $0.refreshNearby() }
        var proxy: ProxyConfiguration?
        if tailnet.isEnabled {
            guard tailnet.isRunning, let found = await tailnet.proxy() else {
                return .unreachable(String(localized: "Uygulamadaki Tailscale henüz ağa bağlı değil."))
            }
            proxy = found
        }
        let requester = PairingRequester()
        let outcome = await requester.request(host: host, device: UIDevice.current.name, proxy: proxy, onAsking: onAsking)
        if case .approved(let pairing) = outcome {
            if contains(pairing) { return outcome }
            guard pair(pairing) else { return .declined(String(localized: "Eşleştirme Anahtar Zinciri’ne kaydedilemedi.")) }
        }
        return outcome
    }

    func remove(_ client: RemoteClient) {
        let host = client.pairing?.host
        client.unpair()
        guard client.pairing == nil else { return }
        clients.removeAll { $0 === client }
        if let host {
            ShareSuggestions.remove(donated.removeValue(forKey: host) ?? [])
            ShareBox.removePending(host: host)
            rejected.removeAll { $0.host == host }
        }
        if selectedHost == host { selectedHost = clients.first?.pairing?.host }
        publish()
    }

    func select(_ client: RemoteClient) {
        selectedHost = client.pairing?.host
    }

    /// Eşleşmemiş telefonda demoyu açar: kurgusal bir Mac bağlıymış gibi davranır.
    func startDemo() {
        guard clients.isEmpty else { return }
        let client = makeClient()
        client.startDemo()
        clients = [client]
    }

    /// Gömülü Tailscale açılıp kapandı: bütün bağlantılar yeni yoldan baştan kurulur.
    func setEmbeddedTailnet(_ enabled: Bool) {
        tailnet.setEnabled(enabled)
        clients.forEach { $0.connect() }
    }

    func becameActive() {
        clients.forEach { $0.becameActive() }
        sendPending()
    }

    func wentToBackground() {
        tailnet.noteBackground()
    }

    private func makeClient() -> RemoteClient {
        let client = RemoteClient(tailnet: tailnet)
        client.onSnapshot = { [weak self, weak client] _ in
            guard let self, let client else { return }
            self.publish()
            self.donate(for: client)
        }
        client.onConnected = { [weak self] in self?.sendPending() }
        // Telefondan istem gönderilen sekme paylaşım önerilerinde öne gelsin diye yeniden bildirilir.
        client.onPrompt = { [weak client] session in
            guard let client, !client.isDemo, let host = client.pairing?.host,
                  let project = client.snapshot.projects.first(where: { $0.sessions.contains { $0.id == session } }),
                  let entry = project.sessions.first(where: { $0.id == session }), entry.isClaude else { return }
            ShareSuggestions.donate(host: host, macName: client.snapshot.macName.isEmpty ? host : client.snapshot.macName,
                                    project: project.name, title: entry.title, session: session)
        }
        return client
    }

    // MARK: Paylaşım eklentisi

    /// Eklentinin göstereceği Mac'ler ve sekmeleri ortak klasöre yazılır.
    private func publish() {
        guard !isDemo else { return }
        let known = Dictionary(ShareBox.loadMacs().map { ($0.host, $0.tailnetName) }, uniquingKeysWith: { first, _ in first })
        let macs = clients.compactMap { client -> ShareBox.Mac? in
            guard let host = client.pairing?.host else { return nil }
            let targets = client.snapshot.projects.flatMap { project in
                project.sessions.filter(\.isRunning).map {
                    ShareBox.Target(session: $0.id, project: project.name, title: $0.title, isClaude: $0.isClaude, isWorking: $0.status == .working)
                }
            }
            // Bağlı olmayan Mac'in durumu boştur; bilinen ad silinmez.
            let tailnetName = client.snapshot.tailnetName ?? known[host] ?? nil
            return ShareBox.Mac(host: host, name: client.snapshot.macName.isEmpty ? host : client.snapshot.macName, targets: targets,
                                tailnetName: tailnetName)
        }
        ShareBox.saveMacs(macs)
    }

    /// Açık Claude sekmeleri paylaşım menüsünde önerilsin diye bildirilir; kapananlar öneriden kalkar.
    private func donate(for client: RemoteClient) {
        guard !client.isDemo, let host = client.pairing?.host else { return }
        let macName = client.snapshot.macName.isEmpty ? host : client.snapshot.macName
        let sessions = client.snapshot.projects.flatMap { project in
            project.sessions.filter { $0.isRunning && $0.isClaude }.map { (project: project.name, session: $0) }
        }
        let current = Set(sessions.map { ShareBox.conversationID(host: host, session: $0.session.id) })
        let previous = donated[host] ?? []
        ShareSuggestions.remove(previous.subtracting(current))
        for entry in sessions where !previous.contains(ShareBox.conversationID(host: host, session: entry.session.id)) {
            ShareSuggestions.donate(host: host, macName: macName, project: entry.project, title: entry.session.title, session: entry.session.id)
        }
        donated[host] = current
    }

    /// Eklentinin Mac'e ulaşamadığı paylaşımlar, ilgili Mac'e bağlanılınca sırayla gönderilir. Mac ekleyemezse (sekme
    /// kapanmış) görsel sırada kalır; başka bir sekmeye kendiliğinden yazılmaz, hedefi ekranda seçilir.
    func sendPending() {
        guard !isSendingPending else { return }
        isSendingPending = true
        Task {
            defer { isSendingPending = false }
            for item in ShareBox.pending() { await deliver(item, to: item.session) }
        }
    }

    /// Eklenemeyen görseli seçilen sekmeye gönderir.
    func resend(_ item: ShareBox.Pending, to session: UUID) {
        guard !isSendingPending else { return }
        isSendingPending = true
        Task {
            defer { isSendingPending = false }
            await deliver(item, to: session)
        }
    }

    func discard(_ item: ShareBox.Pending) {
        ShareBox.remove(item)
        rejected.removeAll { $0.id == item.id }
    }

    private func deliver(_ item: ShareBox.Pending, to session: UUID?) async {
        guard let client = clients.first(where: { $0.pairing?.host == item.host && $0.phase == .connected }) else { return }
        guard let data = ShareBox.data(of: item) else {
            discard(item)
            return
        }
        switch await client.attach(data, name: item.name, to: session) {
        case .unreachable:
            break
        case .sent:
            discard(item)
        case .rejected(let reason):
            // Yanıt beklenirken eşleştirme kaldırılmış olabilir; silinen görsel yeniden listelenmez.
            guard clients.contains(where: { $0 === client }), !rejected.contains(where: { $0.id == item.id }) else { return }
            rejected.append(item)
            client.notice = String(localized: "Bekleyen görsel eklenemedi: \(reason) Listenin başından başka bir sekme seçebilirsin.")
        }
    }
}
