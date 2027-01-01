import Foundation
import Testing
import WebKit
@testable import Kokpit

/// Araçlar gerçek WebKit'te, bellek içi sayfalarla sınanır. Sayfalar Google konsolları gibi Trusted Types zorunlu kılar.
@MainActor
@Suite("Tarayıcı araçları")
struct BrowserToolTests {
    private let tab = makeTab()

    private func show(_ body: String) async throws {
        let html = "<meta http-equiv=\"Content-Security-Policy\" content=\"require-trusted-types-for 'script'\"><title>sayfa</title><body>\(body)"
        tab.webView.setFrameSize(NSSize(width: 1000, height: 700))
        tab.webView.loadHTMLString(html, baseURL: URL(string: "https://ornek.invalid/"))
        try #require(await eventually { tab.webView.title == "sayfa" && !tab.webView.isLoading })
    }

    private func run(_ name: String, _ arguments: [String: Any] = [:]) async -> (ok: Bool, text: String) {
        switch await tab.runTool(name, arguments: arguments) {
        case .text(let text): (true, text)
        case .failure(let text): (false, text)
        case .image: (true, "")
        }
    }

    private func js(_ code: String) async throws -> String? { try await tab.webView.evaluateJavaScript("String(\(code))") as? String }

    private func ref(_ text: String, _ label: String) throws -> String {
        let line = try #require(text.split(separator: "\n").first { $0.contains(label) }, "\(label) yok:\n\(text)")
        return String(try #require(line.firstMatch(of: /\[ref=(\w+)\]/)).1)
    }

    private static let accounts = """
    <ul>
      <li onclick="secilen='1112223333'" style="cursor:pointer"><span>Deneme Hesabı</span> <span>111-222-3333</span></li>
      <li onclick="secilen='8207812691'" style="cursor:pointer"><span>Örnek Oyun</span> <span>820-781-2691</span></li>
      <li onclick="secilen='4445556666'" style="cursor:pointer"><span>Yönetici</span> <span>444-555-6666</span></li>
    </ul><script>secilen=''</script>
    """

    // MARK: Tıklama

    @Test func gorunenMetinleDogruSatiraTiklanirVeNeyeTiklandigiDoner() async throws {
        defer { tab.teardown() }
        try await show(Self.accounts)
        for text in ["Örnek Oyun", "820-781-2691", "örnek oyun 820-781-2691"] {
            _ = try await js("secilen=''")
            let result = await run("click", ["text": text])
            #expect(result.ok && result.text.contains("listitem \"Örnek Oyun 820-781-2691\""), "\(result.text)")
            #expect(try await js("secilen") == "8207812691")
        }
    }

    @Test func birdenCokEslesmedeTiklanmazAdaylarListelenir() async throws {
        defer { tab.teardown() }
        try await show(Self.accounts + "<ul><li onclick=\"secilen='eski'\">Örnek Oyun (eski) 999-000-1111</li></ul>")
        let result = await run("click", ["text": "Örnek Oyun"])
        #expect(!result.ok)
        #expect(result.text.contains("2 öğe eşleşti") && result.text.contains("820-781-2691") && result.text.contains("999-000-1111"))
        #expect(try await js("secilen") == "")
        // Aday listesindeki ref doğru satırı açar.
        let picked = await run("click", ["ref": try ref(result.text, "820-781-2691")])
        #expect(picked.ok)
        #expect(try await js("secilen") == "8207812691")
    }

    @Test func rolVeAdlaTiklamaTekEslesmeIster() async throws {
        defer { tab.teardown() }
        try await show("<button onclick=\"n='a'\" aria-label='Kaydet'>✓</button><button onclick=\"n='b'\">Kaydet ve çık</button><a href='#x' onclick=\"n='c'\">Kaydet</a><script>n=''</script>")
        #expect(await !run("click", ["role": "button", "name": "Kaydet"]).ok)
        #expect(try await js("n") == "")
        #expect(await run("click", ["role": "button", "name": "Kaydet", "exact": true]).ok)
        #expect(try await js("n") == "a")
        #expect(await run("click", ["role": "link", "name": "Kaydet"]).ok)
        #expect(try await js("n") == "c")
        #expect(await !run("click", ["role": "button", "name": "Yayınla"]).ok)
        #expect(await !run("click").ok)
    }

    @Test func seciciIleTiklamaEskisiGibiIlkEslesmeyiKullanir() async throws {
        defer { tab.teardown() }
        try await show("<button class=k onclick=\"n='ilk'\">Bir</button><button class=k onclick=\"n='iki'\">İki</button><script>n=''</script>")
        let result = await run("click", ["selector": ".k"])
        #expect(result.ok && result.text.hasPrefix("Tıklandı: button \"Bir\"") && result.text.contains("2 öğe eşleşti"))
        #expect(try await js("n") == "ilk")
        #expect(await run("click", ["selector": "#yok"]).text.contains("Öğe bulunamadı: #yok"))
    }

    /// Sanal listeler aynı öğeyi başka satır için yeniden kullanır; eski ref başka hesaba tıklamamalı.
    @Test func icerigiDegisenYaDaKaybolanRefReddedilir() async throws {
        defer { tab.teardown() }
        try await show("<button id=b onclick=\"n++\">Örnek Oyun</button><script>n=0</script>")
        let id = try ref(await run("snapshot").text, "Örnek Oyun")
        _ = try await js("b.textContent='Başka Hesap'")
        let changed = await run("click", ["ref": id])
        #expect(!changed.ok && changed.text.contains("Başka Hesap"))
        _ = try await js("b.remove()")
        #expect(await !run("click", ["ref": id]).ok)
        #expect(try await js("n") == "0")
        // Önceki sayfanın referansı yeni sayfada geçmez.
        try await show("<title>sayfa</title><button onclick=\"n=1\">Örnek Oyun</button><script>n=0</script>")
        _ = await run("snapshot")
        #expect(await !run("click", ["ref": id]).ok)
        #expect(try await js("n") == "0")
    }

    @Test func kapaliVeDevreDisiOgeyeDokunulmaz() async throws {
        defer { tab.teardown() }
        try await show("<button onclick=\"n++\">Sil</button><button disabled>Yayınla</button><div role=dialog aria-label='Onay' style='position:fixed;inset:0;background:#fff'>Emin misin?</div><script>n=0</script>")
        let covered = await run("click", ["text": "Sil"])
        #expect(!covered.ok && covered.text.contains("Onay"), "\(covered.text)")
        #expect(try await js("n") == "0")
        #expect(await run("click", ["text": "Yayınla"]).text.contains("devre dışı"))
    }

    // MARK: Yazma ve tuşlar

    @Test func yazilanDegerVeEtiketDonerParolaGosterilmez() async throws {
        defer { tab.teardown() }
        try await show("""
        <form onsubmit="gonderildi=ad.value;return false"><label>Kampanya adı <input id=ad value=eski></label><input type=password aria-label=Parola id=p>
        <button>Gönder</button></form><div contenteditable role=textbox aria-label=Not id=not>eski</div><script>gonderildi='';olay=[];ad.oninput=e=>olay.push(e.inputType)</script>
        """)
        let typed = await run("type_text", ["selector": "#ad", "text": "Türkiye", "submit": true])
        #expect(typed.ok && typed.text.contains("textbox \"Kampanya adı\"") && typed.text.contains("değer=\"Türkiye\""), "\(typed.text)")
        #expect(try await js("gonderildi") == "Türkiye")
        // Her harf ayrı bir gerçek girdidir.
        #expect(try await js("olay.join()") == Array(repeating: "insertText", count: 7).joined(separator: ","))
        let secret = await run("type_text", ["role": "textbox", "name": "Parola", "text": "cokgizli"])
        #expect(secret.ok && !secret.text.contains("cokgizli"))
        #expect(await !run("snapshot").text.contains("cokgizli"))
        #expect(await run("type_text", ["name": "Not", "text": "yeni"]).ok)
        #expect(try await js("document.getElementById('not').innerText") == "yeni")
        #expect(await !run("type_text", ["selector": "button", "text": "x"]).ok)
    }

    @Test func tuslarSayfayaVeVarsayilanDavranisaUlasir() async throws {
        defer { tab.teardown() }
        try await show("""
        <form onsubmit="g++;return false"><input id=a><input id=b><button>Gönder</button></form><div id=m tabindex=0>menü</div>
        <script>g=0;tus=[];m.onkeydown=e=>{tus.push(e.key+e.keyCode+(e.shiftKey?'s':''));e.preventDefault()}</script>
        """)
        _ = await run("press_key", ["selector": "#a", "key": "x"])
        _ = await run("press_key", ["key": "y"])
        _ = await run("press_key", ["key": "Backspace"])
        #expect(try await js("a.value") == "x")
        let tabbed = await run("press_key", ["key": "Tab"])
        #expect(tabbed.ok && tabbed.text.contains("odak: textbox"))
        #expect(try await js("document.activeElement.id") == "b")
        _ = await run("press_key", ["key": "Enter"])
        #expect(try await js("g") == "1")
        _ = await run("press_key", ["selector": "#m", "key": "ArrowDown"])
        _ = await run("press_key", ["key": "Shift+Tab"])
        #expect(try await js("tus.join()") == "ArrowDown40,Tab9s")
        #expect(await !run("press_key", ["key": "Zıpla"]).ok)
    }

    // MARK: Okuma, kaydırma, bekleme

    @Test func snapshotOgeleriRolAdDegerVeRefIleListeler() async throws {
        defer { tab.teardown() }
        try await show("""
        <h1>Kampanyalar</h1><button aria-expanded=false>Oluştur</button><label>Bütçe <input value=50></label><label><input type=checkbox checked> Arama ağı</label>
        <button style='display:none'>Gizli</button><div onclick='1'>Satır</div><div onclick='1'><button>Sarılı</button></div><x-kutu></x-kutu><iframe srcdoc="<button>Çerçevede</button>"></iframe>
        <script>document.querySelector('x-kutu').attachShadow({mode:'open'}).append(Object.assign(document.createElement('button'),{textContent:'Gölgede',onclick(){golge=1}}));golge=0</script>
        """)
        let text = await run("snapshot").text
        for part in ["heading \"Kampanyalar\"", "button \"Oluştur\" [ref=", "(collapsed)", "textbox \"Bütçe\"", "değer=\"50\"", "checkbox \"Arama ağı\"", "(checked)", "element \"Satır\"", "\"Çerçevede\"", "\"Gölgede\""] {
            #expect(text.contains(part), "\(part) yok:\n\(text)")
        }
        #expect(!text.contains("Gizli"))
        #expect(text.components(separatedBy: "\"Sarılı\"").count == 2)
        #expect(try ref(await run("snapshot").text, "Oluştur") == ref(text, "Oluştur"))
        let filtered = await run("snapshot", ["filter": "bütçe"]).text
        #expect(filtered.contains("Bütçe") && !filtered.contains("Oluştur"))
        #expect(await run("click", ["ref": try ref(text, "Gölgede")]).ok)
        #expect(try await js("golge") == "1")
    }

    @Test func kaydirmaSayfayiVeIcAlaniOynatir() async throws {
        defer { tab.teardown() }
        try await show("<div id=k style='height:200px;overflow:auto'><div style='height:900px'>iç</div></div><div style='height:3000px'></div><button id=son>Son</button>")
        #expect(await run("scroll", ["direction": "down", "amount": 300]).ok)
        #expect(try await js("Math.round(scrollY)") == "300")
        #expect(await run("scroll", ["direction": "down", "amount": 100, "selector": "#k"]).ok)
        #expect(try await js("k.scrollTop") == "100")
        #expect(await run("scroll", ["text": "Son"]).ok)
        #expect(try await js("son.getBoundingClientRect().top < innerHeight") == "true")
        #expect(await !run("scroll").ok)
    }

    @Test func beklemeMetniSeciciyiVeKaybolmayiGorur() async throws {
        defer { tab.teardown() }
        try await show("<div id=y>Yükleniyor</div><script>setTimeout(()=>{y.textContent='Kampanya listesi';y.className='hazir'},700)</script>")
        #expect(await run("wait_for", ["text": "kampanya listesi", "timeout": 5]).ok)
        #expect(await run("wait_for", ["selector": ".hazir", "timeout": 1]).ok)
        #expect(await run("wait_for", ["text": "Yükleniyor", "gone": true, "timeout": 1]).ok)
        let missing = await run("wait_for", ["text": "hiç gelmez", "timeout": 0.5])
        #expect(!missing.ok && missing.text.contains("görünmedi"))
        #expect(await !run("wait_for").ok)
    }

    @Test func gezinmeSonradanGelenIcerigiBekler() async throws {
        let server = try await PageServer([
            "/": .init(body: "<title>k</title><div id=a></div><script>setTimeout(()=>fetch('/veri').then(r=>r.text()).then(t=>a.textContent=t),500)</script>"),
            "/veri": .init(body: "Kampanya listesi", delay: .milliseconds(300)),
        ])
        defer { tab.teardown(); server.stop() }
        #expect(await !run("read_page").text.contains("Kampanya listesi"))
        #expect(await run("navigate", ["url": server.base, "wait_for": "Kampanya listesi"]).ok)
        #expect(await run("navigate", ["url": server.base, "wait_until": "idle"]).ok)
        #expect(await run("read_page").text.contains("Kampanya listesi"))
        let missing = await run("navigate", ["url": server.base, "wait_for": "gelmez", "timeout": 0.5])
        #expect(!missing.ok && missing.text.contains("Açıldı:") && missing.text.contains("görünmedi"))
    }

    // MARK: Menü ve dosya

    @Test func yerliSecimKutusuVeSayfaMenusuSecilir() async throws {
        defer { tab.teardown() }
        try await show("""
        <label>Dil <select id=dil onchange='degisti=dil.value'><option value=tr>Türkçe</option><option value=en>İngilizce</option><option value=gb>İngilizce (BK)</option></select></label>
        <div role=combobox aria-label=Teklif tabindex=0 id=c aria-expanded=false>Seç</div><div role=listbox id=l hidden></div>
        <script>degisti='';c.addEventListener('mousedown',()=>setTimeout(()=>{l.hidden=false;c.setAttribute('aria-expanded',true);
          for(const t of ['Dönüşüm','Tıklama','Tıklama payı']){const o=document.createElement('div');o.setAttribute('role','option');o.textContent=t;o.onclick=()=>{c.textContent=t;l.hidden=true};l.append(o)}},300))</script>
        """)
        let native = await run("select_option", ["selector": "#dil", "option": "ingilizce"])
        #expect(native.ok && native.text.contains("Değişiklik: öğenin değeri"), "\(native.text)")
        #expect(try await js("degisti") == "en")
        let missing = await run("select_option", ["selector": "#dil", "option": "Fransızca"])
        #expect(!missing.ok && missing.text.contains("Türkçe"))
        let several = await run("select_option", ["name": "Teklif", "option": "Tıkla"])
        #expect(!several.ok && several.text.contains("2 öğe eşleşti"), "\(several.text)")
        #expect(try await js("c.textContent") == "Seç")
        let custom = await run("select_option", ["name": "Teklif", "option": "Tıklama"])
        #expect(custom.ok && custom.text.contains("option \"Tıklama\"") && custom.text.contains("DOM değişikliği"), "\(custom.text)")
        #expect(try await js("c.textContent") == "Tıklama")
    }

    @Test func birdenCokSecenektteSecilmez() async throws {
        defer { tab.teardown() }
        try await show("<select id=s><option>Seç<option>İstanbul, Türkiye<option>İstanbul, Kars</select>")
        let result = await run("select_option", ["selector": "#s", "option": "istanbul"])
        #expect(!result.ok && result.text.contains("2 öğe eşleşti"))
        #expect(try await js("s.selectedIndex") == "0")
    }

    @Test func dosyaGizliAlandanVeDugmedenYuklenir() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-yukle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { tab.teardown(); try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "gorsel.png")
        try Data([1, 2, 3]).write(to: file)
        tab.uploadRoots = [root]
        try await show("<input type=file id=f style='display:none'><button onclick='f.click()'>Görsel yükle</button><button>Boş</button><script>f.onchange=()=>gelen=f.files[0].name+f.files[0].size;gelen=''</script>")
        let result = await run("upload_file", ["text": "Görsel yükle", "path": file.path])
        #expect(result.ok && result.text.contains("gorsel.png") && result.text.contains("Değişiklik:"), "\(result.text)")
        #expect(await eventually { (try? await js("gelen")) == "gorsel.png3" })
        #expect(await run("upload_file", ["selector": "#f", "path": file.path]).ok)
        let outside = await run("upload_file", ["selector": "#f", "path": "/etc/hosts"])
        #expect(!outside.ok && outside.text.contains("yanıtlamadı"))
    }

