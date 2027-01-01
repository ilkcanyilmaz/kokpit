import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Kokpit

/// 2026-12-16 incelemesinde bulunan hataların testleri.
@Suite("Git: veri kaybı")
struct GitSafetyTests {
    private func makeRepository() async throws -> String {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-guvenlik-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let resolved = root.resolvingSymlinksInPath().path(percentEncoded: false)
        let path = resolved.hasSuffix("/") ? String(resolved.dropLast()) : resolved
        for arguments in [["init", "-b", "main"], ["config", "user.name", "Deneme"], ["config", "user.email", "deneme@example.com"], ["config", "commit.gpgsign", "false"]] {
            #expect(await GitService.run(arguments, in: path).ok)
        }
        try write("bir\n", path, "a.txt")
        try await GitService.commitAll(message: "ilk", in: path)
        return path
    }

    private func write(_ text: String, _ root: String, _ name: String) throws {
        let url = URL(filePath: root).appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func read(_ root: String, _ name: String) -> String? { try? String(contentsOfFile: root + "/" + name, encoding: .utf8) }
    private func git(_ arguments: [String], _ path: String) async -> GitService.Output { await GitService.run(arguments, in: path) }

    @Test func geriAlmaKlasorunYerineGecenDosyayiVeHarfDegisiminiGeriGetirir() async throws {
        let path = try await makeRepository()
        try write("eski\n", path, "Ad.txt")
        try write("ic\n", path, "kutu/ic.txt")
        let before = try #require(await GitService.snapshot(in: path))
        // "Tur": dosyanın yalnızca harfi değişir, klasörün yerine aynı adlı dosya gelir.
        try FileManager.default.moveItem(atPath: path + "/Ad.txt", toPath: path + "/gecici")
        try FileManager.default.moveItem(atPath: path + "/gecici", toPath: path + "/ad.txt")
        try FileManager.default.removeItem(atPath: path + "/kutu")
        try write("dosya\n", path, "kutu")
        let after = try #require(await GitService.snapshot(in: path))
        try await GitService.restore(to: before, from: after, in: path)
        #expect(read(path, "Ad.txt") == "eski\n")
        #expect(read(path, "kutu/ic.txt") == "ic\n")
    }

    @Test func geriAlmaSonradanYokSayilanDosyayaVeIcDepoyaDokunmaz() async throws {
        let path = try await makeRepository()
        try write("ornek\n", path, ".env")
        let before = try #require(await GitService.snapshot(in: path))
        // Dosya .gitignore'a girer ve doldurulur: şu anki içeriği hiçbir anlık görüntüde yoktur.
        try write(".env\n", path, ".gitignore")
        try write("doldurulmus\n", path, ".env")
        // Turda iç içe bir depo oluşur.
        try FileManager.default.createDirectory(atPath: path + "/ic", withIntermediateDirectories: true)
        for arguments in [["init", "-b", "main"], ["config", "user.name", "D"], ["config", "user.email", "d@example.com"], ["config", "commit.gpgsign", "false"]] {
            _ = await git(arguments, path + "/ic")
        }
        try write("is\n", path, "ic/is.txt")
        try await GitService.commitAll(message: "ic", in: path + "/ic")
        let after = try #require(await GitService.snapshot(in: path))
        try await GitService.restore(to: before, from: after, in: path)
        #expect(read(path, ".env") == "doldurulmus\n")
        #expect(read(path, "ic/is.txt") == "is\n")
    }

    @Test func turGoruntusuHassasDosyalariAtlar() async throws {
        let path = try await makeRepository()
        try write("normal", path, "README.md")
        try write("sahte", path, "alt/.ENV.local")
        try write("sahte", path, "tracked.key")
        _ = await git(["add", "--", "tracked.key"], path)
        let tree = try #require(await GitService.snapshot(in: path))
        let files = await git(["ls-tree", "-r", "--name-only", tree], path)
        #expect(files.ok)
        #expect(Set(files.stdout.split(whereSeparator: \.isNewline)) == ["README.md", "a.txt"])
    }

    @Test func cakismaVarkenCommitVeYeniIslemReddedilir() async throws {
        let path = try await makeRepository()
        _ = await git(["switch", "-c", "yan"], path)
        try write("yan\n", path, "a.txt")
        try await GitService.commitAll(message: "yan", in: path)
        _ = await git(["switch", "main"], path)
        try write("ana\n", path, "a.txt")
        try await GitService.commitAll(message: "ana", in: path)
        #expect(await !git(["merge", "yan"], path).ok)

        await #expect(throws: GitFailure.self) { try await GitService.commitAll(message: "x", in: path) }
        await #expect(throws: GitFailure.self) { try await GitService.commit(message: "x", files: ["a.txt"], in: path) }
        // Süren birleştirme, yeni bir işlemin başarısız olup geri alınmasıyla silinmez.
        await #expect(throws: GitFailure.self) { try await GitService.merge(branch: "yan", into: path) }
        #expect(await GitService.conflictState(in: path)?.files == ["a.txt"])
    }

    @Test func kismiCommitYenidenAdlandirmaVeHazirlanmisSilmeyiTasir() async throws {
        let path = try await makeRepository()
        try write("silinecek\n", path, "sil.txt")
        try write("uzun bir icerik\nikinci\nucuncu\n", path, "eski.txt")
        try await GitService.commitAll(message: "iki", in: path)
        _ = await git(["mv", "eski.txt", "yeni.txt"], path)
        _ = await git(["rm", "-q", "sil.txt"], path)
        try write("baska\n", path, "a.txt")
        let files = await GitService.changes(in: path).files
        #expect(files.first { $0.path == "yeni.txt" }?.oldPath == "eski.txt")

        try await GitService.commit(message: "secili", files: ["yeni.txt", "sil.txt"], in: path)
        let tree = await git(["ls-tree", "-r", "--name-only", "HEAD"], path).stdout
        #expect(tree.contains("yeni.txt") && !tree.contains("eski.txt") && !tree.contains("sil.txt"))
        #expect(await GitService.changes(in: path).files.map(\.path) == ["a.txt"])
    }

    @Test func windowsSatirSonuFarkiVeAltKlasorunKoku() async throws {
        let path = try await makeRepository()
        try write("bir\r\niki\r\n", path, "w.txt")
        try await GitService.commitAll(message: "w", in: path)
        try write("bir\r\nuc\r\n", path, "w.txt")
        let file = try #require(await GitService.changes(in: path).files.first)
        let diff = await GitService.diff(of: file, in: path)
        #expect(diff.contains { $0.kind == .removed && $0.text == "iki" })
        #expect(diff.contains { $0.kind == .added && $0.text == "uc" })

        try FileManager.default.createDirectory(atPath: path + "/alt/daha", withIntermediateDirectories: true)
        #expect(await GitService.root(of: path + "/alt/daha") == path)
        #expect(await GitService.root(of: path) == path)
    }

    @Test func stashHazirlanmisDegisiklikVarkenUygulanmaz() async throws {
        let path = try await makeRepository()
        try write("stash\n", path, "a.txt")
        try await GitService.stashSave(message: "s", includeUntracked: false, in: path)
        let stash = try #require(await GitService.stashes(in: path).first)
        try write("hazir\n", path, "b.txt")
        _ = await git(["add", "b.txt"], path)
        await #expect(throws: GitFailure.self) { _ = try await GitService.stashApply(stash, pop: true, in: path) }
        #expect(read(path, "b.txt") == "hazir\n")
        #expect(await GitService.stashes(in: path).count == 1)
    }
}

@MainActor
@Suite("Depo ve oturum durumu")
struct StoreRegressionTests {
    private func makeStore() -> WorkspaceStore {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json"))
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        return store
    }

