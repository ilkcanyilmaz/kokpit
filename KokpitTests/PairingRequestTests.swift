import CryptoKit
import Foundation
import Network
import Testing
@testable import Kokpit

/// QR kodsuz eşleştirme: şifreleme, ağdaki Mac'lerin listesi ve Mac'teki onay.
@MainActor
struct PairingRequestTests {
    private let token = RemoteToken.generate()
    private var grant: PairingRequest.Grant { PairingRequest.Grant(host: "100.101.102.103", port: 47615, token: token) }

    @Test func anahtarYalnizcaOrtakSirlaAcilir() throws {
        let phone = PairingRequest.Exchange(), mac = PairingRequest.Exchange(), stranger = PairingRequest.Exchange()
        let phoneSecret = try #require(phone.secret(peer: mac.publicKey, phone: phone.publicKey, mac: mac.publicKey))
        let macSecret = try #require(mac.secret(peer: phone.publicKey, phone: phone.publicKey, mac: mac.publicKey))
        let sealed = try #require(PairingRequest.seal(grant, with: macSecret))
        #expect(PairingRequest.open(sealed, with: phoneSecret) == grant)
        #expect(PairingRequest.open(sealed, with: phoneSecret)?.pairing == RemotePairing(host: "100.101.102.103", port: 47615, token: token))
        // Araya giren üçüncü anahtar şifreyi açamaz; şifreli metinde anahtar görünmez.
        let other = try #require(stranger.secret(peer: mac.publicKey, phone: stranger.publicKey, mac: mac.publicKey))
        #expect(PairingRequest.open(sealed, with: other) == nil)
        #expect(sealed.range(of: Data(token.utf8)) == nil)
        #expect(phone.secret(peer: Data([1, 2, 3]), phone: phone.publicKey, mac: Data([1, 2, 3])) == nil)
        // Tailscale dışı adres ya da geçersiz anahtar eşleştirme sayılmaz.
        #expect(PairingRequest.Grant(host: "192.168.1.5", port: 47615, token: token).pairing == nil)
        #expect(PairingRequest.Grant(host: "100.101.102.103", port: 47615, token: "kisa").pairing == nil)
        #expect(PairingRequest.port(for: 47615) == 47616)
    }

