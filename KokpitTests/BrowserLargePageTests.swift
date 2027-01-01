import AppKit
import Foundation
import Testing
import WebKit
@testable import Kokpit

private final class FixtureAnchor {}

/// Sayfadan pencereye doğru çıkan komutları tutar. Tam ekrandan çıkışı AppKit `NSWindow.doCommand(by:)` içinde yapar.
private final class CommandRecorder: NSView {
    var commands: [Selector] = []
    override func doCommand(by selector: Selector) { commands.append(selector) }
}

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

    /// Ölçeğin yuvarlama payı sayfaya yansırsa görüntü alanı bir piksel küçülür (1439 × 899) ve her genişlikte sayfa yeniden yerleşir.
    @Test func goruntuAlaniHerPanelGenisligindeTamdir() async throws {
        let window = showInPanel()
        defer { window.close(); tab.teardown() }
        for width in stride(from: 300, through: 1400, by: 1) {
            window.setContentSize(NSSize(width: width, height: 774))
            let size = tab.webView.frame.size
            #expect(size == BrowserViewport.desktopSize, "\(width) genişlikte \(size)")
        }
        window.setContentSize(NSSize(width: 584, height: 774))
        try await show("lazy-form")
        tab.stage.webView.frame = .zero
        window.setContentSize(NSSize(width: 585, height: 774))
        window.setContentSize(NSSize(width: 584, height: 774))
        _ = await run("snapshot")
        #expect(try await js("innerWidth + 'x' + innerHeight") == "1440x900")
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

    /// Claude'un panelsiz kullandığı sayfanın penceresi kenarlıksızdır: ekrana gelirse kullanıcı onu kapatamaz.
    /// AppKit bağlanan bir sistem kutusunda ya da uygulama geri gelince pencereyi öne getirmek ister.
    @Test func gizliSayfaPenceresiEkranaGelmez() async throws {
        defer { tab.teardown() }
        try await show("lazy-form")
        _ = await run("snapshot")
        let parking = try #require(tab.webView.window)
        parking.orderFront(nil)
        parking.makeKeyAndOrderFront(nil)
        parking.orderFrontRegardless()
        parking.order(.above, relativeTo: 0)
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 40), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.alphaValue = 0
        let answer = await withCheckedContinuation { done in
            parking.beginSheet(sheet) { done.resume(returning: $0) }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                parking.endSheet(sheet, returnCode: .OK)
            }
        }
        #expect(answer == .OK)
        // Sayfanın açtığı küçük pencere de ekrana bağlanmaz.
        let child = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 30), styleMask: [.borderless], backing: .buffered, defer: false)
        child.isReleasedWhenClosed = false
        parking.addChildWindow(child, ordered: .above)
        #expect(!child.isVisible && parking.childWindows?.isEmpty != false)
        // Kullanılırken kendini görünür bildirir; gerçek durum kullanım bitince okunur.
        #expect(try await js("document.visibilityState") == "visible")
        tab.stage.rest()
        #expect(!parking.isVisible && parking.alphaValue == 0 && parking.ignoresMouseEvents)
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

    /// Düğmenin gördüğü olaylar, basılı düğmelerle birlikte.
    private func recordButtons() async throws {
        try await show("menu-and-inputs")
        _ = try await tab.webView.evaluateJavaScript("""
        iz = []; for (const t of ['pointermove', 'pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click']) bos.addEventListener(t, e => { if (e.isTrusted) iz.push(t + e.buttons) }); 1
        """)
    }

    private static let cleanClick = "pointerdown1 mousedown1 pointerup0 mouseup0 click0"

    /// Kullanıcı başka bir yerde sürüklerken (düğme 1) ya da sağ düğmeyi tutarken (2) yapılan tıklama ve ondan sonraki de tamdır.
    @Test(arguments: [0, 1, 2]) func tiklamaGercekFareninDugmesindenEtkilenmez(held: Int) async throws {
        defer { MouseButtons.reported = nil; tab.teardown() }
        try await recordButtons()
        MouseButtons.reported = held
        for _ in 0..<2 {
            let result = await run("click", ["text": "Hiçbir şey yapmayan"])
            #expect(result.ok && !result.text.contains("basılı"), "\(result.text)")
        }
        // Gerçek durum yalnızca olay gönderilirken örtülür.
        #expect(NSEvent.pressedMouseButtons == held)
        MouseButtons.reported = nil
        let events = try #require(try await js("iz.filter(x => !x.startsWith('pointermove')).join(' ')"))
        #expect(events == Self.cleanClick + " " + Self.cleanClick, "\(events)")
        #expect(try await js("iz.filter(x => x.startsWith('pointermove')).every(x => x == 'pointermove0')") == "true")
    }

    /// Kullanıcı aynı sayfada metin seçiyorsa bırakması beklenir; uzun sürerse yanıtta söylenir.
    @Test func ayniSayfadaBasiliTutulurkenBeklerOlmazsaBildirir() async throws {
        defer { MouseButtons.reported = nil; tab.teardown() }
        try await recordButtons()
        func user(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: tab.webView.convert(NSPoint(x: 700, y: 700), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: tab.webView.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        MouseButtons.reported = 1
        tab.webView.mouseDown(with: try user(.leftMouseDown))
        let up = try user(.leftMouseUp)
        let release = Task {
            try await Task.sleep(for: .milliseconds(300))
            MouseButtons.reported = 0
            tab.webView.mouseUp(with: up)
        }
        let waited = await run("click", ["text": "Hiçbir şey yapmayan"])
        try await release.value
        #expect(waited.ok && !waited.text.contains("basılı"), "\(waited.text)")
        let events = try #require(try await js("iz.filter(x => !x.startsWith('pointermove')).join(' ')"))
        #expect(events == Self.cleanClick, "\(events)")

        MouseButtons.reported = 1
        tab.webView.mouseDown(with: try user(.leftMouseDown))
        let late = await run("click", ["text": "Hiçbir şey yapmayan"])
        #expect(late.ok && late.text.contains("basılı tutuyordu"), "\(late.text)")
        #expect(try #require(try await js("iz.join(' ')")).hasSuffix("click0"))
        // Sürükle bırakta bırakma sayfaya hiç gelmez; düğme kalkınca yine de beklenmez.
        MouseButtons.reported = 0
        #expect(await eventually { !tab.webView.isHeldByUser })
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

    /// Basınca donan sayfa farenin bırakılmasını geç alır; menünün katmanı ondan önce geri konursa seçim kaybolur.
    @Test func donanSayfadaMenuSecimiKaybolmaz() async throws {
        defer { tab.teardown() }
        try await show("menu-and-inputs")
        #expect(await run("click", ["text": "Tarih aralığı"]).ok)
        _ = try await tab.webView.evaluateJavaScript("buay.onmousedown = () => { const s = performance.now(); while (performance.now() - s < 700); }; 1")
        let picked = await run("click", ["role": "menuitemradio", "name": "Bu ay"])
        #expect(picked.ok && !picked.text.contains("Değişiklik: yok"), "\(picked.text)")
        #expect(try await js("secilen") == "Bu ay")
        #expect(try await js("arka.style.pointerEvents") == "")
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
        <iframe id=f style="margin-left:900px;width:300px;height:300px" srcdoc="<div style='height:500px'></div><button onclick='parent.yer=event.isTrusted'>Çerçevedeki</button>"></iframe><script>yer=''</script>
        """)
        try #require(await eventually { await run("snapshot").text.contains("Çerçevedeki") })
        let result = await run("click", ["text": "Çerçevedeki"])
        #expect(result.ok, "\(result.text)")
        #expect(try await js("yer") == "true", "\(result.text)")
        #expect(tab.webView.window === window && window.firstResponder === typing)
    }

    // MARK: Yazma ve tuşlar

    @Test func yazilanDenetimliAlanaVeTaslagaIsler() async throws {
        defer { tab.teardown() }
        try await show("menu-and-inputs")
        let budget = await run("type_text", ["selector": "#butce", "text": "250"])
        #expect(budget.ok && budget.text.contains("değer=\"250\""), "\(budget.text)")
        #expect(try await js("butce.value + '|' + butceDurum.textContent") == "250|250")
        // Alandan çıkınca kaydedilen taslak ek tuş gerektirmez.
        #expect(await run("type_text", ["selector": "#ad", "text": "Şubat İğdır"]).ok)
        #expect(try await js("kayit.textContent") == "Şubat İğdır")
        #expect(await run("type_text", ["name": "Mesaj", "text": "Merhaba"]).ok)
        #expect(try await js("gonder.disabled + sohbet.textContent") == "falseMerhaba")
        #expect(await run("type_text", ["name": "Mesaj", "text": ""]).ok)
        #expect(try await js("sohbet.textContent.trim()") == "")
    }

    @Test func tusSonrasiYeniDegerBildirilir() async throws {
        defer { tab.teardown() }
        try await show("menu-and-inputs")
        #expect(await run("press_key", ["selector": "#butce", "key": "Meta+a"]).ok)
        for (key, value) in [("2", "2"), ("5", "25"), ("0", "250")] {
            let result = await run("press_key", ["key": key])
            #expect(result.text.contains("değer=\"\(value)\""), "\(result.text)")
            #expect(result.text.components(separatedBy: "değer=").count == 2, "eski değer de yazılmış: \(result.text)")
        }
    }

    @Test func uzunVeCokSatirliMetinEksiksizYazilirEnterBasilmaz() async throws {
        defer { tab.teardown() }
        try await show(html: """
        <title>sayfa</title><textarea id=t></textarea><div id=d contenteditable role=textbox aria-label=Not></div>
        <script>enter=0;addEventListener('keydown',e=>{if(e.key=='Enter')enter++},true)</script>
        """)
        let long = String(repeating: "Şubat ayı kampanyası, 250 ₺. ", count: 30) + "son"
        #expect(await run("type_text", ["selector": "#t", "text": "bir\niki\n\n" + long]).ok)
        #expect(try await js("t.value") == "bir\niki\n\n" + long)
        #expect(await run("type_text", ["selector": "#d", "text": "bir\niki"]).ok)
        #expect(try await js("d.innerText.trim().split(/\\n+/).join('|')") == "bir|iki")
        #expect(try await js("enter") == "0")
    }

    @Test func dogrudanAtamaYalnizIstenincedirVeDegeriReddedenAlanBildirilir() async throws {
        defer { tab.teardown() }
        try await show(html: """
        <title>sayfa</title><input id=a value=x><input id=k aria-label=Kilitli value=sabit><input type=date id=g><script>tus=0;addEventListener('keydown',()=>tus++,true);
        girdi=0;a.oninput=()=>girdi++;k.oninput=()=>{k.value='sabit'}</script>
        """)
        #expect(await run("type_text", ["selector": "#a", "text": "atanan", "mode": "set"]).ok)
        #expect(try await js("a.value + tus + girdi") == "atanan01")
        let refused = await run("type_text", ["selector": "#k", "text": "yeni"])
        #expect(!refused.ok && refused.text.contains("kabul etmedi") && refused.text.contains("sabit"), "\(refused.text)")
        #expect(await run("type_text", ["selector": "#g", "text": "2026-12-24"]).text.contains("doğrudan atandı"))
        #expect(try await js("g.value") == "2026-12-24")
        #expect(await !run("type_text", ["selector": "#a", "text": "x", "mode": "yapıştır"]).ok)
    }

    /// Öneri listesi açıkken alandan çıkılırsa liste kapanır; kapalıyken çıkılır ve sonraki tuş yine o alana gider.
    @Test func oneriListesiAcikkenAlandanCikilmaz() async throws {
        defer { tab.teardown() }
        try await show(html: """
        <title>sayfa</title><input id=y role=combobox aria-label=Yer aria-controls=l><ul id=l role=listbox hidden><li role=option>Türkiye</li></ul><input id=s aria-label=Ara>
        <script>secilen='';y.oninput=()=>{l.hidden=false};y.onblur=()=>{l.hidden=true};l.onmousedown=e=>e.preventDefault();l.onclick=()=>{y.value=secilen='Türkiye';l.hidden=true};
        aranan='';s.onkeydown=e=>{if(e.key=='Enter')aranan=s.value}</script>
        """)
        let typed = await run("type_text", ["name": "Yer", "text": "tür"])
        #expect(typed.ok && typed.text.contains("öneri listesi açık"), "\(typed.text)")
        #expect(await run("click", ["role": "option", "name": "Türkiye"]).ok)
        #expect(try await js("secilen") == "Türkiye")
        #expect(await run("type_text", ["name": "Ara", "text": "kampanya"]).ok)
        #expect(try await js("document.activeElement === document.body") == "true")
        #expect(await run("press_key", ["key": "Enter"]).ok)
        #expect(try await js("aranan") == "kampanya")
    }

    /// WebKit sayfanın işlemediği tuşu uygulamaya geri verir; kullanıcının terminaline ulaşmamalı.
    @Test func sayfaninIslemedigiTusUygulamayaSizmaz() async throws {
        let window = showInPanel()
        defer { window.close(); tab.teardown() }
        try await show(html: "<title>sayfa</title><button id=b>Boş</button>")
        let before = KeyGuard.shared.stopped
        #expect(await run("press_key", ["selector": "#b", "key": "Escape"]).ok)
        #expect(KeyGuard.shared.stopped > before)
        // Başkasının tuşu durdurulmaz.
        let typed = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, characters: "\u{1B}",
                                                  charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
        let stopped = KeyGuard.shared.stopped
        NSApp.sendEvent(typed)
        #expect(KeyGuard.shared.stopped == stopped)
    }

    /// WebKit tuşun komutunu da yukarı iletir; Esc'inki pencereye varırsa pencere tam ekrandan çıkar.
    @Test func sayfaninIslemedigiTusunKomutuPencereyeUlasmaz() async throws {
        let window = showInPanel(), page = try #require(window.contentView), above = CommandRecorder()
        defer { window.close(); tab.teardown() }
        window.contentView = above
        above.addSubview(page)
        try await show(html: "<title>sayfa</title><button id=b>Boş</button><script>tus='';b.onkeydown=e=>{tus+=e.key+' '}</script>")
        for key in ["Escape", "ArrowUp", "PageDown"] { #expect(await run("press_key", ["selector": "#b", "key": key]).ok) }
        #expect(try await js("tus") == "Escape ArrowUp PageDown ")
        #expect(above.commands.isEmpty)
        // Komut yutulmaz: sayfa tuşun olağan işini yine yapar.
        try await show(html: "<title>sayfa</title><input id=a><input id=c><div style='height:5000px'></div><dialog id=d><button>Tamam</button></dialog>")
        #expect(await run("press_key", ["selector": "#a", "key": "Tab"]).ok)
        #expect(try await js("document.activeElement.id") == "c")
        #expect(try await js("document.activeElement.blur() || 1") == "1")
        #expect(await run("press_key", ["key": "PageDown"]).ok)
        #expect(await eventually { (try? await js("scrollY > 0")) == "true" })
        #expect(try await js("d.showModal() || 1") == "1")
        #expect(await run("press_key", ["key": "Escape"]).ok)
        #expect(try await js("d.open") == "false")
        #expect(above.commands.isEmpty)
        // Kullanıcının kendi Esc'i macOS'teki gibi davranır.
        let typed = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                                                  isARepeat: false, keyCode: 53))
        tab.webView.keyDown(with: typed)
        #expect(await eventually { above.commands.contains(#selector(NSResponder.cancelOperation(_:))) })
    }

    /// Kullanıcının panosu değiştirilmez; içeriği de test çıktısına yazılmaz.
    @Test func metaVGercekPanoyuYapistirir() async throws {
        defer { tab.teardown() }
        try await show(html: "<title>sayfa</title><textarea id=t></textarea><script>olay='';t.onpaste=e=>{olay+=e.isTrusted}</script>")
        #expect(await run("press_key", ["selector": "#t", "key": "Meta+v"]).ok)
        #expect(try await js("olay") == "true")
        if let text = NSPasteboard.general.string(forType: .string), !text.isEmpty, text.count < 10_000 {
            let lines = { (text: String) in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") }
            let pasted = try #require(try await tab.webView.evaluateJavaScript("t.value") as? String)
            // WebKit, metin kutusuna yapıştırırken panodaki metnin en sonundaki satır sonunu atar.
            let isSame = pasted == lines(text) || pasted + "\n" == lines(text)
            #expect(isSame, "yapıştırılan metin panodakiyle aynı değil")
        }
    }

    @Test func ayniAndaGelenYazmalarKarismaz() async throws {
        defer { tab.teardown() }
        try await show(html: "<title>sayfa</title><input id=a><input id=b>")
        // Sayfa uyanıkken iki çağrı da beklemeden başlar.
        _ = await run("snapshot")
        async let first = run("type_text", ["selector": "#a", "text": "birinci alan"])
        async let second = run("type_text", ["selector": "#b", "text": "ikinci alan"])
        let results = await [first, second]
        #expect(results[0].ok && results[1].ok)
        #expect(try await js("a.value + '|' + b.value") == "birinci alan|ikinci alan")
    }

    // MARK: Listeleme

    @Test func tablodakiKutularListelenirVeSecilir() async throws {
        defer { tab.teardown() }
        try await show("campaign-table")
        let text = await run("snapshot").text
        #expect(text.contains("Tüm kampanyaları seçin") && text.contains("Ayrıntı") && text.contains("En alttaki"), "\(text)")
        for (row, check) in [("Türkiye Yaz", "k1.checked"), ("Almanya Kış", "k2.checked"), ("Fransa Bahar", "secili === 'k3'"), ("İtalya Güz", "k4.checked")] {
            let result = await run("click", ["ref": try ref(text, row)])
            #expect(result.ok, "\(result.text)")
            #expect(try await js(check) == "true", "\(row)")
        }
        #expect(await run("snapshot", ["filter": "almanya"]).text.contains("(checked)"))
        #expect(text.contains("\"En alttaki\"") && text.contains("görüntü alanı dışında"))
        #expect(await !run("snapshot", ["include_offscreen": false]).text.contains("En alttaki"))
        // Sanal liste satırı başka kampanyaya verince eski ref yanlış satırı seçmez.
        let id = try ref(text, "Türkiye Yaz")
        _ = try await js("k1.closest('[role=row]').lastElementChild.textContent = 'Başka Kampanya'")
        #expect(await run("click", ["ref": id]).text.contains("Başka Kampanya"))
        #expect(try await js("k1.checked") == "true")
    }

    @Test func golgeVeCerceveIcindekiKutularDaListelenir() async throws {
        defer { tab.teardown() }
        try await show(html: """
        <title>sayfa</title><x-tablo></x-tablo><iframe srcdoc="<div role=row><span style='cursor:pointer;display:inline-block;width:16px;height:16px' onclick='parent.cerceve=1'></span> Çerçeve satırı</div>"></iframe>
        <script>golge=cerceve=0;const k=document.querySelector('x-tablo').attachShadow({mode:'open'});const s=document.createElement('div'),b=document.createElement('i');
        b.style='cursor:pointer;display:inline-block;width:16px;height:16px';b.onclick=()=>golge=1;s.append(b,' Gölge satırı');k.append(s)</script>
        """)
        try #require(await eventually { await run("snapshot").text.contains("Çerçeve satırı") })
        let text = await run("snapshot").text
        for row in ["Gölge satırı", "Çerçeve satırı"] { #expect(await run("click", ["ref": try ref(text, row)]).ok) }
        #expect(try await js("golge + cerceve") == "2")
    }

    // MARK: Teşhis

    @Test func incelemeHerSitedeSaltOkunurCalisir() async throws {
        defer { tab.teardown() }
        try await show("lazy-form")
        let overview = await run("inspect")
        for part in ["\"gorunurluk\": \"visible\"", "<div#form>", "1440"] { #expect(overview.text.contains(part), "\(part) yok:\n\(overview.text)") }
        #expect(await run("inspect", ["selector": "#form"]).text.contains("\"overflowY\": \"auto\""))
        try await show(html: """
        <title>sayfa</title><form id=f><input type=password value=cokgizli><input type=hidden name=x value=anahtar123><a href="/a?oturum=gizli456">Bağ</a><button data-token=gizli789>Tamam</button></form>
        """)
        let before = try await js("document.documentElement.outerHTML")
        let form = await run("inspect", ["selector": "#f", "html": true])
        #expect(form.ok && form.text.contains("Tamam"), "\(form.text)")
        for secret in ["cokgizli", "anahtar123", "gizli456", "gizli789"] { #expect(!form.text.contains(secret), "\(secret)") }
        #expect(try await js("document.documentElement.outerHTML") == before)
        #expect(await !run("evaluate_js", ["script": "return 1"]).ok)
    }

    /// Tarayıcıda içerik engelleyici yok: reklam adresli kaynak yüklenir, reklam sınıflı öğe gizlenmez.
    @Test func reklamAdresleriVeOgeleriEngellenmez() async throws {
        let server = try await PageServer([
            "/": .init(body: "<title>k</title><div id=b class='adsbox ad-banner text-ad' style='height:20px'>x</div><script src='/pagead/js/adsbygoogle.js?ad_unit=1'></script>"),
            "/pagead/js/adsbygoogle.js": .init(body: "yuklendi = 1", type: "text/javascript"),
        ])
        defer { tab.teardown(); server.stop() }
        #expect(await run("navigate", ["url": server.base]).ok)
        #expect(try await js("yuklendi + ' ' + b.offsetHeight") == "1 20")
    }
}
