import AppKit
import Foundation
import Testing
import WebKit
@testable import Kokpit

private final class FixtureAnchor {}

/// Büyük tek sayfalık uygulamalarda (reklam yöneticileri, mağaza konsolları) işi yarıda bırakan davranışlar. Sayfalar `Fixtures/`
/// içindedir; araçlar gerçek WebKit'te, panel kapalıyken ve dar panelde sınanır.
@MainActor
@Suite("Büyük sayfalarda tarayıcı araçları")
struct BrowserLargePageTests {
    let tab = makeTab()

    func show(_ fixture: String) async throws {
        let url = try #require(Bundle(for: FixtureAnchor.self).url(forResource: fixture, withExtension: "html"))
        try await show(html: try String(contentsOf: url, encoding: .utf8))
    }

    func show(html: String) async throws {
        tab.webView.setFrameSize(NSSize(width: 583, height: 774))
        tab.webView.loadHTMLString(html, baseURL: URL(string: "https://ornek.invalid/"))
        try #require(await eventually { tab.webView.title == "sayfa" && !tab.webView.isLoading })
    }

    func run(_ name: String, _ arguments: [String: Any] = [:]) async -> (ok: Bool, text: String) {
        switch await tab.runTool(name, arguments: arguments) {
        case .text(let text): (true, text)
        case .failure(let text): (false, text)
        case .image: (true, "")
        }
    }

    func js(_ code: String) async throws -> String? { try await tab.webView.evaluateJavaScript("String(\(code))") as? String }

    func ref(_ text: String, _ label: String) throws -> String {
        let line = try #require(text.split(separator: "\n").first { $0.contains(label) }, "\(label) yok:\n\(text)")
        return String(try #require(line.firstMatch(of: /\[ref=(\w+)\]/)).1)
    }

    // MARK: Görüntü alanı ve görünürlük

    @Test func panelKapaliykenSayfaMasaustuBoyutundaVeGorunur() async throws {
        defer { tab.teardown() }
        try await show("lazy-form")
        _ = await run("snapshot")
        #expect(try await js("innerWidth + 'x' + innerHeight") == "1440x900")
        #expect(try await js("document.visibilityState") == "visible")
        let before = try #require(Int(try await js("kare") ?? ""))
        try await Task.sleep(for: .milliseconds(500))
        #expect(try #require(Int(try await js("kare") ?? "")) > before + 5)
    }

    /// Sayfayı 583 × 774'lük panelde gösterir. Pencere ekranın dışındadır; macOS onu görünmez bildirir.
    private func showInPanel(_ size: NSSize = NSSize(width: 583, height: 774)) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = BrowserHostView(stage: tab.stage)
        window.orderBack(nil)
        return window
    }

    @Test func darPanelSayfayiKucultupGosterirBoyutunuDegistirmez() async throws {
        let window = showInPanel()
        defer { window.close(); tab.teardown() }
        try await show("lazy-form")
        tab.stage.webView.frame = .zero
        window.setContentSize(NSSize(width: 583, height: 700))
        _ = await run("snapshot")
        #expect(tab.webView.window === window && !window.occlusionState.contains(.visible))
        #expect(try await js("innerWidth + 'x' + innerHeight + document.visibilityState") == "1440x900visible")
        #expect(abs(tab.stage.scale - 583.0 / 1440) < 0.001)
        #expect(tab.webView.convert(tab.webView.bounds, to: nil).width.rounded() == 583)
        // Panel genişleyince sayfa yeniden yerleşmez; panelden büyükse onu doldurur.
        window.setContentSize(NSSize(width: 800, height: 700))
        #expect(tab.stage.size == BrowserViewport.desktopSize)
        window.setContentSize(NSSize(width: 1600, height: 1000))
        #expect(tab.stage.size == NSSize(width: 1600, height: 1000) && tab.stage.scale == 1)
    }

    @Test func panelKapanincaSayfaGorunurKalirAcilincaDoner() async throws {
        let window = showInPanel()
        defer { window.close(); tab.teardown() }
        try await show("lazy-form")
        _ = await run("snapshot")
        let host = try #require(window.contentView)
        window.contentView = NSView()
        #expect(tab.webView.window != nil && tab.webView.window !== window && tab.stage.visibleWindow == nil)
        _ = await run("snapshot")
        // WebKit odağı sayfaya eşzamansız bildirir.
        #expect(await eventually { (try? await js("innerWidth + document.visibilityState + document.hasFocus()")) == "1440visibletrue" })
        window.contentView = host
        #expect(tab.webView.window === window)
        // Kullanım bitince WebKit'in kısması geri gelir.
        tab.stage.rest()
        #expect(await eventually { (try? await js("document.visibilityState")) == "hidden" })
    }

    @Test func ekranGoruntusuGoruntuAlaninaBirebirdir() async throws {
        defer { tab.teardown() }
        try await show("campaign-table")
        guard case .image(let data, let note) = await tab.runTool("screenshot", arguments: [:]) else { Issue.record("görüntü yok"); return }
        let bitmap = try #require(NSBitmapImageRep(data: data))
        #expect(bitmap.pixelsWide == 1440 && bitmap.pixelsHigh == 900 && note?.contains("1440 × 900") == true)
        // Konumlar aynı birimde: ilk satır kutusunun kenarı görüntüde sayfanın bildirdiği yerdedir.
        let spot = try #require(try await js("(r => (r.left + 0.5) + ' ' + (r.top + 8))(k3.getBoundingClientRect())")).split(separator: " ").compactMap { Double($0) }
        let inside = try #require(bitmap.colorAt(x: Int(spot[0]), y: Int(spot[1]))), outside = try #require(bitmap.colorAt(x: Int(spot[0]) + 5, y: Int(spot[1])))
        #expect(inside.brightnessComponent < 0.5 && outside.brightnessComponent > 0.9)
    }

