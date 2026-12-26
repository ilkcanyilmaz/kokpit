import Foundation
import Testing
import WebKit
@testable import Kokpit

@MainActor
@Suite("Tarayıcı indirmeleri")
struct BrowserDownloadTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "kokpit-indirme-testi-\(UUID().uuidString)", directoryHint: .isDirectory)

    private static let attachment = PageServer.Reply(body: "ek içerik", type: "text/plain", headers: ["Content-Disposition": "attachment; filename=\"ek.txt\""])

    private func makeTabs() -> BrowserTabs {
        BrowserTabs(account: Account(name: "Deneme"), dataStore: .nonPersistent(), downloads: BrowserDownloads(folder: folder))
    }

    private func clean(_ tabs: BrowserTabs, _ server: PageServer? = nil) {
        tabs.teardown()
        tabs.downloads.removeAll()
        server?.stop()
        try? FileManager.default.removeItem(at: folder)
    }

    private var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []).sorted() }
    private func text(_ name: String) -> String? { try? String(contentsOf: folder.appending(path: name), encoding: .utf8) }
    private func isQuarantined(_ name: String) throws -> Bool {
        try folder.appending(path: name).resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil
    }

    /// WebKit indirmeyi üç ayrı yoldan bildirir; ele alınmayan yol dosyayı sessizce atar.
    @Test func baglantilarDosyayiKaydederVeSayfaYerindeKalir() async throws {
        let server = try await PageServer([
            "/": .init(body: """
            <title>sayfa</title><a id=oznitelik download="rapor.txt" href="/duz">a</a><a id=blob download="blob.txt">b</a><a id=ek href="/ek">c</a><a id=arsiv href="/arsiv.zip">d</a>
            <script>document.getElementById('blob').href=URL.createObjectURL(new Blob(['blob içeriği']))</script>
            """),
            "/duz": .init(body: "düz metin", type: "text/plain"),
            "/ek": Self.attachment,
            "/arsiv.zip": .init(body: "PK", type: "application/zip"),
        ])
        let tabs = makeTabs(), tab = tabs.selected
        defer { clean(tabs, server) }
        _ = await tabs.runTool("navigate", arguments: ["url": server.base])
        for (id, name, content) in [("oznitelik", "rapor.txt", "düz metin"), ("blob", "blob.txt", "blob içeriği"), ("ek", "ek.txt", "ek içerik"), ("arsiv", "arsiv.zip", "PK")] {
            _ = try await tab.webView.evaluateJavaScript("document.getElementById('\(id)').click(); 1")
            #expect(await eventually { tabs.downloads.items.last?.state == .finished(folder.appending(path: name)) }, "\(id)")
            #expect(text(name) == content)
            #expect(try isQuarantined(name))
            #expect(tab.pageTitle == "sayfa" && tab.loadError == nil && tab.addressText == server.base + "/")
        }
        #expect(files == ["arsiv.zip", "blob.txt", "ek.txt", "rapor.txt"])
    }

    @Test func dosyaIcinAcilanBosSekmeKapanir() async throws {
        let server = try await PageServer(["/": .init(body: "<title>sayfa</title><a id=a target=_blank href='/ek'>ek</a>"), "/ek": Self.attachment])
        let tabs = makeTabs(), opener = tabs.selected
        defer { clean(tabs, server) }
        _ = await tabs.runTool("navigate", arguments: ["url": server.base])
        _ = try await opener.webView.evaluateJavaScript("document.getElementById('a').click(); 1")
        #expect(await eventually { files == ["ek.txt"] })
        #expect(await eventually { tabs.tabs.count == 1 && tabs.selected === opener })
        #expect(opener.pageTitle == "sayfa")
    }

    /// Saklanan adres bir sonraki açılışta yeniden yüklenir; dosyanınki saklanırsa dosya her seferinde iner.
    @Test func bosSekmedeInenDosyaninAdresiSaklanmaz() async throws {
        let server = try await PageServer(["/ek": Self.attachment])
        let tabs = makeTabs(), tab = tabs.selected
        defer { clean(tabs, server) }
        var saved: [String] = []
        tabs.onChange = { urls, _ in saved = urls }
        tab.open(server.base + "/ek")
        #expect(await eventually { files == ["ek.txt"] })
        #expect(await eventually { tab.currentURL == nil && saved == [] && tab.addressText.isEmpty && !tab.isLoading })
        #expect(tabs.tabs.count == 1 && tab.loadError == nil)
    }

    /// Adres dosyaysa Claude hata değil, dosyanın yerini görür.
    @Test func claudeInenDosyaninYeriniOgrenir() async throws {
        let server = try await PageServer(["/": .init(body: "<title>sayfa</title><a href='/ek'>Raporu al</a>"), "/ek": Self.attachment])
        let tabs = makeTabs(), tab = tabs.selected
        defer { clean(tabs, server) }
        _ = await tabs.runTool("navigate", arguments: ["url": server.base])
        let opened = await tabs.runTool("navigate", arguments: ["url": server.base + "/ek"])
        let first = folder.appending(path: "ek.txt").path(percentEncoded: false)
        #expect(opened == .text("Sayfa açılmadı; adres bir dosya: \(server.base)/ek\nNot: dosya indirildi: \(first)"))
        #expect(tab.loadError == nil && tab.addressText == server.base + "/")
        guard case .text(let clicked) = await tabs.runTool("click", arguments: ["text": "Raporu al"]) else { return #expect(Bool(false), "tıklama başarısız") }
        #expect(clicked.contains("Not: dosya indirildi: ") && clicked.contains("ek 2.txt"), "\(clicked)")
    }

    @Test func varOlanDosyaninUzerineYazilmaz() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["rapor.pdf", "LICENSE"] {
            try Data("eski".utf8).write(to: folder.appending(path: name))
            for number in 2...3 {
                let file = folder.appending(path: "gecici")
                try Data("yeni \(number)".utf8).write(to: file)
                _ = try BrowserDownloads.move(file, to: folder, name: name)
            }
            #expect(text(name) == "eski")
        }
        #expect(files == ["LICENSE", "LICENSE 2", "LICENSE 3", "rapor 2.pdf", "rapor 3.pdf", "rapor.pdf"])
        #expect(text("rapor 3.pdf") == "yeni 3")
    }

    @Test func sunucununHataSayfasiDosyaDiyeKaydedilmez() async throws {
        let server = try await PageServer(html: "<title>sayfa</title><a id=a download='rapor.pdf' href='/yok'>a</a>")
        let tabs = makeTabs()
        defer { clean(tabs, server) }
        _ = await tabs.runTool("navigate", arguments: ["url": server.base])
        _ = try await tabs.selected.webView.evaluateJavaScript("document.getElementById('a').click(); 1")
        #expect(await eventually { tabs.downloads.items.first.map { $0.state != .running } ?? false })
        guard case .failed(let message) = tabs.downloads.items.first?.state else { return #expect(Bool(false), "başarısız sayılmadı") }
        #expect(message.contains("404"))
        #expect(files == [])
    }

    @Test func sekmeKapanincaIndirmeSurer() async throws {
        let size = 30_000_000
        let server = try await PageServer(["/": .init(body: "<title>sayfa</title><a id=a href='/buyuk.bin'>a</a>"),
                                           "/buyuk.bin": .init(body: String(repeating: "x", count: size), type: "application/octet-stream")])
        let tabs = makeTabs()
        defer { clean(tabs, server) }
        _ = await tabs.runTool("navigate", arguments: ["url": server.base])
        _ = try await tabs.selected.webView.evaluateJavaScript("document.getElementById('a').click(); 1")
        #expect(await eventually { !tabs.downloads.items.isEmpty })
        tabs.close(tabs.selectedID)
        #expect(await eventually(20) { files == ["buyuk.bin"] })
        #expect(try folder.appending(path: "buyuk.bin").resourceValues(forKeys: [.fileSizeKey]).fileSize == size)
    }

    @Test func vazgecilenIndirmeIzBirakmaz() async throws {
        let server = try await PageServer(["/": .init(body: "<title>sayfa</title><a id=a download='yavas.txt' href='/yavas'>a</a>"),
                                           "/yavas": .init(body: "geç", type: "text/plain", delay: .seconds(1))])
        let tabs = makeTabs()
        defer { clean(tabs, server) }
        _ = await tabs.runTool("navigate", arguments: ["url": server.base])
        _ = try await tabs.selected.webView.evaluateJavaScript("document.getElementById('a').click(); 1")
        #expect(await eventually { tabs.downloads.items.first?.state == .running })
        tabs.downloads.remove(try #require(tabs.downloads.items.first))
        #expect(tabs.downloads.items.isEmpty)
        try await Task.sleep(for: .seconds(2))
        #expect(files == [] && tabs.downloads.items.isEmpty)
    }

    /// Bu iki yöntemin adı WebKit'in açık başlıklarında yoktur; ad değişirse derleyici uyarmaz.
    @Test func sagTikVePdfKaydetDugmesiBaglidir() async throws {
        let tabs = makeTabs(), tab = tabs.selected
        defer { clean(tabs) }
        #expect(tab.responds(to: NSSelectorFromString("_webView:contextMenuDidCreateDownload:")))
        #expect(tab.responds(to: NSSelectorFromString("_webView:saveDataToFile:suggestedFilename:mimeType:originatingURL:")))
        tab.webView(tab.webView, saveDataToFile: Data("%PDF".utf8), suggestedFilename: "belge.pdf", mimeType: "application/pdf", originatingURL: URL(filePath: "/"))
        #expect(await eventually { text("belge.pdf") == "%PDF" })
        #expect(try isQuarantined("belge.pdf"))
    }

    @Test func onerilenAdGuvenliHaleGelir() {
        #expect(BrowserDownloads.safeName("Rapor (son).pdf") == "Rapor (son).pdf")
        #expect(BrowserDownloads.safeName("../../.zshrc") == "-..-.zshrc")
        #expect(BrowserDownloads.safeName(".env") == "env")
        #expect(BrowserDownloads.safeName("fatura\u{202E}fdp.app") == "faturafdp.app")
        #expect(BrowserDownloads.safeName("a\nb.txt") == "ab.txt")
        #expect(BrowserDownloads.safeName(" .. ") == "download")
        let long = BrowserDownloads.safeName(String(repeating: "ğ", count: 300) + ".pdf")
        #expect(long.hasSuffix("ğ.pdf") && long.utf8.count <= 240)
    }
}