    @Test func okunamayanCalismaAlaniYedeklenir() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kokpit-bozuk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "workspace.json")
        try #"{"projects": "bozuk"}"#.write(to: file, atomically: true, encoding: .utf8)
        let store = WorkspaceStore(fileURL: file)
        #expect(store.errorMessage != nil)
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let backups = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).filter { $0.hasPrefix("workspace.okunamadi-") }
        #expect(backups.count == 1)
        #expect(try String(contentsOf: folder.appending(path: backups[0]), encoding: .utf8) == #"{"projects": "bozuk"}"#)
    }

    @Test func istemClaudeKapaliykenYaDaAcilirkenGonderilmez() throws {
        let store = makeStore()
        store.hookContext = HookContext(settingsPath: "/tmp/h.json", eventFilePath: "/tmp/e.log")
        let id = try #require(store.addSession(.claude))
        #expect(!store.sendPrompt("merhaba", to: id))
        store.setResumeAfterLimit(true, for: id)
        #expect(!store.sendResume(id, hit: .now, text: "Devam."))
        store.apply(HookEvent(sessionID: id, name: .sessionStart))
        #expect(store.sendPrompt("merhaba", to: id))
        store.consumeInput(for: id)
        // Claude'dan çıkılınca sekmede kabuk kalır.
        store.apply(HookEvent(sessionID: id, name: .sessionEnd))
        #expect(!store.sendPrompt("rm", to: id))
    }

    @Test func artArdaIsteklerKaybolmazVeIkiKezSilinmez() throws {
        let store = makeStore()
        let id = try #require(store.addSession(.shell))
        store.requestInput("bir")
        store.requestInput("iki")
        let first = try #require(store.inputRequests[id])
        #expect(first.text == "bir")
        store.consumeInput(for: id, first.id)
        #expect(store.inputRequests[id]?.text == "iki")
        // Geç gelen ikinci bildirim sıradakini silmez.
        store.consumeInput(for: id, first.id)
        #expect(store.inputRequests[id]?.text == "iki")
    }

    @Test func konusmaGorunumundeMetinTaslagaGider() throws {
        let store = makeStore()
        let id = try #require(store.addSession(.claude))
        store.setView(.chat, for: id)
        #expect(store.requestInput("şuna bak"))
        #expect(store.inputRequests[id] == nil)
        #expect(store.takeInsertion(for: id) == "şuna bak")
        #expect(store.takeInsertion(for: id) == nil)
        store.markExited(id, .code(0))
        #expect(!store.requestInput("x"))
    }

    @Test func hataylaDuranTurCalisiyorGorunmez() {
        let id = UUID()
        let working = SessionStatus.working
        #expect(working.applying(HookEvent(sessionID: id, name: .stopFailure)) == .done)
        #expect(working.applying(HookEvent(sessionID: id, name: .notification, notificationType: "idle_prompt")) == .done)
        #expect(SessionStatus.idle.applying(HookEvent(sessionID: id, name: .notification, notificationType: "auth_success")) == .idle)
    }

    @Test func escIleKesilenTurKayittanOkunur() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "kokpit-kesinti-\(UUID().uuidString).jsonl")
        let user = #"{"type":"user","timestamp":"2026-12-16T10:00:00.500Z","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#
        try (#"{"type":"assistant","message":{"content":[]}}"# + "\n" + user + "\n" + #"{"type":"summary"}"# + "\n").write(to: file, atomically: true, encoding: .utf8)
        let date = try #require(Interruption.last(in: file))
        #expect(abs(date.timeIntervalSince(try Date("2026-12-16T10:00:00Z", strategy: .iso8601)) - 0.5) < 0.01)
        // Ardından konuşma sürdüyse kesinti eskimiştir; metinde geçmesi de kesinti sayılmaz.
        try (user + "\n" + #"{"type":"assistant","message":{"content":[]}}"# + "\n").write(to: file, atomically: true, encoding: .utf8)
        #expect(Interruption.last(in: file) == nil)
        try #"{"type":"user","timestamp":"2026-12-16T10:00:00.500Z","message":{"content":"bu ne: [Request interrupted by user]"}}"#.write(to: file, atomically: true, encoding: .utf8)
        #expect(Interruption.last(in: file) == nil)
    }

    @Test func anaSekmeKapanincaYandakiYerindeKalir() throws {
        let store = makeStore()
        let a = try #require(store.addSession(.shell)), b = try #require(store.addSession(.shell)), c = try #require(store.addSession(.shell))
        let project = try #require(store.selectedProjectID)
        store.selectSession(a, in: project)
        store.moveToSide(b)
        store.closeSession(a)
        // Yandaki sekme yerinde kalır; ana alana öteki sekme gelir.
        #expect(store.activeSession?.id == c)
        #expect(store.sideSession?.id == b)
    }

    @Test func yandakiBitenSekmeGorulmusSayilir() throws {
        let store = makeStore()
        let a = try #require(store.addSession(.claude)), b = try #require(store.addSession(.claude))
        store.selectSession(a, in: try #require(store.selectedProjectID))
        store.moveToSide(b)
        store.isAppActive = false
        store.apply(HookEvent(sessionID: b, name: .userPromptSubmit))
        #expect(store.quitWarning != nil)
        store.apply(HookEvent(sessionID: b, name: .stop))
        #expect(store.quitWarning == nil)
        #expect(store.status(of: b) == .done)
        store.isAppActive = true
        #expect(store.status(of: b) == .idle)
    }

    @Test func calismaKlasoruKapanmisSureclerinkiniSiler() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-calisma-\(UUID().uuidString)")
        for name in ["999999", "1", "not-a-pid"] {
            try FileManager.default.createDirectory(at: root.appending(path: "run/\(name)"), withIntermediateDirectories: true)
        }
        let own = RuntimeDirectory.make(beside: root.appending(path: "workspace.json"))
        let left = Set(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "run").path(percentEncoded: false)))
        #expect(left == ["1", "not-a-pid", own.lastPathComponent])
    }

    @Test func tekSatirlikVeUzunCitlerMesajiYutmaz() {
        #expect(Markdown.parse("```ls -la```\n\nSonra") == [.paragraph("```ls -la```"), .paragraph("Sonra")])
        #expect(Markdown.parse("````md\n```\nic\n```\n````\nson") == [.code(language: "md", text: "```\nic\n```"), .paragraph("son")])
    }
}

