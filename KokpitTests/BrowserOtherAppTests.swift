import AppKit
import Testing
import WebKit
@testable import Kokpit

/// Sayfaların başka uygulama açma istekleri. Hiçbiri macOS'e ulaşmaz: `openInOtherApp` testte yalnızca not alır.
@MainActor
@Suite("Tarayıcıdan başka uygulama açma")
struct BrowserOtherAppTests {
    private final class Opened { var urls: [String] = [] }

    /// Bağlantılar sayfanın tamamını üst üste üç şerit halinde kaplar.
    private static let page = """
    <title>sayfa</title><style>body{margin:0}a,button{display:block;width:100%;height:200px;border:0}</style>
    <a href="mailto:a@example.com">Posta</a><button onclick="location.href='mailto:b@example.com'">Düğme</button>
    <button onclick="location.href='kokpit-deneme-yok:c'">Yok</button>
    """

    private func open(_ body: String) async throws -> (BrowserController, PageServer, Opened) {
        let server = try await PageServer(["/": .init(body: body), "/oteki": .init(body: "<title>öteki</title><script>location.href='mailto:d@example.com'</script>")])
        let tab = BrowserController(account: Account(name: "Deneme"), dataStore: .nonPersistent()), opened = Opened()
        tab.openInOtherApp = { opened.urls.append($0.absoluteString) }
        _ = await tab.runTool("navigate", arguments: ["url": server.base])
        return (tab, server, opened)
    }

    private func userEvent(_ type: NSEvent.EventType, _ tab: BrowserController, y: Double) throws {
        MouseButtons.reported = type == .leftMouseDown ? 1 : 0
        let event = try #require(NSEvent.mouseEvent(with: type, location: tab.webView.convert(NSPoint(x: 300, y: y), to: nil), modifierFlags: [],
                                                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: tab.webView.window?.windowNumber ?? 0,
                                                    context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
        if type == .leftMouseDown { tab.webView.mouseDown(with: event) } else { tab.webView.mouseUp(with: event) }
    }