    @Test func projeDisindakiDosyaKullaniciyaSorulur() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-sor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { tab.teardown(); try? FileManager.default.removeItem(at: root) }
        for name in ["masaustu.png", ".env"] { try Data([1, 2, 3]).write(to: root.appending(path: name)) }
        let path = root.appending(path: "masaustu.png").path
        try await show("<input type=file id=f><script>f.onchange=()=>gelen=f.files[0].name+f.files[0].size;gelen=''</script>")
        var asked: [String] = [], answer = UploadPermission.Answer.refused
        tab.askUpload = { file, site in asked.append("\(file.lastPathComponent) \(site)"); return answer }

        let refused = await run("upload_file", ["selector": "#f", "path": path])
        #expect(!refused.ok && refused.text.contains("izin vermedi"))
        #expect(try await js("gelen") == "")
        answer = .once
        let allowed = await run("upload_file", ["selector": "#f", "path": path])
        #expect(allowed.ok, "\(allowed.text)")
        #expect(await eventually { (try? await js("gelen")) == "masaustu.png3" })
        // Onay tek kullanımlık: sonraki yükleme yeniden sorar.
        answer = .unanswered
        #expect(await !run("upload_file", ["selector": "#f", "path": path]).ok)
        #expect(asked == Array(repeating: "masaustu.png ornek.invalid", count: 3))
        // Gizli dosya sorulmadan reddedilir; izinli klasördeki dosya sorulmadan yüklenir.
        #expect(await !run("upload_file", ["selector": "#f", "path": root.appending(path: ".env").path]).ok)
        tab.uploadRoots = [root]
        #expect(await run("upload_file", ["selector": "#f", "path": path]).ok)
        #expect(asked.count == 3)
        // Soru açıkken sayfa başka siteye geçerse onay geçersizdir.
        tab.uploadRoots = []
        tab.askUpload = { [tab] _, _ in
            tab.webView.loadHTMLString("<title>baska</title><input type=file id=f>", baseURL: URL(string: "https://baska.invalid/"))
            _ = await eventually { tab.webView.title == "baska" && !tab.webView.isLoading }
            return .once
        }
        let moved = await run("upload_file", ["selector": "#f", "path": path])
        #expect(!moved.ok && moved.text.contains("sayfa bu sırada değişti"), "\(moved.text)")
    }

    @Test func sorulabilecekDosyalarVeSoruPenceresi() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "kokpit-ev-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let files = ["Desktop/a.png": true, "Library/Mobile Documents/com~apple~CloudDocs/b.pdf": true, "Library/Cookies/c": false, ".ssh/id": false, "Desktop/.gizli": false]
        for name in files.keys {
            let file = home.appending(path: name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: file)
        }
        try FileManager.default.createSymbolicLink(at: home.appending(path: "Desktop/bag"), withDestinationURL: home.appending(path: ".ssh/id"))
        func canAsk(_ name: String) -> Bool { if case .success = BrowserToolPolicy.askableFile(home.path + "/" + name, home: home) { true } else { false } }
        for (name, expected) in files { #expect(canAsk(name) == expected, "\(name)") }
        for name in ["Desktop/bag", "library/Cookies/c", "Desktop", "yok"] { #expect(!canAsk(name), "\(name)") }

        #expect(UploadPermission.canRemember(URL(filePath: "/Users/deneme/Desktop")))
        for folder in ["/", "/Users", "/Users/deneme", "/Volumes/Disk"] { #expect(!UploadPermission.canRemember(URL(filePath: folder)), "\(folder)") }
        let alert = UploadPermission.alert(for: URL(filePath: "/Users/deneme/Desktop/a.png"), site: "ornek.com")
        #expect(alert.messageText.contains("a.png") && alert.messageText.contains("ornek.com"))
        // Enter onaylamaz.
        #expect(alert.buttons.allSatisfy { $0.keyEquivalent != "\r" } && alert.showsSuppressionButton)
        #expect(!UploadPermission.alert(for: URL(filePath: "/Users/deneme/a.png"), site: "ornek.com").showsSuppressionButton)
    }

    @Test func yuklemeYalnizcaProjedekiGizliOlmayanDosyayiKabulEder() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-kural-\(UUID().uuidString)/proje"), manager = FileManager.default
        try manager.createDirectory(at: root.appending(path: ".git"), withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root.deletingLastPathComponent()) }
        let outside = root.deletingLastPathComponent().appending(path: "proje-disi.txt")
        for file in [root.appending(path: "a.png"), root.appending(path: ".env"), root.appending(path: ".git/config"), outside] { try Data("x".utf8).write(to: file) }
        try manager.createSymbolicLink(at: root.appending(path: "bag.txt"), withDestinationURL: outside)
        func isAllowed(_ path: String) -> Bool { if case .success = BrowserToolPolicy.uploadFile(path, roots: [root]) { true } else { false } }
        #expect(isAllowed(root.path + "/a.png"))
        for path in ["/.env", "/.git/config", "/bag.txt", "/../proje-disi.txt", "/yok.png", ""] { #expect(!isAllowed(root.path + path), "\(path)") }
        #expect(!isAllowed("a.png"))
        #expect(!isAllowed(outside.path))
        // Kullanıcının eklediği klasör kabul edilir; içindeki gizli dosya yine reddedilir.
        let added = root.deletingLastPathComponent().appending(path: "belgeler")
        try manager.createDirectory(at: added, withIntermediateDirectories: true)
        for name in ["ikon.png", ".gizli"] { try Data("x".utf8).write(to: added.appending(path: name)) }
        func result(_ name: String) -> Bool { if case .success = BrowserToolPolicy.uploadFile(added.path + name, roots: [root, added]) { true } else { false } }
        #expect(result("/ikon.png") && !result("/.gizli") && !isAllowed(added.path + "/ikon.png"))
        #expect(try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)).uploadFolders.isEmpty)
    }

    // MARK: JavaScript

    @Test func betikYerelSayfadaCalisirDigerSitedeIzinIster() async throws {
        let server = try await PageServer(html: "<title>k</title><script>veri={a:1}</script>")
        defer { tab.teardown(); server.stop() }
        _ = await run("navigate", ["url": server.base])
        #expect(await run("evaluate_js", ["script": "return veri"]).text == "{\"a\":1}")
        #expect(await run("evaluate_js", ["script": "return await Promise.resolve('tamam') // son"]).text == "tamam")
        #expect(await !run("evaluate_js", ["script": "throw new Error('bozuk')"]).ok)
        try await show("<script>calisti=0</script>")
        let denied = await run("evaluate_js", ["script": "calisti=1"])
        #expect(!denied.ok && denied.text.contains("Ayarlar"))
        #expect(try await js("calisti") == "0")
        tab.allowsScripts = true
        #expect(await run("evaluate_js", ["script": "calisti=1; return calisti"]).text == "1")
        tab.allowsClaude = false
        #expect(await !run("evaluate_js", ["script": "calisti=2"]).ok)
        #expect(try await js("calisti") == "1")
    }

    @Test func betikIzniVarsayilanKapaliVeEskiAyarOkunur() throws {
        #expect(!Preferences().claudeRunsPageScripts)
        #expect(try !JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)).claudeRunsPageScripts)
    }
}