@Suite("Telefondaki terminal", .serialized)
struct RemoteTerminalRegressionTests {
    @MainActor private final class Inbox {
        var messages: [ServerMessage] = []
        var isClosed = false
    }

    @MainActor @Test func telefonBoyutuHerGuncellemedeAyniHucreSayisiniVerir() throws {
        let cell = CGSize(width: 7.83, height: 16.4)
        for cols in 20...160 {
            let fit = try #require(TerminalFit(cols: cols, rows: 40))
            let size = TerminalPane.size(for: fit, cell: cell)
            #expect(Int(size.width / cell.width) == cols && Int(size.height / cell.height) == 40)
        }
    }

    @Test func yazilamayanCiktiParcasiAkisiDurdurmaz() async throws {
        final class Box: @unchecked Sendable { let lock = NSLock(); var data = Data() }
        let box = Box()
        let tap = TerminalTap(base: FileManager.default.temporaryDirectory.appending(path: "kokpit-tap-\(UUID().uuidString)").path(percentEncoded: false)) { _, data in
            box.lock.withLock { box.data.append(data) }
        }
        defer { tap.stop() }
        let id = UUID()
        tap.attach(id)
        let folder = tap.directory(for: id)
        // log-1 diske yazılamamış.
        for (index, text) in [(0, "a"), (2, "c"), (3, "d")] { try Data(text.utf8).write(to: URL(filePath: folder + "/log-\(index)")) }
        for _ in 0..<40 where box.lock.withLock({ box.data.count }) < 3 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(box.lock.withLock { String(decoding: box.data, as: UTF8.self) } == "acd")
    }

