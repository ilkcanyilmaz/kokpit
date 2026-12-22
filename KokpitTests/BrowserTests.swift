import AppKit
import Foundation
import Network
import Testing
import WebKit
@testable import Kokpit

/// Yalnızca bu makineden erişilen küçük HTTP sunucusu; gelen istekleri saklar.
@MainActor
final class PageServer {
    struct Reply {
        var body = ""
        var type = "text/html; charset=utf-8"
        var headers: [String: String] = [:]
        var delay: Duration = .zero
    }

    private let listener: NWListener
    private let pages: [String: Reply]
    private(set) var requests: [HTTPRequest] = []
    private(set) var base = ""

    init(_ pages: [String: Reply]) async throws {
        self.pages = pages
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated {
                connection.start(queue: .main)
                self?.receive(connection, Data())
            }
        }
        listener.start(queue: .main)
        for _ in 0..<200 where (listener.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        base = "http://127.0.0.1:\(try #require(listener.port).rawValue)"
    }

    convenience init(html: String) async throws { try await self.init(["/": Reply(body: html)]) }

    func stop() { listener.cancel() }

    private func receive(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return connection.cancel() }
                let buffer = buffer + (data ?? Data())
                guard case .request(let request) = HTTPRequest.parse(buffer) else {
                    if isComplete || error != nil { connection.cancel() } else { self.receive(connection, buffer) }
                    return
                }
                self.requests.append(request)
                let path = String(request.path.prefix { $0 != "?" }), reply = self.pages[path]
                Task { @MainActor in
                    if let delay = reply?.delay { try? await Task.sleep(for: delay) }
                    let body = Data((reply?.body ?? "yok").utf8)
                    var head = "HTTP/1.1 \(reply == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: \(reply?.type ?? "text/plain")\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
                    for (name, value) in reply?.headers ?? [:] { head += "\(name): \(value)\r\n" }
                    connection.send(content: Data((head + "\r\n").utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }
    }
}

@MainActor
func makeTab() -> BrowserController {
    BrowserController(account: Account(name: "Deneme"), dataStore: .nonPersistent())
}

/// Koşul sağlanana kadar bekler; süre dolarsa `false`.
@MainActor
func eventually(_ seconds: Double = 5, _ condition: () async -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return await condition()
}

@MainActor
@Suite("Tarayıcı kimliği")
struct BrowserIdentityTests {
    @Test func surumSafaridenYoksaSistemdenGelir() {
        let system = OperatingSystemVersion(majorVersion: 26, minorVersion: 3, patchVersion: 1)
        #expect(BrowserIdentity.applicationName(safariVersion: "26.4", system: system) == "Version/26.4 Safari/605.1.15")
        #expect(BrowserIdentity.applicationName(safariVersion: nil, system: system) == "Version/26.3 Safari/605.1.15")
        #expect(BrowserIdentity.applicationName(safariVersion: "26.4\r\nX: y", system: system) == "Version/26.3 Safari/605.1.15")
    }

    /// Sunucunun gördüğü başlık, sayfanın gördüğü `navigator` ve Client Hints aynı tarayıcıyı söylemeli.
    @Test func baslikSayfaVeIstemciIpuclariTutarli() async throws {
        let server = try await PageServer(html: "<title>k</title>")
        let tab = makeTab()
        defer { tab.teardown(); server.stop() }
        _ = await tab.runTool("navigate", arguments: ["url": server.base])
        let header = try #require(server.requests.first { $0.path == "/" })
        let agent = try #require(header.headers["user-agent"])
        #expect(agent.contains("Macintosh") && agent.contains("AppleWebKit/"))
        #expect(agent.contains(/\ Version\/\d+\.\d+(\.\d+)* Safari\/605\.1\.15$/))
        #expect(!agent.contains("Chrome"))
        #expect(header.headers.keys.filter { $0.hasPrefix("sec-ch-ua") } == [])
        let script = "[navigator.userAgent, typeof navigator.userAgentData, navigator.vendor].join('|')"
        #expect(try await tab.webView.evaluateJavaScript(script) as? String == "\(agent)|undefined|Apple Computer, Inc.")
    }
}

@MainActor
@Suite("Tarayıcı ağı ve oturumu")
struct BrowserSessionTests {
    /// Panel kapalıyken (görünüm pencerede değilken) sayfa donarsa süren istekler ve oturum yenilemeleri yarıda kalır.
    @Test func pencereDisindakiSayfaAskiyaAlinmaz() async throws {
        let server = try await PageServer(["/": .init(body: "<script>setInterval(()=>fetch('/tik'),500)</script>"), "/tik": .init(body: "ok")])
        let tab = makeTab()
        defer { tab.teardown(); server.stop() }
        #expect(tab.webView.window == nil)
        _ = await tab.runTool("navigate", arguments: ["url": server.base])
        // Askıya alma birkaç saniye sonra başlar; o andan sonraki istekler sayılır.
        try await Task.sleep(for: .seconds(9))
        let before = server.requests.count
        try await Task.sleep(for: .seconds(4))
        #expect(server.requests.count >= before + 2)
    }