    @Test func agdakiMaclerListelenir() throws {
        let status = Data("""
        {"BackendState":"Running","Self":{"HostName":"bu-mac","OS":"macOS"},
         "Peer":{
          "a":{"HostName":"Ayşe’nin MacBook’u","DNSName":"aysenin-macbook-1.tail.ts.net.","OS":"macOS","Online":true,"TailscaleIPs":["fd7a:115c:a1e0::1","100.114.1.2"]},
          "b":{"HostName":"Eski Mac","DNSName":"eski.tail.ts.net.","OS":"macOS","Online":false,"TailscaleIPs":["100.77.1.1"]},
          "c":{"HostName":"localhost","DNSName":"iphone-12.tail.ts.net.","OS":"iOS","Online":true,"TailscaleIPs":["100.121.5.41"]},
          "d":{"HostName":"localhost","DNSName":"mini.tail.ts.net.","OS":"macOS","Online":true,"TailscaleIPs":["100.64.0.9"]}
         }}
        """.utf8)
        #expect(RemotePeer.macs(inStatus: status) == [
            RemotePeer(name: "Ayşe’nin MacBook’u", dnsName: "aysenin-macbook-1", host: "100.114.1.2"),
            RemotePeer(name: "mini", dnsName: "mini", host: "100.64.0.9"),
        ])
        #expect(RemotePeer.macs(inStatus: Data("{}".utf8)).isEmpty)
        #expect(RemotePeer.macs(inStatus: Data("bozuk".utf8)).isEmpty)

        let message = ServerMessage.macs(RemotePeer.macs(inStatus: status))
        #expect(RemoteCoding.decode(ServerMessage.self, from: try #require(RemoteCoding.encode(message))) == message)
        #expect(RemoteCoding.decode(ClientMessage.self, from: try #require(RemoteCoding.encode(ClientMessage.listMacs))) == .listMacs)
    }

    @Test func istekGonderenCihazinAdiOkunur() {
        let whois = Data(#"{"Node":{"Name":"iphone-12.tail.ts.net.","ComputedName":"iphone-12","Hostinfo":{"OS":"iOS"}},"UserProfile":{"DisplayName":"x"}}"#.utf8)
        #expect(RemoteNetwork.deviceName(whois: whois) == "iphone-12")
        #expect(RemoteNetwork.deviceName(whois: Data(#"{"Node":{"Name":"mini.tail.ts.net."}}"#.utf8)) == "mini")
        #expect(RemoteNetwork.deviceName(whois: Data("{}".utf8)) == nil)
        #expect(PairingDesk.cleanName("  Ayşe’nin\n iPhone\u{202E}’u ") == "Ayşe’nin iPhone’u")
        #expect(PairingDesk.cleanName(String(repeating: "a", count: 200)).count == PairingRequest.deviceNameLimit)
    }

    /// Telefonun yerine geçen basit istemci.
    @MainActor private final class Phone {
        let socket: RemoteSocket
        let exchange = PairingRequest.Exchange()
        var messages: [PairingRequest.MacMessage] = []
        var isClosed = false

        init(port: UInt16, device: String = "Test iPhone") {
            socket = RemoteSocket.pairingRequest(host: "127.0.0.1", port: port)
            let key = exchange.publicKey
            socket.onReady = { [unowned self] in
                socket.send(RemoteCoding.encode(PairingRequest.PhoneMessage.request(device: device, key: key, version: RemoteProtocol.version))!)
            }
            socket.onMessage = { [unowned self] data in
                if let message = RemoteCoding.decode(PairingRequest.MacMessage.self, from: data) { messages.append(message) }
            }
            socket.onClose = { [unowned self] _ in isClosed = true }
            socket.start()
        }

        func wait(for count: Int) async {
            for _ in 0..<100 where messages.count < count { try? await Task.sleep(for: .milliseconds(30)) }
        }

        func opened() -> PairingRequest.Grant? {
            guard case .key(let macKey)? = messages.first, case .approved(let sealed)? = messages.last,
                  let secret = exchange.secret(peer: macKey, phone: exchange.publicKey, mac: macKey) else { return nil }
            return PairingRequest.open(sealed, with: secret)
        }
    }

    @MainActor private final class Questions {
        var asked: [String] = []
        var answers: [(Bool) -> Void] = []
        var withdrawn = 0
    }

    @Test func istekMacteOnaylanincaAnahtarGider() async throws {
        let questions = Questions()
        let desk = PairingDesk(grant: grant, approver: { device, answer in
            questions.asked.append(device)
            questions.answers.append(answer)
            return { questions.withdrawn += 1 }
        }, deviceName: { _ in nil })
        let port = try freeLoopbackPort()
        try desk.listen(host: "127.0.0.1", port: port)
        defer { desk.stop() }
        try await Task.sleep(for: .milliseconds(200))

        let phone = Phone(port: port, device: "Ayşe’nin iPhone’u")
        await phone.wait(for: 1)
        for _ in 0..<50 where questions.asked.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(questions.asked == ["Ayşe’nin iPhone’u"])

        // Soru beklerken gelen ikinci istek reddedilir; ilk istek etkilenmez.
        let second = Phone(port: port)
        await second.wait(for: 1)
        guard case .declined? = second.messages.first else { Issue.record("ikinci istek reddedilmedi"); return }
        #expect(questions.asked.count == 1)

        questions.answers.first?(true)
        await phone.wait(for: 2)
        #expect(phone.opened() == grant)
        for _ in 0..<60 where !phone.isClosed { try await Task.sleep(for: .milliseconds(30)) }
        #expect(phone.isClosed)
        #expect(questions.withdrawn == 0)
    }

    @Test func reddedilenVeyaVazgecilenIstekAnahtarAlmaz() async throws {
        let questions = Questions()
        let desk = PairingDesk(grant: grant, approver: { device, answer in
            questions.asked.append(device)
            questions.answers.append(answer)
            return { questions.withdrawn += 1 }
        }, deviceName: { _ in "iphone-12" })
        let port = try freeLoopbackPort()
        try desk.listen(host: "127.0.0.1", port: port)
        defer { desk.stop() }
        try await Task.sleep(for: .milliseconds(200))

        let declined = Phone(port: port, device: "iPhone")
        for _ in 0..<50 where questions.asked.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        // Tailscale'in bildiği ad telefonun söylediğinden önce gelir.
        #expect(questions.asked == ["iphone-12 · iPhone"])
        questions.answers[0](false)
        await declined.wait(for: 2)
        guard case .declined? = declined.messages.last else { Issue.record("red yanıtı gelmedi"); return }
        #expect(declined.opened() == nil)

        // Telefon vazgeçince Mac'teki soru geri çekilir; geç gelen onay bir şey göndermez.
        let gone = Phone(port: port)
        for _ in 0..<50 where questions.asked.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
        gone.socket.close()
        for _ in 0..<50 where questions.withdrawn == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(questions.withdrawn == 1)
        questions.answers[1](true)

        // Bozuk istek soru açtırmaz.
        let garbage = RemoteSocket.pairingRequest(host: "127.0.0.1", port: port)
        var closed = false
        garbage.onReady = { garbage.send(Data("{\"merhaba\":1}".utf8)) }
        garbage.onClose = { _ in closed = true }
        garbage.start()
        for _ in 0..<60 where !closed { try await Task.sleep(for: .milliseconds(30)) }
        #expect(closed)
        #expect(questions.asked.count == 2)
    }

    /// Duyuru, telefonun okuyacağı Tailscale adresini taşır; Tailscale dışı adres duyurulmaz.
    @Test func macYerelAgdaDuyurulur() async throws {
        #expect(PairingBeacon(name: "x", host: "192.168.1.5", port: 47616) == nil)
        let name = "kokpit-test-\(UUID().uuidString.prefix(8))"
        let beacon = try #require(PairingBeacon(name: name, host: "100.64.0.42", port: 47616))
        defer { beacon.stop() }
        @MainActor final class Found { var host: String? }
        let found = Found()
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: PairingBeacon.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { results, _ in
            MainActor.assumeIsolated {
                for result in results {
                    if case .service(name, _, _, _) = result.endpoint, case .bonjour(let record) = result.metadata { found.host = record["h"] }
                }
            }
        }
        browser.start(queue: .main)
        defer { browser.cancel() }
        for _ in 0..<100 where found.host == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(found.host == "100.64.0.42")
    }

    @Test func tercihKapaliykenIstekDinlenmez() {
        #expect(Preferences().pairingRequests == false)
        let desk = PairingDesk(grant: grant, approver: { _, _ in {} })
        #expect(throws: URLError.self) { try desk.listen(host: "0.0.0.0", port: 47616) }
        #expect(throws: URLError.self) { try desk.listen(host: "192.168.1.5", port: 47616) }
    }
}