    /// Telefon bağlanır ve sunucunun karşılaması gelene dek beklenir. Bağlantı kurulamazsa `nil`.
    @MainActor
    private func connect(_ port: UInt16, token: String) async throws -> RemoteSocket? {
        let socket = RemoteSocket(host: "127.0.0.1", port: port, token: token)
        let inbox = Inbox()
        let hello = try #require(RemoteCoding.encode(ClientMessage.hello(token: token, device: "iPhone", version: RemoteProtocol.version)))
        socket.onMessage = { data in if let message = RemoteCoding.decode(ServerMessage.self, from: data) { inbox.messages.append(message) } }
        socket.onClose = { _ in inbox.isClosed = true }
        socket.onReady = { [weak socket] in socket?.send(hello) }
        socket.start()
        let welcomed = { inbox.messages.contains { if case .welcome = $0 { true } else { false } } }
        _ = try await eventually { welcomed() || inbox.isClosed }
        guard welcomed() else {
            socket.close()
            return nil
        }
        return socket
    }

    /// Sunucuyu boş bir yerel portta açar ve ilk telefonu bağlar. Port tam o arada başka bir bağlantıya geçtiyse
    /// dinleyici sessizce düşer; o zaman başka bir port denenir.
    @MainActor
    private func serve(_ server: RemoteServer, token: String) async throws -> (port: UInt16, phone: RemoteSocket) {
        for _ in 0..<5 {
            let port = try freeLoopbackPort()
            try server.listen(host: "127.0.0.1", port: port)
            if let phone = try await connect(port, token: token) { return (port, phone) }
        }
        throw POSIXError(.EADDRINUSE)
    }