    /// Gezinirken tarayıcının iptal ettiği istekler eski sayfanındır; yeni sayfanın hatası gibi görünmemeli.
    @Test func eskiSayfaninYaridaKalanIstekleriKonsolaTasinmaz() async throws {
        let server = try await PageServer([
            "/a": .init(body: "<script>fetch('/yavas');fetch('/yavas?2')</script>"),
            "/yavas": .init(body: "ok", delay: .seconds(8)),
            "/b": .init(body: "<script>console.error('yeni sayfa')</script>", delay: .milliseconds(700)),
        ])
        let tab = makeTab()
        defer { tab.teardown(); server.stop() }
        _ = await tab.runTool("navigate", arguments: ["url": server.base + "/a"])
        #expect(await eventually { server.requests.count { $0.path.hasPrefix("/yavas") } == 2 })
        _ = await tab.runTool("navigate", arguments: ["url": server.base + "/b"])
        #expect(await eventually { !tab.console.isEmpty })
        #expect(tab.console == ["error: yeni sayfa"])
    }

    @Test func yuklenemeyenKaynakAdresiyleKonsolaYazilir() async throws {
        let server = try await PageServer(html: "<script src='/yok.js?anahtar=gizli'></script><script>Promise.reject(new Event('error'))</script>")
        let tab = makeTab()
        defer { tab.teardown(); server.stop() }
        _ = await tab.runTool("navigate", arguments: ["url": server.base])
        #expect(await eventually { tab.console.count >= 2 })
        #expect(tab.console.contains("error: Yüklenemedi: <script> \(server.base)/yok.js"))
        #expect(tab.console.contains("error: Unhandled rejection: error olayı"))
    }

    /// Kokpit'te içerik engelleyici yoktur. Biri eklenirse Google konsollarının kullandığı reklam yollarını kesmemeli.
    @Test func reklamYollariEngellenmez() async throws {
        let paths = ["/pagead/js/adsbygoogle.js", "/tag/js/gpt.js", "/pagead/conversion.js", "/adsid/integrator.js"]
        var pages = Dictionary(uniqueKeysWithValues: paths.map { ($0, PageServer.Reply(body: "window.n=(window.n||0)+1", type: "text/javascript")) })
        pages["/"] = .init(body: paths.map { "<script src='\($0)'></script>" }.joined())
        let server = try await PageServer(pages)
        let tab = makeTab()
        defer { tab.teardown(); server.stop() }
        _ = await tab.runTool("navigate", arguments: ["url": server.base])
        #expect(try await tab.webView.evaluateJavaScript("window.n") as? Int == paths.count)
        #expect(tab.console.isEmpty)
    }

    @Test func oturumDeposuKaliciVeHesabaOzeldir() {
        let one = Account(name: "Bir", configDir: "/tmp/1"), two = Account(name: "İki", configDir: "/tmp/2")
        let first = BrowserController(account: one), again = BrowserController(account: one), other = BrowserController(account: two)
        defer { [first, again, other].forEach { $0.teardown() } }
        let store = first.webView.configuration.websiteDataStore
        #expect(store.isPersistent && store.identifier == one.id)
        #expect(again.webView.configuration.websiteDataStore.identifier == one.id)
        #expect(other.webView.configuration.websiteDataStore.identifier == two.id)
    }

    /// Google'ın açılır pencereli girişleri `window.open` sonucuna ve `opener` bağına dayanır.
    @Test func acilirPencereAcanSayfayaBagliKalir() async throws {
        let server = try await PageServer([
            "/": .init(body: "<title>ana</title><button id=b onclick=\"w=window.open('/giris');document.title=w?'acildi':'engellendi'\">Giriş</button><script>onmessage=e=>document.title=e.data</script>"),
            "/giris": .init(body: "<title>giris</title><script>opener.postMessage('oturum tamam','*');setTimeout(()=>close(),600)</script>"),
        ])
        let tabs = BrowserTabs(account: Account(name: "Deneme"), dataStore: .nonPersistent())
        defer { tabs.teardown(); server.stop() }
        let main = tabs.selected
        _ = await tabs.runTool("navigate", arguments: ["url": server.base])
        _ = await tabs.runTool("click", arguments: ["selector": "#b"])
        #expect(await eventually { main.webView.title == "oturum tamam" })
        // Kendini kapatan pencere, açan sekmeye döner.
        #expect(await eventually { tabs.tabs.count == 1 })
        #expect(tabs.selected === main)
    }
}
