import AppKit
import Foundation
import Network
import SwiftTerm
import SwiftUI
import Testing
@testable import Kokpit

/// Başka Mac'teki Kokpit'e bağlanmak: proje bağlantıları, seçim ve gerçek sunucuyla uçtan uca bağlantı.
@MainActor
struct RemoteMacTests {
    /// İzleme çubuğu izleyeni adıyla söyler; telefon da olabilir başka bir Mac de. İzleme bitince ad da silinir.
    @Test func izlemeCubuguIzleyeninAdiniSoyler() throws {
        #expect(RemoteFitFrame.watchText(viewer: "Dizüstü", fitsViewer: true) == "Dizüstü bu sekmeyi izliyor; terminal onun boyutunda.")
        #expect(RemoteFitFrame.watchText(viewer: "", fitsViewer: false) == "Bu sekme başka bir cihazdan izleniyor; terminal bu Mac'in boyutunda.")
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json"))
        let session = UUID()
        store.setRemoteFit(try #require(TerminalFit(cols: 80, rows: 24)), for: session, viewer: " Dizüstü ")
        #expect(store.remoteViewers[session] == "Dizüstü")
        store.setRemoteFit(nil, for: session, viewer: "Dizüstü")
        #expect(store.remoteViewers[session] == nil)
    }

    /// Başka bir Mac tam ekranda izlerken terminal o boyuta büyür; bu Mac'in penceresi küçük diye kırpılmaz.
    @Test func izleyeninBoyutuPencereyeSigdirilmaz() throws {
        let fit = try #require(TerminalFit(cols: 200, rows: 60))
        let size = try #require(RemoteFitFrame.terminalSize(fit: fit, cell: CGSize(width: 7, height: 15)))
        #expect(size.width >= 200 * 7 && size.height >= 60 * 15)
        #expect(RemoteFitFrame.terminalSize(fit: nil, cell: CGSize(width: 7, height: 15)) == nil)
    }

    /// Terminal bu Mac'in penceresinden uzunsa üstü kırpılır; alttaki istem görünür kalır.
    @Test func tasanTerminalinAltiGorunur() {
        let limit = CGSize(width: 800, height: 500)
        #expect(RemoteFitFrame.alignment(size: CGSize(width: 1400, height: 900), limit: limit) == .bottomLeading)
        #expect(RemoteFitFrame.alignment(size: CGSize(width: 400, height: 300), limit: limit) == .topLeading)
        #expect(RemoteFitFrame.alignment(size: nil, limit: limit) == .topLeading)
    }

    /// Bağlanamayınca sistemin hata kodu ("POSIXErrorCode 61") değil, ne yapılacağı yazar.
    @MainActor @Test func baglanamayincaNedeniniSoyler() {
        let refused = RemoteMacConnection.text(for: .failed(.posix(.ECONNREFUSED)), mac: "Ev")
        #expect(refused.contains("Kokpit bağlantıyı kabul etmiyor") && !refused.contains("61"))
        #expect(RemoteMacConnection.text(for: .failed(.posix(.EHOSTUNREACH)), mac: "Ev").contains("Tailscale açık mı"))
        #expect(RemoteMacConnection.text(for: nil, mac: "Ev").hasPrefix("Ev yanıt vermedi"))
        #expect(RemoteMacConnection.text(for: .dropped, mac: "Ev") == "Bağlantı kesildi")
    }

    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "uzakmac-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func link(_ host: String = "100.64.0.7", name: String = "api") -> RemoteProjectLink {
        RemoteProjectLink(host: host, projectID: UUID(), name: name, path: "/Users/x/Projects/\(name)")
    }

    @Test func uzakProjeEklenirSecilirVeKaldirilir() throws {
        let store = WorkspaceStore(fileURL: folder.appending(path: "workspace.json"))
        #expect(Preferences().remoteMacs == false)
        let local = store.addProject(at: folder)
        let api = link()
        store.toggleRemoteProject(api)
        #expect(store.remoteProjects == [api])
        // Eklenen proje seçilir; yerel proje görünümü arkada kalır.
        #expect(store.selectedRemote == api && store.coversProject && !store.showsOverview)
        store.showsOverview = true
        #expect(store.selectedRemoteID == nil && store.coversProject)
        store.selectedRemoteID = api.id
        #expect(!store.showsOverview)
        store.selectProject(local)
        #expect(store.selectedRemoteID == nil && !store.coversProject)

        // Mac'te yeniden adlandırılan proje yeni adını alır; durum dosyasında saklanır.
        store.refreshRemoteProjects(host: api.host, projects: [RemoteProject(id: api.projectID, name: "api-yeni", path: "/yeni")])
        let reloaded = WorkspaceStore(fileURL: folder.appending(path: "workspace.json"))
        #expect(reloaded.remoteProjects.map(\.name) == ["api-yeni"])
        #expect(reloaded.remoteProjects.first?.path == "/yeni")

        // Eşleştirmesi kaldırılan Mac'in projeleri çıkar, diğerleri kalır.
        let other = link("100.64.0.8", name: "web")
        store.toggleRemoteProject(other)
        store.removeRemoteProjects(host: api.host)
        #expect(store.remoteProjects.map(\.host) == ["100.64.0.8"])
        store.toggleRemoteProject(other)
        #expect(store.remoteProjects.isEmpty && store.selectedRemoteID == nil)
    }

