import Foundation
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

        @MainActor final class Box { var answered = false }
        let outside = Box()
        let probe = Task { @MainActor in
            _ = await connection.diff(of: "../gizli.txt", in: projectID, session: nil)
            outside.answered = true
        }
        let diff = try #require(await connection.diff(of: "a.txt", in: projectID, session: nil))
        #expect(diff.lines.contains(RemoteDiffLine(kind: .added, text: "+iki")) || diff.lines.contains { $0.kind == .added && $0.text.hasSuffix("iki") })
        #expect(!diff.truncated)
        // Değişmemiş ya da depo dışındaki dosya için yanıt gelmez.
        #expect(!outside.answered)
        connection.stop()
        await probe.value
        #expect(await connection.changes(in: projectID, session: nil) == nil)
    }

    @Test func uzunDiffKisaltilir() {
        let lines = (0..<20_000).map { DiffLine(id: $0, kind: .added, text: String(repeating: "x", count: 200)) }
        let (kept, truncated) = RemoteServer.limit(lines)
        #expect(truncated && kept.count < lines.count)
        #expect(kept.reduce(0) { $0 + $1.text.utf8.count } <= RemoteServer.diffByteLimit)
    }

    /// Bağlantı yokken bu Mac'teki kopyada devam edilir; eve dönünce yerel sekmeler kapanır.
    @Test func baglantiYokkenBuMacteDevamEdilir() throws {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "ws-\(UUID().uuidString).json"))
        var api = RemoteProjectLink(host: "100.64.0.7", projectID: UUID(), name: "api", path: folder.path(percentEncoded: false))
        store.toggleRemoteProject(api)
        let conversation = UUID().uuidString.lowercased()
        // O Mac'te açık Claude sekmelerinin konuşmaları hatırlanır; kabuk sekmeleri ve kapalılar alınmaz.
        var claude = RemoteSession(id: UUID(), kind: "claude", title: "a")
        claude.isRunning = true
        claude.conversationID = conversation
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

        let report = SyncthingStatus.Report(folders: ["Projeler"], incoming: 0, outgoing: 3, peerConnected: true, errors: 0)
        #expect(!report.isUpToDate && report.summary == "Syncthing: 3 öğe gidecek")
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
