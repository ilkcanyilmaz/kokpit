import Foundation
import Testing
@testable import Kokpit

/// Telefondan paylaşılan dosyalar: ad temizliği, kayıt ve sunucunun yanıtı.
@MainActor
struct AttachmentTests {
    @Test func paylasilanDosyaAdiTemizlenir() {
        #expect(RemoteAttachment.safeName("Ekran Resmi 2026-12-22 13.08.01.png") == "Ekran Resmi 2026-12-22 13.08.01.png")
        #expect(RemoteAttachment.safeName("../../etc/passwd") == "etcpasswd")
        #expect(RemoteAttachment.safeName("a\r\nb.png") == "ab.png")
        #expect(RemoteAttachment.safeName("...") == "gorsel")
        #expect(RemoteAttachment.safeName("") == "gorsel")
    }

    @Test func paylasilanDosyaKendiKlasoruneYazilir() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ek-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = Data("görsel".utf8)
        let first = try #require(RemoteAttachment.save(data, name: "ekran.png", in: folder))
        let second = try #require(RemoteAttachment.save(data, name: "ekran.png", in: folder))
        // Aynı adlı iki paylaşım birbirinin üstüne yazmaz.
        #expect(first != second)
        #expect(first.lastPathComponent == "ekran.png")
        #expect(try Data(contentsOf: first) == data)
        #expect(RemoteAttachment.save(Data(), name: "bos.png", in: folder) == nil)
        #expect(RemoteAttachment.save(Data(count: RemoteProtocol.attachmentLimit + 1), name: "buyuk.png", in: folder) == nil)
    }

    @Test func paylasimIletileriKodlanir() throws {
        let id = UUID(), session = UUID()
        for message in [ClientMessage.attach(id: id, session: session, name: "ekran.png", data: Data([1, 2, 3])),
                        .attach(id: id, session: nil, name: "ekran.png", data: Data([4]))] {
            let data = try #require(RemoteCoding.encode(message))
            #expect(RemoteCoding.decode(ClientMessage.self, from: data) == message)
        }
        for message in [ServerMessage.attached(id: id, error: nil), .attached(id: id, error: "yok")] {
            let data = try #require(RemoteCoding.encode(message))
            #expect(RemoteCoding.decode(ServerMessage.self, from: data) == message)
        }
    }

    /// Sekme açık değilse dosya yazılmaz ve telefona nedeni bildirilir.
    @Test func kapaliSekmeyePaylasimReddedilir() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ek-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = WorkspaceStore(fileURL: folder.appending(path: "workspace.json"))
        _ = store.addProject(at: URL(filePath: "/tmp/ek-proje"))
        let session = try #require(store.addSession(.shell))
        let token = RemoteToken.generate()
        let server = RemoteServer(store: store, usage: UsageMonitor(), token: token)
        let port = try freeLoopbackPort()
        try server.listen(host: "127.0.0.1", port: port)
        defer { server.stop() }
        try await Task.sleep(for: .milliseconds(300))

        let phone = Phone(port: port, token: token)
        try await Task.sleep(for: .milliseconds(300))
        try phone.send(.hello(token: token, device: "iPhone", version: RemoteProtocol.version))
        #expect(await phone.wait { if case .welcome = $0 { true } else { false } } != nil)

        let request = UUID()
        try phone.send(.attach(id: request, session: session, name: "ekran.png", data: Data([1, 2, 3])))
        let reply = await phone.wait { if case .attached(let id, _) = $0 { id == request } else { false } }
        guard case .attached(_, let error) = reply else {
            Issue.record("Mac paylaşımı yanıtlamadı")
            return
        }
        #expect(error != nil)
        #expect(!phone.isClosed)
    }

    /// TestFlight'taki eski telefon (sürüm 1) yeni Mac'e bağlanır; bilinmeyen sürümler reddedilir.
    @Test func eskiTelefonYeniMaceBaglanir() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ek-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let token = RemoteToken.generate()
        let server = RemoteServer(store: WorkspaceStore(fileURL: folder.appending(path: "workspace.json")), usage: UsageMonitor(), token: token)
        let port = try freeLoopbackPort()
        try server.listen(host: "127.0.0.1", port: port)
        defer { server.stop() }
        try await Task.sleep(for: .milliseconds(300))

        for (version, isAccepted) in [(1, true), (RemoteProtocol.version, true), (0, false), (RemoteProtocol.version + 1, false)] {
            let phone = Phone(port: port, token: token)
            try await Task.sleep(for: .milliseconds(300))
            try phone.send(.hello(token: token, device: "iPhone", version: version))
            let reply = await phone.wait { switch $0 { case .welcome, .denied: true; default: false } }
            if case .welcome? = reply { #expect(isAccepted, "sürüm \(version)") } else if case .denied? = reply { #expect(!isAccepted, "sürüm \(version)") } else { Issue.record("yanıt yok: \(version)") }
            phone.socket.close()
        }
    }

    @MainActor private final class Phone {
        let socket: RemoteSocket
        var messages: [ServerMessage] = []
        var isClosed = false

        init(port: UInt16, token: String) {
            socket = RemoteSocket(host: "127.0.0.1", port: port, token: token)
            socket.onMessage = { [unowned self] data in
                if let message = RemoteCoding.decode(ServerMessage.self, from: data) { messages.append(message) }
            }
            socket.onClose = { [unowned self] _ in isClosed = true }
            socket.start()
        }

        func send(_ message: ClientMessage) throws { socket.send(try #require(RemoteCoding.encode(message))) }

        func wait(_ seconds: Double = 5, for match: (ServerMessage) -> Bool) async -> ServerMessage? {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if let index = messages.firstIndex(where: match) { return messages.remove(at: index) }
                try? await Task.sleep(for: .milliseconds(25))
            }
            return nil
        }
    }
}