    @MainActor
    private func eventually(within limit: Duration = .seconds(10), _ condition: () -> Bool) async throws -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + limit
        while clock.now < deadline {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    /// Kullanıcının "birden masaüstü görünümüne geçiyor" dediği hata: kopan eski bağlantı, yenisinin boyutunu siliyordu.
    @MainActor @Test func eskiBaglantininGecKapanisiTelefonBoyutunuSilmez() async throws {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json"))
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let session = try #require(store.addSession(.shell))
        let token = RemoteToken.generate()
        let server = RemoteServer(store: store, usage: UsageMonitor(), token: token)
        defer { server.stop() }

        let (port, old) = try await serve(server, token: token)
        old.send(try #require(RemoteCoding.encode(ClientMessage.subscribe(session: session))))
        old.send(try #require(RemoteCoding.encode(ClientMessage.fit(session: session, cols: 54, rows: 40))))
        #expect(try await eventually { store.remoteFits[session]?.cols == 54 })

        let new = try #require(try await connect(port, token: token))
        new.send(try #require(RemoteCoding.encode(ClientMessage.subscribe(session: session))))
        new.send(try #require(RemoteCoding.encode(ClientMessage.fit(session: session, cols: 54, rows: 22))))
        #expect(try await eventually { store.remoteFits[session]?.rows == 22 })
        #expect(server.clientCount == 2)

        // Sunucu eski bağlantının kopuşunu gördükten sonra da yeni bağlantının boyutu durur.
        old.close()
        #expect(try await eventually { server.clientCount == 1 })
        try await Task.sleep(for: .milliseconds(600))
        #expect(store.remoteFits[session]?.rows == 22)

        // Tek bağlantı kopunca da boyut hemen bırakılmaz: telefon birazdan geri gelecektir.
        new.close()
        #expect(try await eventually { server.clientCount == 0 })
        try await Task.sleep(for: .milliseconds(600))
        #expect(store.remoteFits[session]?.rows == 22)
        // Dönmezse bekleme süresinin sonunda Mac boyutuna açılır.
        #expect(try await eventually(within: RemoteServer.departureGrace + .seconds(10)) { store.remoteFits[session] == nil })
    }

    /// Telefondan hesap değişimi: boştaki sekme hemen geçer, çalışan sıraya alınır ve telefondan vazgeçilebilir.
    @MainActor @Test func telefondanProjeninHesabiDegisir() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "kokpit-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let store = WorkspaceStore(fileURL: home.appending(path: "workspace.json"))
        store.switchDelay = .zero
        store.switchHome = home
        let project = store.addProject(at: URL(filePath: "/tmp/ornek"))
        let personal = store.account(nil).id
        let work = store.addAccount(name: "İş", configDir: home.appending(path: ".claude-is").path(percentEncoded: false), tint: .teal)
        let idle = try #require(store.addSession(.claude)), busy = try #require(store.addSession(.claude))
        let token = RemoteToken.generate()
        let server = RemoteServer(store: store, usage: UsageMonitor(), token: token)
        defer { server.stop() }
        let (_, phone) = try await serve(server, token: token)
        func send(_ message: ClientMessage) throws { phone.send(try #require(RemoteCoding.encode(message))) }
        func account(_ id: UUID) -> UUID? { store.projects.first?.sessions.first { $0.id == id }.map { store.account($0.accountID).id } }
        #expect(RemoteProtocol.macFeatures.contains(RemoteProtocol.accountFeature))

        // Yalnızca yeni sekmeler: açık sekmeler eski hesapta kalır.
        try send(.setAccount(project: project, account: work, tabs: .newTabsOnly))
        #expect(try await eventually { store.projects.first?.accountID == work })
        #expect(account(idle) == personal && account(busy) == personal && store.pendingSwitches.isEmpty)

        store.apply(HookEvent(sessionID: busy, name: .userPromptSubmit))
        try send(.setAccount(project: project, account: work, tabs: .fresh))
        #expect(try await eventually { account(idle) == work })
        #expect(account(busy) == personal && store.pendingSwitches == [busy: work])
        #expect(server.snapshot().session(busy)?.pendingAccountID == work)

        // Vazgeçilen geçiş tur bitince yapılmaz.
        try send(.cancelAccountSwitch(session: busy))
        #expect(try await eventually { store.pendingSwitches.isEmpty })

        // Eski hesaba dönülünce sekmenin sıradaki geçişi de düşer.
        try send(.setAccount(project: project, account: work, tabs: .fresh))
        #expect(try await eventually { store.pendingSwitches == [busy: work] })
        try send(.setAccount(project: project, account: personal, tabs: .newTabsOnly))
        #expect(try await eventually { store.pendingSwitches.isEmpty && store.projects.first?.accountID == personal })

        // Bilinmeyen hesap hiçbir şeyi değiştirmez, bağlantı da sürer.
        try send(.setAccount(project: project, account: UUID(), tabs: .move))
        #expect(await phone.ping(timeout: .seconds(2)))
        #expect(store.projects.first?.accountID == personal && account(idle) == work)
    }

    @MainActor @Test func yoklamaCanliBaglantidaYanitAlir() async throws {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json"))
        let token = RemoteToken.generate()
        let server = RemoteServer(store: store, usage: UsageMonitor(), token: token)
        let (_, phone) = try await serve(server, token: token)
        #expect(await phone.ping(timeout: .seconds(2)))
        server.stop()
        try await Task.sleep(for: .milliseconds(300))
        #expect(await !phone.ping(timeout: .seconds(1)))
    }
}

/// Şu an boş olan bir yerel port. Rastgele seçilen port macOS'un giden bağlantılara verdiği geçici port aralığına
/// düşüp kullanımda çıkabiliyordu; dinleyici de hata fırlatmadan "Address already in use" ile kapanıyordu.
/// 49152 ve üstünü macOS bütün uygulamaların giden bağlantılarına dağıtır; oradan seçilen kapıyı dinleyici açılana kadar
/// başkası alabiliyordu. Bu yüzden o aralığın altından seçilir.
func freeLoopbackPort() throws -> UInt16 {
    for _ in 0..<50 {
        let port = UInt16.random(in: 20_000...39_999)
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = port.bigEndian
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
        if bound { return port }
    }
    throw POSIXError(.EADDRINUSE)
}

@MainActor
@Suite("Dahili tarayıcı")
struct BrowserRegressionTests {
    @Test func acilamayanSayfaClaudeaHataOlarakDoner() async {
        let tab = BrowserController(account: Account(name: "Varsayılan"))
        defer { tab.teardown() }
        // WebKit bu kapıyı engelleyebilir veya bağlantı hatası bildirebilir.
        let output = await tab.runTool("navigate", arguments: ["url": "http://127.0.0.1:1/"])
        guard case .failure(let message) = output else { return #expect(Bool(false), "Hata beklenirdi: \(output)") }
        #expect(message.contains("127.0.0.1:1"))
        #expect(tab.loadError != nil)
    }

    @Test func bosSayfaBasariSayilmazVeYonlendirmeKorunur() throws {
        let tab = BrowserController(account: Account(name: "Deneme"))
        defer { tab.teardown() }
        let target = try #require(URL(string: "http://example.invalid/"))
        let redirected = try #require(URL(string: "https://example.invalid/home"))
        guard case .text(let text) = tab.navigationResult(target: target, loadedURL: redirected, title: "Home") else {
            Issue.record("Geçerli yönlendirme kabul edilmedi")
            return
        }
        #expect(text.contains(redirected.absoluteString))
        #expect(tab.loadError == nil)
        for url in [URL(string: "about:blank"), nil] {
            guard case .failure(let message) = tab.navigationResult(target: target, loadedURL: url, title: nil) else {
                Issue.record("Boş sayfa başarı olarak bildirildi")
                return
            }
            #expect(message.contains(target.absoluteString))
            #expect(tab.loadError?.address == target.absoluteString)
            #expect(tab.addressText == target.absoluteString)
        }
    }

    @Test func adresAlaniSiteAdiniGosterir() {
        #expect(BrowserController.shortAddress("https://www.facebook.com/login?next=1") == "facebook.com")
        #expect(BrowserController.shortAddress("http://localhost:3000/panel") == "localhost:3000/panel")
        #expect(BrowserController.shortAddress("http://localhost:3000/") == "localhost:3000")
        #expect(BrowserController.shortAddress("yarım adres") == "yarım adres")
    }

    @Test func gomuluSiteSimgesiOkunur() async throws {
        let svg = "<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16'><rect width='16' height='16' fill='red'/></svg>"
        let escaped = "data:image/svg+xml," + svg.replacingOccurrences(of: "<", with: "%3C").replacingOccurrences(of: ">", with: "%3E")
        for address in ["data:image/svg+xml;base64," + Data(svg.utf8).base64EncodedString(), escaped] {
            let data = try #require(await BrowserController.iconData(address))
            #expect(NSImage(data: data)?.isValid == true)
        }
        #expect(await BrowserController.iconData("file:///etc/hosts") == nil)
    }

    @Test func hesapDegisinceSayfalarYeniHesapIcinKurulurVeProjeKalkincaKapanir() {
        let hub = BrowserHub()
        let project = Project(name: "p", path: "/tmp/p")
        let one = Account(name: "Bir", configDir: "/tmp/1"), two = Account(name: "İki", configDir: "/tmp/2")
        let first = hub.tabs(for: project, account: one) { _, _ in }
        #expect(hub.tabs(for: project, account: one) { _, _ in } === first)
        #expect(hub.tabs(for: project, account: two) { _, _ in } !== first)
        hub.prune(keeping: [])
        #expect(hub.existing(for: project.id) == nil)
    }
}

@MainActor
@Suite("Araç çubuğu ipucu")
struct HoverTipTests {
    @Test func ipucuKartiDaralirVeUzunMetniSarar() throws {
        let short = NSHostingView(rootView: TipCard(tip: Tip(title: "Ad", shortcut: "⌘B", text: "Kısa."))).fittingSize
        let long = NSHostingView(rootView: TipCard(tip: Tip(title: "Değişiklikler", shortcut: "⌘D", text: String(repeating: "uzun açıklama ", count: 12)))).fittingSize
        #expect(short.width > 40 && short.width < 200)
        #expect(long.width <= 300 && long.height > short.height)
        if let folder = ProcessInfo.processInfo.environment["KOKPIT_TIP_PNG"] {
            let renderer = ImageRenderer(content: TipCard(tip: Tip(title: "Değişiklikler", shortcut: "⌘D", text: "Claude'un dosyalarda ne değiştirdiğini gösterir; buradan commit edersin.")).padding())
            renderer.scale = 2
            let data = renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
            try data?.write(to: URL(filePath: folder))
        }
    }
}