    @Test func eskiDurumDosyasiUzakProjesizAcilir() throws {
        let data = Data(#"{"projects":[],"accounts":[],"prompts":[],"preferences":{}}"#.utf8)
        let state = try JSONDecoder().decode(WorkspaceState.self, from: data)
        #expect(state.remoteProjects.isEmpty)
        #expect(state.preferences.remoteMacs == false)
    }

    /// Eşleştirme dosyası yalnızca sahibinin okuyabildiği dosyadan okunur; geçersiz kayıtlar atılır.
    @Test func eslestirmeDosyasiDenetlenir() throws {
        let file = folder.appending(path: "remote-macs")
        let token = RemoteToken.generate()
        let saved = [RemoteMacs.Saved(host: "100.64.0.7", port: 47615, token: token, name: "Ev"),
                     RemoteMacs.Saved(host: "192.168.1.5", port: 47615, token: token, name: "Yerel ağ"),
                     RemoteMacs.Saved(host: "100.64.0.9", port: 47615, token: "kisa", name: "Bozuk")]
        try PrivateFile.write(try JSONEncoder().encode(saved), to: file)
        #expect(RemoteMacs.load(from: file).map(\.name) == ["Ev"])
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        #expect(RemoteMacs.load(from: file).isEmpty)
    }

    /// Gerçek sunucuya bağlanır: proje listesi gelir, sekme açılır ve kapanır; yanlış anahtar reddedilir.
    @Test func uzakMacinSekmeleriYonetilir() async throws {
        let store = WorkspaceStore(fileURL: folder.appending(path: "workspace.json"))
        let projectID = store.addProject(at: folder)
        let token = RemoteToken.generate()
        let server = RemoteServer(store: store, usage: UsageMonitor(), token: token)
        let port = try freeLoopbackPort()
        try server.listen(host: "127.0.0.1", port: port)
        server.observe()
        defer { server.stop() }
        try await Task.sleep(for: .milliseconds(200))

        let connection = RemoteMacConnection(pairing: .init(host: "127.0.0.1", port: port, token: token, name: "Ev"))
        defer { connection.stop() }
        connection.connect()
        for _ in 0..<100 where !connection.isConnected { try await Task.sleep(for: .milliseconds(30)) }
        #expect(connection.isConnected)
        #expect(connection.snapshot.projects.map(\.id) == [projectID])

        #expect(connection.newSession(in: projectID, kind: "shell"))
        for _ in 0..<100 where store.projects.first?.sessions.isEmpty != false { try await Task.sleep(for: .milliseconds(30)) }
        let session = try #require(store.projects.first?.sessions.first)
        #expect(session.kind == .shell)
        for _ in 0..<100 where connection.snapshot.projects.first?.sessions.isEmpty != false { try await Task.sleep(for: .milliseconds(30)) }
        #expect(connection.snapshot.projects.first?.sessions.map(\.id) == [session.id])
        // Kabuk sekmesinin konuşması yoktur; Claude sekmesininki başka Mac'te sürdürülebilsin diye gönderilir.
        #expect(connection.snapshot.projects.first?.sessions.first?.conversationID == nil)
        let claude = try #require(store.addSession(.claude, to: projectID))
        for _ in 0..<100 where connection.snapshot.projects.first?.sessions.count != 2 { try await Task.sleep(for: .milliseconds(30)) }
        #expect(connection.snapshot.session(claude)?.conversationID == claude.uuidString.lowercased())
        store.closeSession(claude)

        #expect(connection.closeSession(session.id))
        for _ in 0..<100 where store.projects.first?.sessions.isEmpty == false { try await Task.sleep(for: .milliseconds(30)) }
        #expect(store.projects.first?.sessions.isEmpty == true)

        let intruder = RemoteMacConnection(pairing: .init(host: "127.0.0.1", port: port, token: RemoteToken.generate(), name: "Ev"))
        defer { intruder.stop() }
        intruder.connect()
        for _ in 0..<100 { if case .connecting = intruder.phase { try await Task.sleep(for: .milliseconds(30)) } else { break } }
        #expect(!intruder.isConnected)
        #expect(intruder.snapshot.projects.isEmpty)
    }

    /// Değişiklikler o Mac'te hesaplanır; diff yalnızca değişmiş görünen dosya için verilir.
    @Test func uzakDegisikliklerOkunur() async throws {
        func git(_ arguments: String...) throws {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/git")
            process.arguments = ["-C", folder.path(percentEncoded: false)] + arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
        }
        try git("init", "-q", "-b", "main")
        try "bir\n".write(to: folder.appending(path: "a.txt"), atomically: true, encoding: .utf8)
        try git("add", "a.txt")
        try git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "ilk")
        try "bir\niki\n".write(to: folder.appending(path: "a.txt"), atomically: true, encoding: .utf8)

        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "ws-\(UUID().uuidString).json"))
        let projectID = store.addProject(at: folder)
        let token = RemoteToken.generate()
        let server = RemoteServer(store: store, usage: UsageMonitor(), token: token)
        let port = try freeLoopbackPort()
        try server.listen(host: "127.0.0.1", port: port)
        defer { server.stop() }
        try await Task.sleep(for: .milliseconds(200))
        let connection = RemoteMacConnection(pairing: .init(host: "127.0.0.1", port: port, token: token, name: "Ev"))
        connection.connect()
        for _ in 0..<100 where !connection.isConnected { try await Task.sleep(for: .milliseconds(30)) }

        let changes = try #require(await connection.changes(in: projectID, session: nil))
        #expect(changes.isRepository && changes.branch == "main")
        #expect(changes.files.map(\.path) == ["a.txt"])
        #expect(changes.files.first?.added == 1)

        let diff = try #require(await connection.diff(of: "a.txt", in: projectID, session: nil))
        #expect(diff.lines.contains(RemoteDiffLine(kind: .added, text: "+iki")) || diff.lines.contains { $0.kind == .added && $0.text.hasSuffix("iki") })
        #expect(!diff.truncated && diff.available)
        // Değişmemiş ya da depo dışındaki dosyanın içeriği verilmez; izleyen Mac beklemesin diye bu söylenir.
        for path in ["../gizli.txt", "yok.txt"] {
            let refused = try #require(await connection.diff(of: path, in: projectID, session: nil))
            #expect(refused.lines.isEmpty && !refused.available, "\(path)")
        }
        connection.stop()
        #expect(await connection.changes(in: projectID, session: nil) == nil)
    }

    @Test func uzunDiffKisaltilir() {
        let lines = (0..<20_000).map { DiffLine(id: $0, kind: .added, text: String(repeating: "x", count: 200)) }
        let (kept, truncated) = RemoteServer.limit(lines)
        #expect(truncated && kept.count < lines.count)
        #expect(kept.reduce(0) { $0 + $1.text.utf8.count } <= RemoteServer.diffByteLimit)
    }

    /// Konuşma kayıtları test klasöründe duran bir hesap; kullanıcının kendi `~/.claude`'una bakılmaz.
    private func storeWithAccount() throws -> (store: WorkspaceStore, record: (String) throws -> Void) {
        let store = WorkspaceStore(fileURL: folder.appending(path: "ws-\(UUID().uuidString).json"))
        let config = folder.appending(path: "hesap")
        store.addAccount(name: "Test", configDir: config.path(percentEncoded: false), tint: .blue)
        let account = try #require(store.accounts.last)
        let path = folder.path(percentEncoded: false)
        store.setAccount(account.id, for: store.addProject(at: folder))
        #expect(store.account(forPath: path).id == account.id)
        return (store, { id in
            let records = HistoryReader.directory(projectPath: path, configDir: account.configDir, home: .homeDirectory)
            try FileManager.default.createDirectory(at: records, withIntermediateDirectories: true)
            try Data("{}\n".utf8).write(to: records.appending(path: "\(id).jsonl"))
        })
    }

    private func claude(_ conversation: String?, _ status: RemoteSession.Status = .idle) -> RemoteSession {
        var session = RemoteSession(id: UUID(), kind: "claude", title: "a")
        session.isRunning = true
        session.conversationID = conversation
        session.status = status
        return session
    }

    /// Bağlantı yokken bu Mac'teki kopyada devam edilir; eve dönünce bunun için açılan yerel sekmeler kapanır.
    @Test func baglantiYokkenBuMacteDevamEdilir() throws {
        let (store, record) = try storeWithAccount()
        var api = RemoteProjectLink(host: "100.64.0.7", projectID: UUID(), name: "api", path: folder.path(percentEncoded: false))
        store.toggleRemoteProject(api)
        let conversation = UUID().uuidString.lowercased()
        try record(conversation)
        // O Mac'te açık Claude sekmelerinin konuşmaları hatırlanır; kabuk sekmeleri ve kapalılar alınmaz.
        let claude = claude(conversation)
        var shell = RemoteSession(id: UUID(), kind: "shell", title: "b")
        shell.isRunning = true
        store.refreshRemoteProjects(host: api.host, projects: [RemoteProject(id: api.projectID, name: "api", path: api.path, sessions: [claude, shell])])
        #expect(store.remoteProjects.first?.conversations == [conversation])

        let localID = try #require(store.continueLocally(api.id))
        #expect(store.selectedProject?.id == localID && store.selectedRemoteID == nil)
        let local = try #require(store.projects.first { $0.id == localID })
        #expect(local.path == api.path)
        #expect(local.sessions.map { store.conversationID(of: $0) } == [conversation])
        #expect(store.remoteProjects.first?.localProjectID == localID)

        #expect(store.returnToRemote(api.id) == [conversation])
        #expect(store.projects.first { $0.id == localID }?.sessions.isEmpty == true)
        #expect(store.remoteProjects.first?.localProjectID == nil)
        #expect(store.selectedRemoteID == api.id)

        // Klasör bu Mac'te yoksa devam edilmez.
        api = RemoteProjectLink(host: "100.64.0.8", projectID: UUID(), name: "yok", path: "/yok-\(UUID().uuidString)")
        store.toggleRemoteProject(api)
        #expect(store.continueLocally(api.id) == nil)
    }

    /// "Eve dön" yalnızca uzak proje için açılan sekmeleri kapatır; kullanıcının o projede önceden açtıkları çalışmayı sürdürür.
    @Test func eveDonmekKullanicininSekmeleriniKapatmaz() throws {
        let (store, record) = try storeWithAccount()
        let project = try #require(store.projects.first)
        let own = try #require(store.addSession(.shell, to: project.id))
        let ownClaude = try #require(store.addSession(.claude, to: project.id))
        let kept = UUID().uuidString.lowercased(), missing = UUID().uuidString.lowercased()
        try record(kept)
        let api = RemoteProjectLink(host: "100.64.0.7", projectID: UUID(), name: "api", path: project.path)
        store.toggleRemoteProject(api)
        store.refreshRemoteProjects(host: api.host, projects: [RemoteProject(id: api.projectID, name: "api", path: api.path, sessions: [claude(kept), claude(missing)])])
        let link = try #require(store.remoteProjects.first)
        #expect(!store.hasLocalContinuation(link))

        // Kaydı bu Mac'te olmayan konuşma için boş Claude açılmaz.
        #expect(store.resumableConversations(of: link) == [kept])
        store.continueLocally(api.id)
        let opened = try #require(store.projects.first?.sessions.last)
        #expect(store.projects.first?.sessions.map(\.id) == [own, ownClaude, opened.id])
        #expect(store.continuedConversations(api.id) == [kept])
        #expect(try store.hasLocalContinuation(#require(store.remoteProjects.first)))

        // Çalışan Claude sorulmadan sonlandırılmaz.
        #expect(store.returnWarning(api.id) == nil)
        store.apply(HookEvent(sessionID: opened.id, name: .userPromptSubmit))
        #expect(store.returnWarning(api.id)?.contains("çalışıyor") == true)

        #expect(store.returnToRemote(api.id, keeping: [kept]) == [])
        #expect(store.projects.first?.sessions.map(\.id) == [own, ownClaude, opened.id])
        #expect(store.returnToRemote(api.id) == [kept])
        #expect(store.projects.first?.sessions.map(\.id) == [own, ownClaude])
        #expect(store.isRunning(own) && store.isRunning(ownClaude))
        #expect(store.remoteProjects.first?.localProjectID == nil && store.remoteProjects.first?.localSessionIDs == nil)
    }

    /// Hiçbir konuşmanın kaydı yoksa tek bir yeni Claude sekmesi açılır.
    @Test func kaydiOlmayanKonusmalarIcinTekSekmeAcilir() throws {
        let (store, _) = try storeWithAccount()
        let api = RemoteProjectLink(host: "100.64.0.7", projectID: UUID(), name: "api", path: folder.path(percentEncoded: false))
        store.toggleRemoteProject(api)
        store.refreshRemoteProjects(host: api.host, projects: [RemoteProject(id: api.projectID, name: "api", path: api.path,
                                                                             sessions: (0..<3).map { _ in claude(UUID().uuidString.lowercased()) })])
        store.continueLocally(api.id)
        #expect(store.projects.first?.sessions.count == 1)
        #expect(store.projects.first?.sessions.first?.conversationID == nil)
    }

    // MARK: Karşı Mac'in davranışı

    /// Karşıdaki Mac'in yerine geçer: gelen iletileri kaydeder, `answer`'ın verdiği yanıtları gönderir.
    @MainActor private final class StandInMac {
        let port: UInt16
        let token = RemoteToken.generate()
        private(set) var received: [ClientMessage] = []
        var features: [String]? = RemoteProtocol.macFeatures
        var snapshot = RemoteSnapshot(macName: "Ev")
        var answer: (ClientMessage) -> [ServerMessage] = { _ in [] }
        private let listener: NWListener
        private var sockets: [RemoteSocket] = []

        init() throws {
            port = try freeLoopbackPort()
            let parameters = RemoteSocket.parameters(token: token)
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: try #require(NWEndpoint.Port(rawValue: port)))
            listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.start(queue: .main)
        }

        private func accept(_ connection: NWConnection) {
            let socket = RemoteSocket(connection: connection)
            socket.onMessage = { [weak self] data in
                guard let self, let message = RemoteCoding.decode(ClientMessage.self, from: data) else { return }
                received.append(message)
                if case .hello = message {
                    send(.welcome(version: RemoteProtocol.version, macName: "Ev", features: features))
                    send(.snapshot(snapshot))
                } else {
                    answer(message).forEach(send)
                }
            }
            sockets.append(socket)
            socket.start()
        }

        func send(_ message: ServerMessage) {
            guard let data = RemoteCoding.encode(message) else { return }
            sockets.forEach { $0.send(data) }
        }

        func show(_ sessions: [RemoteSession]) {
            snapshot.projects[0].sessions = sessions
            send(.snapshot(snapshot))
        }

        func stop() {
            sockets.forEach { $0.close() }
            listener.cancel()
        }
    }

    /// Bağlı bir Mac, onun tek projesi ve kenar çubuğundaki bağlantısı.
    private struct Setup {
        let store: WorkspaceStore
        let macs: RemoteMacs
        let mac: StandInMac
        let connection: RemoteMacConnection
        let link: RemoteProjectLink

        @MainActor func stop() {
            connection.stop()
            mac.stop()
        }
    }

    private func connect(_ store: WorkspaceStore? = nil, sessions: [RemoteSession] = [], features: [String]? = RemoteProtocol.macFeatures) async throws -> Setup {
        let store = store ?? WorkspaceStore(fileURL: folder.appending(path: "ws-\(UUID().uuidString).json"))
        let mac = try StandInMac()
        mac.features = features
        let project = RemoteProject(id: UUID(), name: "api", path: folder.path(percentEncoded: false), sessions: sessions)
        mac.snapshot.projects = [project]
        try await Task.sleep(for: .milliseconds(150))
        let macs = RemoteMacs(store: store, workspace: folder.appending(path: "workspace.json")) { [] }
        let link = RemoteProjectLink(host: "127.0.0.1", projectID: project.id, name: "api", path: project.path)
        store.toggleRemoteProject(link)
        let connection = macs.adopt(.init(host: link.host, port: mac.port, token: mac.token, name: "Ev"))
        #expect(await eventually { connection.isConnected && connection.snapshot.projects.count == 1 })
        return Setup(store: store, macs: macs, mac: mac, connection: connection, link: link)
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<150 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    /// Eski Kokpit yeni istekleri tanımaz ve alınca bağlantıyı kapatırdı; bildirmediyse hiç gönderilmez.
    @Test func eskiMaceYeniIstekGonderilmez() async throws {
        let conversation = UUID().uuidString.lowercased()
        let (store, record) = try storeWithAccount()
        try record(conversation)
        let old = try await connect(store, sessions: [claude(conversation)], features: nil)
        defer { old.stop() }
        #expect(!old.connection.supportsChanges && !old.connection.supportsRestart)
        #expect(await old.connection.changes(in: old.link.projectID, session: nil) == nil)
        #expect(await old.connection.diff(of: "a", in: old.link.projectID, session: nil) == nil)

        // Oradaki Claude yeniden başlatılamadığı için buradaki sekme açık kalır.
        store.continueLocally(old.link.id)
        await old.macs.returnHome(old.link.id)
        #expect(store.continuedConversations(old.link.id) == [conversation])
        #expect(store.errorMessage?.contains("güncelleyip") == true)
        #expect(!old.mac.received.contains { if case .hello = $0 { false } else { true } }, "\(old.mac.received)")
        #expect(old.connection.isConnected)

        // Yeni alanlar eski iletileri bozmaz.
        #expect(RemoteCoding.decode(ServerMessage.self, from: Data(#"{"welcome":{"version":2,"macName":"Ev"}}"#.utf8)) == .welcome(version: 2, macName: "Ev"))
    }

    /// Oradaki Claude yeniden başlatılmadan buradaki sekme kapanmaz; o Mac reddederse nedeni söylenir.
    @Test func eveDonusUzakSekmeninYanitiniBekler() async throws {
        let conversation = UUID().uuidString.lowercased()
        let (store, record) = try storeWithAccount()
        try record(conversation)
        let home = claude(conversation)
        let setup = try await connect(store, sessions: [home])
        defer { setup.stop() }
        store.continueLocally(setup.link.id)
        #expect(!setup.macs.isBusyAtHome(setup.link))

        var accepts = false, wasOpen = false
        setup.mac.answer = { message in
            guard case .restartSession(let id) = message else { return [] }
            wasOpen = store.continuedConversations(setup.link.id) == [conversation]
            return [.restarted(session: id, accepted: accepts)]
        }
        await setup.macs.returnHome(setup.link.id)
        #expect(wasOpen && store.continuedConversations(setup.link.id) == [conversation])
        #expect(store.errorMessage?.contains("yeniden başlatılamadı") == true)

        store.errorMessage = nil
        accepts = true
        await setup.macs.returnHome(setup.link.id)
        #expect(store.continuedConversations(setup.link.id).isEmpty && store.errorMessage == nil)
        #expect(store.selectedRemoteID == setup.link.id)

        // Orada çalışan Claude varken düğme beklemede kalır.
        store.continueLocally(setup.link.id)
        setup.mac.show([claude(conversation, .working)])
        #expect(await eventually { setup.macs.isBusyAtHome(setup.link) })
    }

    /// Gerçek sunucu çalışan Claude'u yeniden başlatmaz ve bunu söyler.
    @Test func sunucuYenidenBaslatmaSonucunuBildirir() async throws {
        let store = WorkspaceStore(fileURL: folder.appending(path: "workspace.json"))
        let projectID = store.addProject(at: folder)
        let session = try #require(store.addSession(.claude, to: projectID))
        let token = RemoteToken.generate()
        let server = RemoteServer(store: store, usage: UsageMonitor(), token: token)
        let port = try freeLoopbackPort()
        try server.listen(host: "127.0.0.1", port: port)
        defer { server.stop() }
        try await Task.sleep(for: .milliseconds(200))
        let connection = RemoteMacConnection(pairing: .init(host: "127.0.0.1", port: port, token: token, name: "Ev"))
        defer { connection.stop() }
        connection.connect()
        #expect(await eventually { connection.isConnected })
        #expect(connection.supportsChanges && connection.supportsRestart)
        #expect(await connection.restartSession(session) == true)
        store.apply(HookEvent(sessionID: session, name: .userPromptSubmit))
        #expect(await connection.restartSession(session) == false)
        #expect(await connection.restartSession(UUID()) == false)
    }

    /// Bu Mac'ten istenen sekme açılınca ona geçilir; o Mac'te ya da telefonda açılan sekme burada seçimi değiştirmez.
    @Test func yalnizcaBuradanAcilanSekmeyeGecilir() async throws {
        let first = claude(nil)
        let setup = try await connect(sessions: [first])
        defer { setup.stop() }
        setup.store.remoteSessionSelection[setup.link.id] = first.id
        var shell = RemoteSession(id: UUID(), kind: "shell", title: "b")
        shell.isRunning = true
        setup.mac.show([first, shell])
        #expect(await eventually { setup.connection.snapshot.projects.first?.sessions.count == 2 })
        #expect(setup.store.remoteSessionSelection[setup.link.id] == first.id)

        // ⌘T uzak proje açıkken o Mac'te sekme açar, arkadaki yerel projede değil.
        let local = setup.store.addProject(at: folder)
        setup.store.selectedRemoteID = setup.link.id
        setup.macs.openSession(.claude)
        #expect(await eventually { setup.mac.received.contains(.newSession(project: setup.link.projectID, kind: "claude")) })
        #expect(setup.store.projects.first { $0.id == local }?.sessions.isEmpty == true)
        #expect(setup.store.selectedRemoteID == setup.link.id)
        let opened = claude(nil)
        setup.mac.show([first, shell, opened])
        #expect(await eventually { setup.store.remoteSessionSelection[setup.link.id] == opened.id })
        // Sonradan başka yerden açılan aynı türden sekmeye geçilmez.
        setup.mac.show([first, shell, opened, claude(nil)])
        #expect(await eventually { setup.connection.snapshot.projects.first?.sessions.count == 4 })
        #expect(setup.store.remoteSessionSelection[setup.link.id] == opened.id)
    }

    /// Süresi dolan zamanlayıcı yalnızca kendi isteğini bitirir; iki çalışma kopyasındaki aynı yol karışmaz.
    @Test func gecikenYanitBaskaIstegiBitirmez() async throws {
        let setup = try await connect()
        defer { setup.stop() }
        let project = setup.link.projectID
        setup.connection.answerTimeout = .milliseconds(600)
        let changes = RemoteChanges(isRepository: true, branch: "main")
        setup.mac.answer = { if case .changes(let id, let session) = $0 { [.changes(project: id, session: session, result: changes)] } else { [] } }
        #expect(await setup.connection.changes(in: project, session: nil) == changes)
        try await Task.sleep(for: .milliseconds(350))
        // İkinci istek yoldayken ilkinin süresi dolar; yanıt ondan sonra gelir.
        setup.mac.answer = { _ in [] }
        async let second = setup.connection.changes(in: project, session: nil)
        try await Task.sleep(for: .milliseconds(400))
        setup.mac.send(.changes(project: project, session: nil, result: changes))
        #expect(await second == changes)
        // Yanıt hiç gelmezse kendi süresi dolunca biter.
        #expect(await setup.connection.changes(in: project, session: nil) == nil)

        let main = UUID(), worktree = UUID()
        async let fromMain = setup.connection.diff(of: "a.txt", in: project, session: main)
        async let fromWorktree = setup.connection.diff(of: "a.txt", in: project, session: worktree)
        #expect(await eventually { setup.mac.received.filter { if case .fileDiff = $0 { true } else { false } }.count == 2 })
        for session in [worktree, main] {
            let line = RemoteDiffLine(kind: .added, text: session == main ? "ana" : "kopya")
            setup.mac.send(.fileDiff(project: project, session: session, path: "a.txt", lines: [line], truncated: false, available: true))
        }
        #expect(await fromMain?.lines.map(\.text) == ["ana"])
        #expect(await fromWorktree?.lines.map(\.text) == ["kopya"])
    }

    /// Proje değişince önceki projenin görünümü sürmez: kayıtlı sekme seçimi ezilmez, o Mac'teki seçim izlenmez.
    @Test func uzakProjeDegisinceSecimKorunur() async throws {
        let a = [claude(nil), claude(nil)], b = [claude(nil), claude(nil)]
        let setup = try await connect(sessions: a)
        defer { setup.stop() }
        let store = setup.store, macs = setup.macs
        let other = RemoteProject(id: UUID(), name: "web", path: "/yok", selectedSessionID: b[0].id, sessions: b)
        setup.mac.snapshot.projects[0].selectedSessionID = a[1].id
        setup.mac.snapshot.projects.append(other)
        setup.mac.send(.snapshot(setup.mac.snapshot))
        #expect(await eventually { setup.connection.snapshot.projects.count == 2 })
        let web = RemoteProjectLink(host: setup.link.host, projectID: other.id, name: "web", path: other.path)
        store.toggleRemoteProject(web)
        store.remoteSessionSelection[web.id] = b[1].id
        store.selectedRemoteID = setup.link.id

        struct Screen: View {
            let store: WorkspaceStore
            let macs: RemoteMacs
            var body: some View {
                if let link = store.selectedRemote { RemoteProjectView(store: store, macs: macs, link: link) }
            }
        }
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Screen(store: store, macs: macs))
        window.contentView?.layoutSubtreeIfNeeded()
        defer { window.contentView = nil }
        // Görünen sekme sabitlenir; o Mac'te başka sekmeye geçilmesi burada ekranı değiştirmez.
        #expect(await eventually { store.remoteSessionSelection[setup.link.id] == a[1].id })
        setup.mac.snapshot.projects[0].selectedSessionID = a[0].id
        setup.mac.send(.snapshot(setup.mac.snapshot))
        #expect(await eventually { setup.connection.snapshot.projects.first?.selectedSessionID == a[0].id })
        store.selectedRemoteID = web.id
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.remoteSessionSelection[setup.link.id] == a[1].id)
        #expect(store.remoteSessionSelection[web.id] == b[1].id)
    }

    /// Çalışan ya da yanıt bekleyen Claude'un sekmesi sorulmadan kapatılmaz; bitmiş sekmeyle kabuk hemen kapanır.
    @Test func calisanUzakSekmeKapatilirkenSorulur() {
        #expect(RemoteProjectView.closeWarning(for: claude(nil, .working))?.contains("çalışıyor") == true)
        #expect(RemoteProjectView.closeWarning(for: claude(nil, .waiting))?.contains("yanıtını bekliyor") == true)
        #expect(RemoteProjectView.closeWarning(for: claude(nil, .done)) == nil)
        #expect(RemoteProjectView.closeWarning(for: RemoteSession(id: UUID(), kind: "shell", title: "b", status: .working)) == nil)
    }

    /// İzlenmeyen on binlerce dosya ileti sınırını aşıp bağlantıyı koparmaz; liste kısaltılır ve gerçek sayı bildirilir.
    @Test func uzunDosyaListesiKisaltilir() throws {
        func list(_ count: Int, length: Int) -> ChangeSet {
            ChangeSet(isRepository: true, branch: "main", files: (0..<count).map {
                ChangedFile(path: String(repeating: "x", count: length) + "\($0)", status: "??")
            })
        }
        let many = RemoteServer.remote(list(80_000, length: 60))
        #expect(many.files.count == RemoteServer.changeCountLimit && many.total == 80_000)
        let long = RemoteServer.remote(list(1_500, length: 4_000))
        #expect(long.files.count < 1_500 && long.total == 1_500)
        for changes in [many, long] {
            let data = try #require(RemoteCoding.encode(ServerMessage.changes(project: UUID(), session: nil, result: changes)))
            #expect(data.count < 4 * 1024 * 1024)
        }
        #expect(RemoteServer.remote(list(3, length: 5)).total == nil)
    }

    /// Çıktıdaki sorgulara bu Mac'in terminali yanıt göndermez: yanıtlar oradaki istem satırına yazı olarak düşerdi.
    /// Yeniden oynatılan eski çıktıdaki kopyalama da panoyu değiştirmez.
    @Test func yenidenOynatilanCiktiYanitUretmez() async throws {
        let view = RemoteTerminalView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        var sent: [String] = [], copied: [String] = []
        view.onInput = { sent.append(String(decoding: $0, as: UTF8.self)) }
        view.onCopy = { copied.append($0) }
        let queries = "\u{1B}[6n\u{1B}[c\u{1B}[>c\u{1B}]11;?\u{07}"
        let copy = "\u{1B}]52;c;\(Data("eski".utf8).base64EncodedString())\u{07}"
        view.apply(Data((queries + copy).utf8), reset: true)
        view.apply(Data(queries.utf8), reset: false)
        try await Task.sleep(for: .milliseconds(200))
        #expect(sent.isEmpty && copied.isEmpty)
        // Canlı çıktıdaki kopyalama, tuşlar ve fare olayları çalışır.
        view.apply(Data(copy.utf8), reset: false)
        #expect(await eventually { copied == ["eski"] })
        view.send(txt: "ls")
        view.send(source: Terminal(delegate: view), data: Array("\u{1B}[<0;1;1M".utf8)[...])
        #expect(await eventually { sent == ["ls", "\u{1B}[<0;1;1M"] }, "\(sent)")
    }

    @Test func syncthingAyariOkunurVePaylasimBulunur() throws {
        let config = Data("""
        <configuration version="37">
          <folder id="kod" label="Projeler" path="~/Projeler" type="sendreceive"><device id="BEN"></device><device id="EV"></device></folder>
          <folder id="baska" label="Fotoğraflar" path="/Users/x/Foto" type="sendreceive"><device id="BEN"></device></folder>
          <gui enabled="true" tls="false"><address>127.0.0.1:8384</address><apikey>anahtar</apikey></gui>
        </configuration>
        """.utf8)
        let parsed = try #require(SyncthingStatus.parse(config, home: "/Users/x"))
        #expect(parsed.address == "127.0.0.1:8384" && !parsed.tls && parsed.apiKey == "anahtar")
        #expect(parsed.folders.map(\.path) == ["/Users/x/Projeler", "/Users/x/Foto"])
        #expect(parsed.folders.first?.devices == ["BEN", "EV"])
        #expect(SyncthingStatus.parse(Data("<configuration/>".utf8)) == nil)

        // Sembolik bağ üzerinden verilen yol da gerçek paylaşımla eşleşir.
        let real = folder.appending(path: "gercek/proje")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let link = folder.appending(path: "bag")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.appending(path: "gercek"))
        var local = parsed
        local.folders = [.init(id: "k", label: "Gerçek", path: folder.appending(path: "gercek").path(percentEncoded: false), devices: [])]
        #expect(SyncthingStatus.folders(containing: [link.appending(path: "proje").path(percentEncoded: false)], in: local).map(\.id) == ["k"])
        #expect(SyncthingStatus.folders(containing: [folder.appending(path: "gercekdegil").path(percentEncoded: false)], in: local).isEmpty)

        let report = SyncthingStatus.Report(folders: ["Projeler"], incoming: 0, outgoing: 3, disconnected: [], errors: 0)
        #expect(!report.isUpToDate && report.isSyncing && report.summary == "Syncthing: 3 öğe gidecek")
    }

    /// Eşitlenmiş sayılmak için bütün karşı cihazlar bağlı olmalı ve hiçbirinin eksiği kalmamalı.
    @Test func syncthingKarsiCihazlarinEksiginiSorar() async throws {
        let folders = [SyncthingStatus.Folder(id: "kod", label: "Projeler", path: "/x", devices: ["BEN", "EV", "OFIS"])]
        var connected = ["EV": true, "OFIS": true]
        var needs = ["EV": 0, "OFIS": 0]
        var state = "valid"
        var asked: [String] = []
        func report() async -> SyncthingStatus.Report? {
            asked = []
            return await SyncthingStatus.report(on: folders, names: ["EV": "Ev"]) { path in
                asked.append(path)
                let answer: [String: Any]
                switch path {
                case "rest/system/status": answer = ["myID": "BEN"]
                case "rest/system/connections": answer = ["connections": connected.mapValues { ["connected": $0] }]
                case "rest/db/status?folder=kod": answer = ["needTotalItems": 0, "pullErrors": 0]
                // Cihaz verilmezse Syncthing bu Mac'in kendi eksiğini söyler; o hep sıfır.
                case "rest/db/completion?folder=kod": answer = ["needItems": 0]
                case "rest/db/completion?folder=kod&device=EV": answer = ["needItems": needs["EV"]!, "needDeletes": 0, "remoteState": state]
                case "rest/db/completion?folder=kod&device=OFIS": answer = ["needItems": needs["OFIS"]!, "needDeletes": 0, "remoteState": "valid"]
                default: return nil
                }
                return try? JSONSerialization.data(withJSONObject: answer)
            }
        }
        #expect(await report()?.isUpToDate == true)
        #expect(asked.contains("rest/db/completion?folder=kod&device=EV") && !asked.contains { $0.hasSuffix("device=BEN") })

        needs["EV"] = 40
        var current = try #require(await report())
        #expect(current.outgoing == 40 && !current.isUpToDate && current.isSyncing)

        // Bağlı olmayan cihazın eksiği bilinmez: güncel sayılmaz, ama beklemekle de bitmez.
        needs["EV"] = 0
        connected["EV"] = false
        current = try #require(await report())
        #expect(current.disconnected == ["Ev"] && !current.isUpToDate && !current.isSyncing)
        #expect(current.summary.contains("bağlı değil: Ev"))
        connected["EV"] = true
        state = "paused"
        #expect(await report()?.disconnected == ["Ev"])

        // Başka cihazla paylaşılmayan klasör ya da yanıt vermeyen Syncthing: durum bilinmiyor.
        let alone = [SyncthingStatus.Folder(id: "kod", label: "Projeler", path: "/x", devices: ["BEN"])]
        #expect(await SyncthingStatus.report(on: alone, names: [:]) { _ in Data(#"{"myID":"BEN"}"#.utf8) } == nil)
        #expect(await SyncthingStatus.report(on: folders, names: [:]) { _ in nil } == nil)
    }

    @Test func tailscaleAdiOkunurVeDogrulanir() throws {
        let status = Data(#"{"Self":{"DNSName":"Erdi-Mac.tail1234.ts.net.","Online":true}}"#.utf8)
        #expect(RemoteNetwork.tailnetName(status: status) == "erdi-mac.tail1234.ts.net")
        #expect(RemoteNetwork.tailnetName(status: Data(#"{"Self":{"DNSName":""}}"#.utf8)) == nil)
        #expect(RemoteNetwork.tailnetName(status: Data(#"{"Self":{"DNSName":"mac.example.com."}}"#.utf8)) == nil)
        #expect(!RemotePairing.isTailnetName("ts.net"))
        #expect(!RemotePairing.isTailnetName("-mac.tail1.ts.net"))
        #expect(!RemotePairing.isTailnetName("mac evil.tail1.ts.net"))
        #expect(!RemotePairing.isTailnetName("mac.tail1.ts.net/x"))

        let pairing = RemotePairing(host: "100.100.1.2", port: 47615, token: String(repeating: "a", count: 43))
        #expect(pairing.hosts(tailnetName: "mac.tail1.ts.net", prefersName: true) == ["mac.tail1.ts.net", "100.100.1.2"])
        #expect(pairing.hosts(tailnetName: "mac.tail1.ts.net", prefersName: false) == ["100.100.1.2"])
        #expect(pairing.hosts(tailnetName: nil, prefersName: true) == ["100.100.1.2"])
        #expect(pairing.hosts(tailnetName: "mac.example.com", prefersName: true) == ["100.100.1.2"])

        // Eski Mac'in durumunda ad yoktur; yeni telefon bunu okuyabilmeli.
        var snapshot = RemoteSnapshot(macName: "Mac")
        let old = try #require(RemoteCoding.encode(snapshot))
        #expect(RemoteCoding.decode(RemoteSnapshot.self, from: old)?.tailnetName == nil)
        snapshot.tailnetName = "mac.tail1.ts.net"
        let new = try #require(RemoteCoding.encode(snapshot))
        #expect(RemoteCoding.decode(RemoteSnapshot.self, from: new)?.tailnetName == "mac.tail1.ts.net")
    }

    @Test func uzakSekmeyeDosyalarOkunupGonderilir() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kokpit-gonder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "klasor"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = folder.appending(path: "ekran görüntüsü.png")
        try Data([1, 2, 3]).write(to: image)
        let empty = folder.appending(path: "bos.txt")
        try Data().write(to: empty)
        let large = folder.appending(path: "buyuk.mov")
        try Data(count: RemoteProtocol.attachmentLimit + 1).write(to: large)

        let batch = RemoteUpload.read([image, folder.appending(path: "klasor"), empty, large, folder.appending(path: "yok.png")])
        #expect(batch.items == [RemoteUpload.Item(name: "ekran görüntüsü.png", data: Data([1, 2, 3]))])
        #expect(batch.skipped == ["klasor", "bos.txt", "buyuk.mov", "yok.png"])
        #expect(RemoteUpload.skippedText("klasor").contains("5 MB"))
    }
}