/// Paylaşım eklentisinin Mac'e ulaşamadığında kullandığı sıra ve öneri kimlikleri.
struct ShareBoxTests {
    @Test func bekleyenPaylasimSirayaGirerVeSilinir() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kutu-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = UUID()
        #expect(ShareBox.enqueue(Data("bir".utf8), name: "bir.png", host: "100.64.0.1", session: session, in: folder))
        #expect(ShareBox.enqueue(Data("iki".utf8), name: "iki.png", host: "100.64.0.2", session: nil, in: folder))
        let pending = ShareBox.pending(in: folder)
        #expect(pending.map(\.name) == ["bir.png", "iki.png"])
        #expect(pending.first?.session == session)
        #expect(ShareBox.data(of: try #require(pending.first), in: folder) == Data("bir".utf8))
        ShareBox.remove(try #require(pending.first), in: folder)
        #expect(ShareBox.pending(in: folder).map(\.name) == ["iki.png"])
        // Ortak klasör yoksa (eklenti yapılandırılmamış) sıraya alınmaz.
        #expect(!ShareBox.enqueue(Data("x".utf8), name: "x.png", host: "h", session: nil, in: nil))
    }

    @Test func kaldirilanMacinBekleyenleriSilinir() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kutu-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, host) in [("a.png", "100.64.0.1"), ("b.png", "100.64.0.2"), ("c.png", "100.64.0.1")] {
            #expect(ShareBox.enqueue(Data("x".utf8), name: name, host: host, session: nil, in: folder))
        }
        ShareBox.removePending(host: "100.64.0.1", in: folder)
        #expect(ShareBox.pending(in: folder).map(\.name) == ["b.png"])
    }

    @Test func bildirilenOnerilerSaklanir() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kutu-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(ShareBox.loadDonated(in: folder).isEmpty)
        let donated: [String: Set<String>] = ["100.64.0.1": ["a", "b"], "100.64.0.2": []]
        ShareBox.saveDonated(donated, in: folder)
        #expect(ShareBox.loadDonated(in: folder) == donated)
    }

    @Test func macListesiVeOneriKimligiOkunur() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kutu-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = UUID()
        let macs = [ShareBox.Mac(host: "100.64.0.1", name: "Mac", targets: [
            ShareBox.Target(session: session, project: "proje", title: "Claude", isClaude: true, isWorking: false)])]
        ShareBox.saveMacs(macs, in: folder)
        #expect(ShareBox.loadMacs(in: folder) == macs)
        let id = ShareBox.conversationID(host: "100.64.0.1", session: session)
        let target = try #require(ShareBox.target(conversationID: id))
        #expect(target.host == "100.64.0.1" && target.session == session)
        #expect(ShareBox.target(conversationID: "bozuk") == nil)
    }
}