    private func userClicks(_ tab: BrowserController, y: Double) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            try userEvent(type, tab, y: y)
            try await Task.sleep(for: .milliseconds(60))
        }
        MouseButtons.reported = nil
    }

    @Test func sayfaKendiligindenBaskaUygulamaAcamaz() async throws {
        let (tab, server, opened) = try await open("""
        <title>sayfa</title><a id=a href="mailto:a@example.com">a</a><iframe id=i src="about:blank"></iframe>
        <script>document.getElementById('i').src='bytedance://dispatch_message/';
        setTimeout(()=>{document.getElementById('a').click();location.href='mailto:b@example.com';window.open('mailto:c@example.com');document.title='bitti'},50)</script>
        """)
        defer { tab.teardown(); server.stop() }
        #expect(await eventually { tab.pageTitle == "bitti" })
        try await Task.sleep(for: .milliseconds(300))
        #expect(opened.urls == [])
        #expect(tab.loadError == nil && tab.currentURL == server.base + "/", "\(tab.currentURL ?? "")")
    }

    @Test func kullanicininTikladigiBaglantiUygulamasindaAcilir() async throws {
        let (tab, server, opened) = try await open(Self.page)
        defer { MouseButtons.reported = nil; tab.teardown(); server.stop() }
        try await userClicks(tab, y: 100)
        #expect(await eventually { opened.urls == ["mailto:a@example.com"] }, "\(opened.urls)")
        try await userClicks(tab, y: 300)
        #expect(await eventually { opened.urls == ["mailto:a@example.com", "mailto:b@example.com"] }, "\(opened.urls)")
        // Betiğin istediği adresi açacak uygulama yoksa macOS'in "uygulama yok" penceresi de çıkmaz.
        try await userClicks(tab, y: 500)
        try await Task.sleep(for: .milliseconds(300))
        #expect(opened.urls.count == 2)
        #expect(tab.pageTitle == "sayfa" && tab.loadError == nil)
    }

    /// Yeni pencere isteği ayrı bir yoldan gelir. `mailto:a@site`, `https://mailto:a@site` sayılıp siteye gidiliyordu.
    @Test(arguments: ["<button onclick=\"window.open('mailto:e@example.com')\">Aç</button>", "<a target=_blank href='mailto:e@example.com'>Aç</a>"])
    func yeniPencereIstegiBosSekmeBirakmaz(content: String) async throws {
        let server = try await PageServer(["/": .init(body: "<title>sayfa</title><style>a,button{display:block;width:100%;height:600px}</style>" + content)])
        let tabs = BrowserTabs(account: Account(name: "Deneme"), dataStore: .nonPersistent()), tab = tabs.selected, opened = Opened()
        defer { MouseButtons.reported = nil; tabs.teardown(); server.stop() }
        tab.openInOtherApp = { opened.urls.append($0.absoluteString) }
        _ = await tabs.runTool("navigate", arguments: ["url": server.base])
        _ = await tabs.runTool("click", arguments: ["text": "Aç"])
        #expect(opened.urls == [])
        try await userClicks(tab, y: 300)
        #expect(await eventually { opened.urls == ["mailto:e@example.com"] }, "\(opened.urls)")
        #expect(tabs.tabs.count == 1 && tab.currentURL == server.base + "/", "\(tab.currentURL ?? "")")
    }

    /// Kullanıcının tıklaması yalnızca tıkladığı sayfa içindir; ardından yüklenen sayfa onunla uygulama açamaz.
    @Test func tiklamaSonrakiSayfayaIzinVermez() async throws {
        let (tab, server, opened) = try await open("<title>sayfa</title><style>a{display:block;height:600px}</style><a href='/oteki'>git</a>")
        defer { MouseButtons.reported = nil; tab.teardown(); server.stop() }
        try await userClicks(tab, y: 300)
        #expect(await eventually { tab.pageTitle == "öteki" })
        try await Task.sleep(for: .milliseconds(300))
        #expect(opened.urls == [])
    }

    /// Düğme basılıyken sayfa değişirse basma eski sayfanındır; yeni sayfa ne o sırada ne de düğme bırakılınca uygulama açabilir.
    @Test func basiliDugmeSonrakiSayfayaIzinVermez() async throws {
        let (tab, server, opened) = try await open("<title>sayfa</title><style>a{display:block;height:600px}</style><a onmousedown=\"location.href='/oteki'\">git</a>")
        defer { MouseButtons.reported = nil; tab.teardown(); server.stop() }
        try userEvent(.leftMouseDown, tab, y: 300)
        #expect(await eventually { tab.pageTitle == "öteki" })
        try await Task.sleep(for: .milliseconds(300))
        #expect(tab.webView.isHeldByUser && opened.urls == [], "\(opened.urls)")
        try userEvent(.leftMouseUp, tab, y: 300)
        _ = try await tab.webView.evaluateJavaScript("location.href='mailto:f@example.com'; 1")
        try await Task.sleep(for: .milliseconds(300))
        #expect(opened.urls == [])
        // Yeni sayfaya yapılan tıklama yine geçerlidir.
        _ = try await tab.webView.evaluateJavaScript("document.documentElement.innerHTML = '<body><a href=\"mailto:g@example.com\" style=\"display:block;height:600px\">Posta</a>'; 1")
        try await userClicks(tab, y: 300)
        #expect(await eventually { opened.urls == ["mailto:g@example.com"] }, "\(opened.urls)")
    }

    @Test func claudeunTiklamasiUygulamaAcmaz() async throws {
        let (tab, server, opened) = try await open(Self.page)
        defer { tab.teardown(); server.stop() }
        _ = await tab.runTool("click", arguments: ["text": "Posta"])
        #expect(opened.urls == [])
        #expect(tab.console.contains { $0.hasPrefix("engellendi:") && $0.hasSuffix("mailto:") }, "\(tab.console)")
    }

    /// Karar artık Kokpit'te: tarayıcının kendi türleri eskisi gibi açılmalı.
    @Test func tarayicininKendiAdresleriAcilir() async throws {
        for scheme in ["http", "https", "about", "data", "blob"] { #expect(WKWebView.handlesURLScheme(scheme), "\(scheme)") }
        let (tab, server, opened) = try await open("""
        <title>sayfa</title><iframe srcdoc="<script>parent.geldi('srcdoc')</script>"></iframe><iframe id=b></iframe>
        <script>window.gelen=[];window.geldi=x=>gelen.push(x);document.getElementById('b').src=URL.createObjectURL(new Blob(["<script>parent.geldi('blob')<\\/script>"],{type:'text/html'}))</script>
        """)
        defer { tab.teardown(); server.stop() }
        #expect(await eventually { (try? await tab.webView.evaluateJavaScript("gelen.sort().join()") as? String) == "blob,srcdoc" })
        #expect(opened.urls == [])
    }
}