    @Test func goruntuAlaniAraclaAyarlanir() async throws {
        let tabs = BrowserTabs(account: Account(name: "Deneme"), dataStore: .nonPersistent())
        defer { tabs.teardown() }
        func size(_ arguments: [String: Any]) async -> String {
            switch await tabs.runTool("viewport", arguments: arguments) { case .text(let text), .failure(let text): text; case .image: "" }
        }
        #expect(await size([:]).contains("1440 × 900"))
        #expect(await size(["width": 1280, "height": 720]).contains("1280 × 720"))
        #expect(tabs.newTab().stage.viewport == .fixed(width: 1280, height: 720))
        #expect(await size(["width": 100]).contains("320–2560"))
        #expect(await size(["preset": "desktop"]).contains("1440 × 900"))
        #expect(try !JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)).browserFitsPanel)
    }

    // MARK: Kaydırma ve sonradan oluşan bölümler

    @Test func icKapKayarVeSonradanOlusanBolumlerListelenir() async throws {
        defer { tab.teardown() }
        try await show("lazy-form")
        let id = try ref(await run("snapshot").text, "Reklam Seti Adı")
        // Öğenin en yakın atası yalnızca yana kayar; aşağı kaydırma onu değil formu oynatmalı.
        let first = await run("scroll", ["ref": id, "direction": "down", "amount": 700])
        #expect(first.ok && first.text.contains("#form") && first.text.contains("700/"), "\(first.text)")
        #expect(try await js("form.scrollTop") == "700")
        _ = await run("scroll", ["ref": id, "direction": "down", "amount": 5000])
        let text = await run("snapshot").text
        for name in ["Uygulama seç", "Dil seç"] { #expect(text.contains(name), "\(name) yok:\n\(text)") }
        let end = await run("scroll", ["ref": id, "direction": "down"])
        #expect(end.text.contains("sonunda"), "\(end.text)")
    }

    @Test func tekerlekGercekOlayGonderir() async throws {
        defer { tab.teardown() }
        try await show("lazy-form")
        let result = await run("scroll", ["text": "Reklam Seti Adı", "direction": "down", "amount": 300, "wheel": true])
        #expect(result.ok && result.text.contains("#form"), "\(result.text)")
        #expect(try await js("tekerlek > 0 && form.scrollTop > 0") == "true")
    }

    // MARK: Tıklama

    @Test func gercekBasmaBekleyenDugmeCalisirVeDegisiklikBildirilir() async throws {
        defer { tab.teardown() }
        try await show("menu-and-inputs")
        let result = await run("click", ["text": "Çoğalt"])
        #expect(try await js("kopya") == "1")
        #expect(result.ok && result.text.contains("DOM değişikliği"), "\(result.text)")
    }

    @Test func tiklamaSirasiGercektirVeEtkisizTiklamaAyirtEdilir() async throws {
        defer { tab.teardown() }
        try await show("menu-and-inputs")
        let result = await run("click", ["text": "Hiçbir şey yapmayan"])
        let events = try #require(try await js("olaylar.join(' ')"))
        #expect(events.contains("pointermove+") && events.hasSuffix("pointerdown+ mousedown+ pointerup+ mouseup+ click+"), "\(events)")
        #expect(result.ok && result.text.contains("Değişiklik: yok"), "\(result.text)")
    }

    @Test func menununKendiSaydamKatmaniTiklamayiEngellemez() async throws {
        defer { tab.teardown() }
        try await show("menu-and-inputs")
        #expect(await run("click", ["text": "Tarih aralığı"]).ok)
        let picked = await run("click", ["role": "menuitemradio", "name": "Bu ay"])
        #expect(picked.ok, "\(picked.text)")
        #expect(try await js("secilen") == "Bu ay")
        // Menünün dışındaki öğe için katman gerçek bir engeldir.
        _ = await run("click", ["text": "Tarih aralığı"])
        let outside = await run("click", ["text": "Çoğalt"])
        #expect(!outside.ok && outside.text.contains("kapatıyor"), "\(outside.text)")
        #expect(try await js("kopya") == "0")
    }

    /// Dar panelde küçültülmüş sayfada ve çerçevenin içinde de tıklama öğenin tam üstüne gelir; kullanıcının yazdığı yer odakta kalır.
    @Test func kucultulmusSayfadaTiklamaYerineGelirOdagiCalmaz() async throws {
        let window = showInPanel(), host = try #require(window.contentView)
        let box = NSView(frame: host.frame), typing = NSTextView(frame: NSRect(x: 0, y: 0, width: 50, height: 20))
        window.contentView = box
        host.frame = box.bounds
        box.addSubview(host)
        box.addSubview(typing)
        window.makeFirstResponder(typing)
        defer { window.close(); tab.teardown() }
        try await show(html: """
        <title>sayfa</title><body style="margin:0"><div style="height:1500px"></div>
        <iframe id=f style="margin-left:900px;width:300px;height:300px" srcdoc="<div style='height:500px'></div><button onclick='parent.yer=event.clientX+event.isTrusted'>Çerçevedeki</button>"></iframe><script>yer=''</script>
        """)
        try #require(await eventually { await run("snapshot").text.contains("Çerçevedeki") })
        let result = await run("click", ["text": "Çerçevedeki"])
        #expect(result.ok, "\(result.text)")
        #expect(try await js("yer")?.hasSuffix("true") == true)
        #expect(tab.webView.window === window && window.firstResponder === typing)
    }
}
