import AppKit
import WebKit

/// Bir aracın hedeflediği öğe: önceki çıktılardan bir `ref`, CSS seçicisi, görünen metin ya da rol ve ad.
struct PageTarget: Equatable {
    var fields: [String: String]
    var exact: Bool

    /// `text`, yazma aracında hedef değil yazılacak metin olduğu için ayrıca istenir.
    init?(_ arguments: [String: Any], allowsText: Bool = true) {
        var fields: [String: String] = [:]
        for key in ["ref", "selector", "text", "role", "name"] where key != "text" || allowsText {
            guard let value = (arguments[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { continue }
            fields[key] = key == "role" ? value.lowercased() : value
        }
        guard !fields.isEmpty else { return nil }
        // En kesin olan geçerlidir.
        if let ref = fields["ref"] { fields = ["ref": ref] } else if let selector = fields["selector"] { fields = ["selector": selector] }
        self.fields = fields
        exact = arguments["exact"] as? Bool ?? false
    }

    var script: [String: Any] { (fields as [String: Any]).merging(["exact": exact]) { $1 } }

    var label: String {
        if let selector = fields["selector"] { return selector }
        return ["ref", "role", "name", "text"].compactMap { key in fields[key].map { "\(key)=\"\($0)\"" } }.joined(separator: " ")
    }
}

/// `evaluate_js` ve `upload_file` için kurallar.
enum BrowserToolPolicy {
    /// Kullanıcı ayarı açmadıkça betik yalnızca bu Mac'teki geliştirme sunucularının sayfalarında çalışır. Adres, denetimle
    /// çalıştırma arasında değişmesin diye sayfanın içinde, betikle aynı anda okunur; `location` sayfa tarafından değiştirilemez.
    static let localPageCheck = "/^(localhost|.+\\.localhost|127\\.0\\.0\\.1|\\[::1\\])$/.test(location.hostname)"

    /// Yalnızca verilen klasörlerdeki olağan dosyalar yüklenir. Bağlantılar çözülür, gizli dosya ve klasörler (`.env`, `.git`) reddedilir.
    static func uploadFile(_ path: String, roots: [URL]) -> Result<URL, ToolProblem> {
        guard path.hasPrefix("/") else { return .failure(ToolProblem("Dosyanın tam yolu gerekli: \(path)")) }
        let file = URL(filePath: path).resolvingSymlinksInPath().standardizedFileURL
        let parts = file.pathComponents
        let isAllowed = roots.contains { root in
            let base = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
            return parts.count > base.count && parts.starts(with: base) && !parts.dropFirst(base.count).contains { $0.hasPrefix(".") }
        }
        guard isAllowed else { return .failure(ToolProblem("Yalnızca proje klasöründeki ve kullanıcının izin verdiği klasörlerdeki, gizli olmayan dosyalar yüklenebilir: \(path)\nKullanıcı Ayarlar › Tarayıcı'dan klasör ekleyebilir ya da dosyayı proje klasörüne kopyalayabilir.")) }
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return .failure(ToolProblem("Dosya bulunamadı: \(path)")) }
        return .success(file)
    }

    /// İzinli klasörlerin dışında olup kullanıcıya sorulabilecek dosya. Gizli dosyalar ve uygulamaların `~/Library` altındaki
    /// verileri (çerezler, anahtarlar) sorulmadan reddedilir; iCloud Drive da oradadır, o sorulabilir.
    static func askableFile(_ path: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Result<URL, ToolProblem> {
        guard path.hasPrefix("/") else { return .failure(ToolProblem("Dosyanın tam yolu gerekli: \(path)")) }
        let file = URL(filePath: path).resolvingSymlinksInPath().standardizedFileURL, parts = file.pathComponents
        let library = home.resolvingSymlinksInPath().standardizedFileURL.pathComponents + ["Library"]
        // Dosya sistemi büyük-küçük harf ayırmaz.
        let isPrivate = parts.prefix(library.count).map { $0.lowercased() } == library.map { $0.lowercased() }
            && !parts.dropFirst(library.count).starts(with: ["Mobile Documents"])
        guard !isPrivate, !parts.contains(where: { $0.hasPrefix(".") }) else {
            return .failure(ToolProblem("Gizli dosyalar ve ~/Library içindeki uygulama verileri yüklenemez: \(path)"))
        }
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return .failure(ToolProblem("Dosya bulunamadı: \(path)")) }
        return .success(file)
    }

    /// macOS, Masaüstü ve İndirilenler gibi klasörleri ilk okumada kullanıcıya sorar; yanıt beklenirken arayüz durmasın.
    static func isReadable(_ file: URL) async -> Bool {
        await Task.detached {
            guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
            defer { try? handle.close() }
            return (try? handle.read(upToCount: 1)) != nil || (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize == 0
        }.value
    }
}

extension BrowserViewport {
    /// `viewport` aracının isteği; boş istekte `nil` döner ve yalnızca şimdiki boyut bildirilir.
    static func parse(_ arguments: [String: Any]) -> Result<BrowserViewport?, ToolProblem> {
        let width = (arguments["width"] as? NSNumber)?.intValue, height = (arguments["height"] as? NSNumber)?.intValue
        switch arguments["preset"] as? String {
        case "desktop": return .success(.desktop)
        case "panel": return .success(.panel)
        case .some: return .failure(ToolProblem("preset desktop ya da panel olmalı."))
        case nil:
            if width == nil, height == nil { return .success(nil) }
            let size = (width ?? Int(desktopSize.width), height ?? Int(desktopSize.height))
            guard widths.contains(size.0), heights.contains(size.1) else {
                return .failure(ToolProblem("Genişlik \(widths.lowerBound)–\(widths.upperBound), yükseklik \(heights.lowerBound)–\(heights.upperBound) CSS px olmalı."))
            }
            return .success(.fixed(width: size.0, height: size.1))
        }
    }
}

struct ToolProblem: Error, Equatable {
    var message: String
    init(_ message: String) { self.message = message }
}

extension BrowserController {
    static let toolWorld = WKContentWorld.world(name: "kokpit-tools")

    /// Araçların sayfadaki işi. Kullanıcının izni ve kullanım göstergesi `runTool` içindedir.
    func perform(_ name: String, _ arguments: [String: Any]) async -> ToolOutput {
        switch name {
        case "navigate": return await navigate(arguments)
        case "read_page": return await readPage()
        case "snapshot":
            let limit = min(max(arguments["limit"] as? Int ?? 300, 1), 1000)
            return await page("return reply(K.snapshot(filter, limit, offscreen))", ["filter": arguments["filter"] as? String ?? "", "limit": limit,
                                                                                          "offscreen": arguments["include_offscreen"] as? Bool ?? true]) { [self] reply in
                let items = reply.items ?? [], total = reply.count ?? 0
                var lines = ["Adres: \(webView.url?.absoluteString ?? "")", "Başlık: \(webView.title ?? "")", ""]
                lines += items.map { "- " + $0.line }
                if items.isEmpty { lines.append("Eşleşen etkileşimli öğe yok.") }
                if total > items.count { lines.append("… \(total - items.count) öğe daha var; filter ile daralt.") }
                return .text(String(lines.joined(separator: "\n").prefix(60_000)))
            }
        case "screenshot": return await screenshot()
        case "viewport":
            // Boyutu sekme takımı değiştirir; sayfa yeni boyutta yerleşip kendini bildirsin.
            try? await Task.sleep(for: .milliseconds(200))
            return await page("return JSON.stringify({status: 'ok', text: innerWidth + ' × ' + innerHeight})", [:]) { [self] in
                .text("Görüntü alanı: \($0.text ?? "") CSS px, panelde %\(Int((stage.scale * 100).rounded())) ölçekle gösteriliyor.")
            }
        case "click":
            guard let target = PageTarget(arguments) else { return .failure("ref, selector, text ya da role ve name gerekli.") }
            return await click(target)
        case "type_text":
            guard let target = PageTarget(arguments, allowsText: false), let text = arguments["text"] as? String else { return .failure("Hedef (ref, selector ya da role ve name) ve text gerekli.") }
            let mode = arguments["mode"] as? String ?? "type"
            guard ["type", "set"].contains(mode) else { return .failure("mode type ya da set olmalı.") }
            return await write(text, to: target, sets: mode == "set", leaves: arguments["blur"] as? Bool, submits: arguments["submit"] as? Bool ?? false)
        case "press_key":
            guard let key = arguments["key"] as? String, !key.isEmpty else { return .failure("key gerekli.") }
            return await press(key, in: PageTarget(arguments, allowsText: false))
        case "scroll":
            let direction = arguments["direction"] as? String ?? "", target = PageTarget(arguments)
            guard ["", "up", "down", "left", "right"].contains(direction), target != nil || !direction.isEmpty else { return .failure("direction (up, down, left, right) ya da bir hedef gerekli.") }
            let amount = max(arguments["amount"] as? Int ?? 0, 0)
            if arguments["wheel"] as? Bool == true {
                guard !direction.isEmpty else { return .failure("wheel için direction gerekli.") }
                return await wheel(direction, amount: Double(amount), over: target)
            }
            let script = target == nil ? "return reply(K.scroll(null, direction, amount))" : PageScript.onTarget("return reply(K.scroll(t, direction, amount))")
            return await page(script, ["target": target?.script ?? [:], "direction": direction, "amount": amount], for: target) { Self.scrolled($0) }
        case "select_option":
            guard let target = PageTarget(arguments, allowsText: false), let option = arguments["option"] as? String, !option.trimmingCharacters(in: .whitespaces).isEmpty else {
                return .failure("Hedef (ref, selector ya da role ve name) ve option gerekli.")
            }
            return await select(option, in: target)
        case "upload_file":
            guard let target = PageTarget(arguments), let path = arguments["path"] as? String else { return .failure("Hedef ve path gerekli.") }
            switch allowedUpload(path) {
            case .failure(let problem): return .failure(problem.message)
            case .success(let file):
                guard await BrowserToolPolicy.isReadable(file) else {
                    return .failure("macOS, Kokpit'in bu dosyayı okumasına izin vermedi: \(path)\nKullanıcı Sistem Ayarları › Gizlilik ve Güvenlik › Dosyalar ve Klasörler'den izin verebilir.")
                }
                return await upload(file, to: target)
            }
        case "wait_for":
            let text = arguments["text"] as? String ?? "", selector = arguments["selector"] as? String ?? ""
            guard text.isEmpty != selector.isEmpty else { return .failure("text ya da selector gerekli; yalnızca biri.") }
            let gone = arguments["gone"] as? Bool ?? false
            let timeout = Self.timeout(arguments), label = text.isEmpty ? selector : "\"\(text)\""
            if let problem = await waitFor(text: text, selector: selector, gone: gone, timeout: timeout) { return .failure(problem) }
            return .text((gone ? "Kayboldu: " : "Göründü: ") + label + "\nAdres: \(webView.url?.absoluteString ?? "")")
        case "evaluate_js":
            guard let code = arguments["script"] as? String, !code.isEmpty else { return .failure("script gerekli.") }
            return await evaluate(code)
        case "inspect":
            let target = PageTarget(arguments), html = arguments["html"] as? Bool ?? false
            return await page(target == nil ? "return reply(K.inspect(null, false))" : PageScript.onTarget("return reply(K.inspect(t, html))"),
                              ["target": target?.script ?? [:], "html": html], for: target) { .text(($0.target.map { "Öğe: \($0.line)\n" } ?? "") + ($0.text ?? "")) }
        case "console_messages":
            return .text(console.isEmpty ? "Konsolda hata ya da uyarı yok." : console.joined(separator: "\n"))
        default:
            return .failure("Bilinmeyen araç: \(name)")
        }
    }

    // MARK: Araçlar

    /// Araç çalışırken başlayan indirmeleri sonuca ekler; Claude dosyanın nerede olduğunu bilsin.
    func noteDownloads(since known: Set<BrowserDownload.ID>, in output: ToolOutput) async -> ToolOutput {
        let started = downloads.items.filter { !known.contains($0.id) }
        guard !started.isEmpty else { return output }
        // Küçük dosya hemen biter; büyüğü beklenmez.
        for _ in 0..<20 where started.contains(where: { $0.state == .running }) { try? await Task.sleep(for: .milliseconds(100)) }
        let notes = started.map { item in
            switch item.state {
            case .running: "\nNot: dosya iniyor: \(item.name). Bitince İndirilenler klasörüne kaydedilir."
            case .finished(let file): "\nNot: dosya indirildi: \(file.path(percentEncoded: false))"
            case .failed(let message): "\nNot: dosya indirilemedi: \(item.name) (\(message))"
            }
        }.joined()
        switch output {
        case .text(let text): return .text(text + notes)
        case .failure(let text): return .failure(text + notes)
        case .image(let data, let note): return .image(data, note: (note ?? "") + notes)
        }
    }

    private func navigate(_ arguments: [String: Any]) async -> ToolOutput {
        guard let text = arguments["url"] as? String, let target = Self.normalizedURL(text) else { return .failure("Geçersiz adres. Yalnızca http ve https açılır.") }
        let until = arguments["wait_until"] as? String ?? "load", awaited = arguments["wait_for"] as? String ?? ""
        guard ["load", "idle"].contains(until) else { return .failure("wait_until load ya da idle olmalı.") }
        // Aynı sayfanın bir bölümüne (#…) gitmek yükleme sayılmaz, bitti olayı gelmez.
        let isAnchor = target.fragment() != nil && Self.withoutFragment(target) == webView.url.map(Self.withoutFragment)
        open(text)
        if isAnchor {
            await settle()
        } else {
            switch await waitForLoad() {
            case .finished: break
            case .downloaded: return .text("Sayfa açılmadı; adres bir dosya: \(target.absoluteString)")
            case .failed(let message): return .failure("Açılamadı: \(target.absoluteString)\n\(message)")
            case .timedOut: return .text("Yükleme 20 saniyede bitmedi; sayfa kısmen açılmış olabilir: \(webView.url?.absoluteString ?? text)")
            }
        }
        var problem: String?
        if until == "idle" { problem = await waitUntilQuiet(timeout: Self.timeout(arguments)) }
        if !awaited.isEmpty { problem = await waitFor(text: awaited, selector: "", gone: false, timeout: Self.timeout(arguments)) }
        let output = navigationResult(target: target, loadedURL: webView.url, title: webView.title)
        if let problem, case .text(let opened) = output { return .failure("\(opened)\n\(problem)") }
        return output
    }

    private func readPage() async -> ToolOutput {
        let result = await script("return (document.hidden ? '1' : '0') + (document.body ? document.body.innerText : '')")
        guard case .value(let raw, _) = result else { return .failure(result.problem) }
        let text = raw.dropFirst()
        var note = ""
        if text.allSatisfy(\.isWhitespace) {
            note = "(Sayfada görünen metin yok. İçerik sonradan geliyorsa wait_for ile bekle.)"
            if raw.first == "1" { note += "\n(Panel şu an ekranda değil; bazı sayfalar görünene kadar çizilmez. Kullanıcıdan paneli açmasını iste.)" }
        }
        return .text("Adres: \(webView.url?.absoluteString ?? "")\nBaşlık: \(webView.title ?? "")\n\n\(note)\(text.prefix(40_000))")
    }

    /// Görüntü alanının tamamı. Retina ekranda da bir görüntü pikseli bir CSS pikselidir; araçların bildirdiği konumlarla aynı.
    private func screenshot() async -> ToolOutput {
        let size = stage.size
        guard size.width > 0, let image = try? await webView.takeSnapshot(configuration: WKSnapshotConfiguration()),
              let png = Self.png(image, size: size) else { return .failure("Ekran görüntüsü alınamadı.") }
        return .image(png, note: "Görüntü alanı: \(Int(size.width)) × \(Int(size.height)) CSS px; görüntüdeki her piksel bir CSS pikselidir.")
    }

    static func png(_ image: NSImage, size: NSSize) -> Data? {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        context.imageInterpolation = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }

    private func click(_ target: PageTarget) async -> ToolOutput {
        let pressed = await press(target)
        guard case .success(let (aim, reaction)) = pressed else { return pressed.output }
        return describe(aim, for: target) { .text("Tıklandı: \($0.target?.line ?? target.label) @ \($0.x ?? 0),\($0.y ?? 0)" + Self.note($0) + "\n" + reaction) }
    }

    /// Hedefe gerçek fare olaylarıyla tıklar ve sayfanın tepkisini izler. Hedefe dokunulamadıysa nedeni yanıtın durumundadır.
    private func press(_ target: PageTarget) async -> Result<(aim: PageReply, reaction: String), ToolProblem> {
        let isFree = await webView.waitForUserRelease()
        let address = webView.url, generation = pageGeneration
        let aimed = await reply(PageScript.onTarget("return reply(K.aim(t))"), ["target": target.script])
        guard case .success(let aim) = aimed else { return .failure(aimed.problem) }
        guard aim.status == "ok" else { return .success((aim, "")) }
        if aim.flag == true, let x = aim.px, let y = aim.py { await tap(at: NSPoint(x: x, y: y)) }
        await settle()
        let held = isFree ? "" : "\nNot: kullanıcı bu sırada fareyi bu sayfada basılı tutuyordu; sayfa tıklamayı eksik almış olabilir. Sonuç beklediğin gibi değilse yeniden tıkla."
        return .success((aim, await reaction("K.clicked()", since: address, generation).text + held))
    }

    /// Eylemden sonra sayfada gözlenen değişiklik. Geç tepki veren sayfa için kısa bir süre daha beklenir.
    private func reaction(_ first: String, since address: URL?, _ generation: Int, showsState: Bool = true) async -> (text: String, target: PageElement?) {
        var last: PageReply?, script = first
        for attempt in 0..<5 where pageGeneration == generation {
            guard case .success(let reply) = await reply("return reply({status: 'ok', ...await \(script)})", [:]) else { break }
            last = reply
            script = "K.changes()"
            if reply.isReaction || webView.url != address { break }
            if attempt < 4 { try? await Task.sleep(for: .milliseconds(150)) }
        }
        if webView.isLoading { _ = await waitForLoad() }
        let navigated = pageGeneration != generation
        var text = navigated ? PageReply.loaded : last?.reaction(sameAddress: webView.url == address, showsState: showsState) ?? "Değişiklik okunamadı."
        if let url = webView.url, url != address { text += "\nYeni adres: \(url.absoluteString)" }
        return (text, navigated ? nil : last?.after)
    }

    private func press(_ key: String, in target: PageTarget?) async -> ToolOutput {
        let address = webView.url, generation = pageGeneration
        let script = target == nil ? "return reply(K.press(key, null))" : PageScript.onTarget("return reply(K.press(key, t.e))")
        let prepared = await reply(script, ["key": key, "target": target?.script ?? [:]])
        guard case .success(let ready) = prepared else { return prepared.output }
        guard ready.status == "ok" else { return describe(ready, for: target) { _ in .text("") } }
        if ready.flag == true {
            sendKey(ready.text ?? "", shift: ready.shift == true)
            _ = await reply("return reply(K.arrived(1))", [:])
        } else if let edit = ready.text, !edit.isEmpty {
            sendEdit(edit)
        }
        await settle()
        // Öğenin durumu tuştan sonra okunur; tuştan önceki değer yanıltır.
        let (change, after) = await reaction("K.changes()", since: address, generation, showsState: false)
        return .text("Basıldı: \(key) → \((after ?? ready.target)?.line ?? "")\n\(change)")
    }

    /// Eski değeri seçip metni gerçek tuşlarla yazar, sonra alandan çıkar. `sets`: tuş yerine değer doğrudan atanır.
    private func write(_ text: String, to target: PageTarget, sets: Bool, leaves: Bool?, submits: Bool) async -> ToolOutput {
        let address = webView.url, generation = pageGeneration, arguments: [String: Any] = ["target": target.script, "text": text]
        var started = await reply(PageScript.onTarget(sets ? "return reply(K.set(t, text))" : "return reply(K.prepare(t))"), arguments), note = ""
        if case .success(let reply) = started, reply.status == "unfocused" {
            // Betikle odaklanamayan alan tıklanınca açılır.
            _ = await press(target)
            started = await self.reply(PageScript.onTarget("return reply(K.prepare(t))"), arguments)
        } else if case .success(let reply) = started, reply.status == "picker" {
            started = await self.reply(PageScript.onTarget("return reply(K.set(t, text))"), arguments)
            note = "\nNot: bu alan türünde değer doğrudan atandı."
        }
        guard case .success(let ready) = started else { return started.output }
        guard ready.status == "ok" else { return describe(ready, for: target) { _ in .text("") } }
        if !sets, note.isEmpty {
            await typeKeys(text, replacing: ready.flag != true)
            var check = await reply("return reply(K.typed(text))", ["text": text])
            if case .success(let typed) = check, typed.flag != true, !text.isEmpty {
                // Tuşları yutan ya da dönüştüren alan (klavye girdi yöntemi, otomatik düzeltme): metin tek parça girilir.
                _ = await reply("return reply(K.reselect())", [:])
                insert(text)
                check = await reply("return reply(K.typed(text))", ["text": text])
            }
            if case .success(let typed) = check, typed.flag != true, pageGeneration == generation {
                _ = await reply("return reply(K.finish(false))", [:])
                return .failure("Alan yazılanı kabul etmedi: \(typed.target?.line ?? target.label)\nSayfa değeri değiştiriyor olabilir; snapshot ile bak ya da mode=\"set\" dene.")
            }
        }
        if submits {
            _ = await reply("return reply(K.finish(false))", [:])
            let sent = await reply("return JSON.stringify({status: 'ok', flag: K.submitField()})", [:])
            if case .success(let reply) = sent, reply.flag != true { sendKey("Enter", shift: false) }
            await settle()
        }
        let last = await reply(submits ? "return reply({status: 'ok', ...K.changes()})" : "return reply(K.finish(leave))", ["leave": leaves as Any? ?? NSNull()])
        guard pageGeneration == generation, case .success(let end) = last else {
            return .text("Yazıldı: \(ready.target?.line ?? target.label)" + Self.note(ready) + note + "\n" + PageReply.loaded + (webView.url == address ? "" : "\nYeni adres: \(webView.url?.absoluteString ?? "")"))
        }
        if end.flag == true { note += "\nNot: öneri listesi açık olduğu için alandan çıkılmadı. Seçmek için click, yazılanı kaydetmek için press_key ile Tab kullan." }
        return .text("Yazıldı: \((end.target ?? end.after ?? ready.target)?.line ?? target.label)" + Self.note(ready) + note + "\n" + end.reaction(sameAddress: webView.url == address, showsState: false))
    }

    /// Uzun metnin ortası tek parça girilir; başı ve sonu yine tuş olayı üretir.
    private func typeKeys(_ text: String, replacing: Bool) async {
        guard !text.isEmpty else {
            guard replacing else { return }
            _ = await reply("K.count(); return reply({status: 'ok'})", [:])
            sendKey("Backspace", shift: false)
            _ = await reply("return reply(K.arrived(1))", [:])
            return
        }
        let characters = Array(text), head = characters.count > 300 ? 100 : characters.count
        await typeEach(characters[..<head])
        guard head < characters.count else { return }
        insert(String(characters[head..<(characters.count - 1)]))
        await typeEach(characters.suffix(1))
    }

    private func typeEach(_ characters: ArraySlice<Character>) async {
        // Satır sonu tuşla basılmaz: sohbet kutuları ve formlar Enter'ı "gönder" sayar.
        for part in characters.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            if part.offset > 0 { insert("\n") }
            guard !part.element.isEmpty else { continue }
            _ = await reply("K.count(); return reply({status: 'ok'})", [:])
            part.element.forEach { sendKey(String($0), shift: false) }
            _ = await reply("return reply(K.arrived(n))", ["n": part.element.count])
        }
    }

    /// Öğenin ortasında gerçek tekerlek olayı; kaydırmayı yalnızca tekerlekten izleyen sayfalar için.
    private func wheel(_ direction: String, amount: Double, over target: PageTarget?) async -> ToolOutput {
        let script = target == nil ? "return reply(K.aimWheel(null, direction))" : PageScript.onTarget("return reply(K.aimWheel(t, direction))")
        let aimed = await reply(script, ["target": target?.script ?? [:], "direction": direction])
        guard case .success(let aim) = aimed else { return aimed.output }
        guard aim.status == "ok", let x = aim.px, let y = aim.py else { return describe(aim, for: target) { _ in .text("") } }
        sendWheel(direction, amount: amount > 0 ? amount : aim.amount ?? 400, at: NSPoint(x: x, y: y))
        return await page("return reply(K.wheeled())", [:], for: target) { Self.scrolled($0) }
    }

    private static func scrolled(_ reply: PageReply) -> ToolOutput {
        .text("Kaydırıldı: \(reply.text ?? "")" + (reply.target.map { "\nÖğe: \($0.line)" } ?? "") + "\n" + reply.reaction())
    }

    func hover(at point: NSPoint) async { _ = await reply("K.hover(x, y); return reply({status: 'ok'})", ["x": Double(point.x), "y": Double(point.y)]) }

    private func select(_ option: String, in target: PageTarget) async -> ToolOutput {
        let chosen = await reply(PageScript.onTarget("return reply(K.choose(t, option))"), ["target": target.script, "option": option])
        guard case .success(let first) = chosen else { return chosen.output }
        guard first.status == "custom" else { return describe(first, for: target) { .text("Seçildi: \($0.items?.first?.name ?? option) → \($0.target?.line ?? "")\n" + $0.reaction(showsState: false)) } }
        // Sayfanın kendi menüsü: açılır, seçenek görünene kadar beklenir ve seçeneğe tıklanır.
        if first.flag != true {
            let opened = await press(target)
            guard case .success(let (aim, _)) = opened else { return opened.output }
            guard aim.status == "ok" else { return describe(aim, for: target) { _ in .text("") } }
        }
        let end = Date().addingTimeInterval(5)
        while true {
            let picked = await reply("return reply(K.option(option))", ["option": option])
            guard case .success(let result) = picked else { return picked.output }
            if result.status == "nooption", Date() < end {
                try? await Task.sleep(for: .milliseconds(200))
                continue
            }
            guard result.status == "ok", let ref = result.target?.ref, let choice = PageTarget(["ref": ref]) else { return describe(result, for: target) { _ in .text("") } }
            let pressed = await press(choice)
            guard case .success(let (aim, reaction)) = pressed else { return pressed.output }
            return describe(aim, for: choice) { .text("Seçildi: \($0.target?.line ?? option) → \(first.target?.line ?? target.label)\n\(reaction)") }
        }
    }

    /// Dosya seçicisini açan öğeye tıklar; seçiciyi kullanıcı yerine bu dosyayla yanıtlar.
    /// Açık sayfanın sitesi; izin sorusunda gösterilir ve onay yalnızca onun için geçerlidir.
    private var site: String { webView.url?.host() ?? webView.url?.scheme ?? "" }

    /// Dosya izinli klasörlerde değilse kullanıcıya sorar. Yüklenebilecekse `nil` döner.
    func requestUpload(_ arguments: [String: Any]) async -> ToolProblem? {
        guard PageTarget(arguments) != nil, let path = arguments["path"] as? String else { return ToolProblem("Hedef ve path gerekli.") }
        if case .success = BrowserToolPolicy.uploadFile(path, roots: uploadRoots) { return nil }
        let file: URL, site = site
        switch BrowserToolPolicy.askableFile(path) {
        case .failure(let problem): return problem
        case .success(let found): file = found
        }
        switch await askUpload(file, site) {
        case .once, .folder:
            approvedUploads[file] = site
            return nil
        case .refused:
            return ToolProblem("Kullanıcı bu dosyanın yüklenmesine izin vermedi: \(path)\nYeniden denemeden önce kullanıcıya sor.")
        case .unanswered:
            return ToolProblem("Dosya proje klasörünün dışında ve kullanıcı Mac'teki izin sorusunu yanıtlamadı: \(path)\nKullanıcıya haber ver; hazır olunca yeniden dene. Kullanıcı Ayarlar › Tarayıcı'dan klasör de ekleyebilir.")
        }
    }

    /// Onay tek kullanımlıktır ve soru sorulduğu andaki site için geçerlidir.
    private func allowedUpload(_ path: String) -> Result<URL, ToolProblem> {
        let allowed = BrowserToolPolicy.uploadFile(path, roots: uploadRoots)
        if case .success = allowed { return allowed }
        guard case .success(let file) = BrowserToolPolicy.askableFile(path), let approved = approvedUploads.removeValue(forKey: file) else { return allowed }
        guard approved == site else { return .failure(ToolProblem("Kullanıcı \(approved) için izin verdi ama sayfa bu sırada değişti. Yeniden dene.")) }
        return .success(file)
    }

    private func upload(_ file: URL, to target: PageTarget) async -> ToolOutput {
        let address = webView.url, generation = pageGeneration
        pendingUpload = file
        defer { pendingUpload = nil }
        let clicked = await press(target)
        guard case .success(let (result, _)) = clicked else { return clicked.output }
        guard result.status == "ok" else { return describe(result, for: target) { _ in .text("") } }
        let end = Date().addingTimeInterval(5)
        while pendingUpload != nil, Date() < end { try? await Task.sleep(for: .milliseconds(50)) }
        guard pendingUpload == nil else { return .failure("Dosya seçici açılmadı: \(result.target?.line ?? target.label)\nYükleme düğmesini ya da dosya alanını hedefle.") }
        await settle()
        let change = await reaction("K.changes()", since: address, generation).text
        return .text("Yüklenmek üzere seçildi: \(file.lastPathComponent) → \(result.target?.line ?? target.label)\n\(change)")
    }

    private func evaluate(_ code: String) async -> ToolOutput {
        let allowed = allowsScripts ? "true" : BrowserToolPolicy.localPageCheck
        let body = """
        if (!(\(allowed))) return '!';
        const kokpitResult = await (async () => { \(code)
        })();
        return '=' + (typeof kokpitResult === 'string' ? kokpitResult : (JSON.stringify(kokpitResult) ?? String(kokpitResult)))
        """
        let result = await script(body)
        guard case .value(let text, _) = result else { return .failure(result.problem) }
        guard text.hasPrefix("=") else {
            return .failure("Bu sitede JavaScript çalıştırmaya izin yok. Yerel sunucu sayfalarında çalışır; diğer siteler için kullanıcı Ayarlar › Tarayıcı'dan izin verebilir. snapshot, inspect, click ve type_text izin gerektirmez.")
        }
        return .text(String(text.dropFirst().prefix(40_000)))
    }

    // MARK: Bekleme

    private static func timeout(_ arguments: [String: Any]) -> Double { min(max((arguments["timeout"] as? NSNumber)?.doubleValue ?? 15, 0.5), 60) }

    /// Koşul sağlanınca `nil`, sağlanmazsa nedeni döner. Beklerken sayfa değişebilir; o andaki hata yeniden denenir.
    private func waitFor(text: String, selector: String, gone: Bool, timeout: Double) async -> String? {
        let end = Date().addingTimeInterval(timeout), query: [String: Any] = text.isEmpty ? ["selector": selector] : ["text": text]
        var problem = ""
        repeat {
            switch await reply("return JSON.stringify({status: 'ok', flag: K.present(query)})", ["query": query]) {
            case .success(let result):
                if result.flag == !gone { return nil }
                problem = ""
            case .failure(let error): problem = "\n" + error.message
            }
            try? await Task.sleep(for: .milliseconds(200))
        } while Date() < end
        return "\(text.isEmpty ? selector : "\"\(text)\"") \(timeout.formatted()) saniyede \(gone ? "kaybolmadı" : "görünmedi").\(problem)"
    }

    /// Bir saniye boyunca yeni kaynak yüklenmeyen ve içeriği değişmeyen sayfa durulmuş sayılır.
    private func waitUntilQuiet(timeout: Double) async -> String? {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if case .success(let result) = await reply("return JSON.stringify({status: 'ok', flag: K.quiet() >= 1000})", [:]), result.flag == true, !webView.isLoading {
                _ = await reply("K.unwatch(); return JSON.stringify({status: 'ok'})", [:])
                return nil
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
        _ = await reply("K.unwatch(); return JSON.stringify({status: 'ok'})", [:])
        return "Sayfa \(timeout.formatted()) saniyede durulmadı; ağ istekleri ya da içerik değişiklikleri sürüyor."
    }

    // MARK: Betik ve yanıtı

    private func reply(_ body: String, _ arguments: [String: Any]) async -> Result<PageReply, ToolProblem> {
        let result = await script(PageScript.library + body, arguments.merging(["gen": pageGeneration]) { $1 }, in: Self.toolWorld)
        guard case .value(let text, _) = result else { return .failure(ToolProblem(result.problem)) }
        guard let reply = try? JSONDecoder().decode(PageReply.self, from: Data(text.utf8)) else { return .failure(ToolProblem("Sayfadan beklenmeyen yanıt geldi.")) }
        return .success(reply)
    }

    private func page(_ body: String, _ arguments: [String: Any], for target: PageTarget? = nil, success: (PageReply) -> ToolOutput) async -> ToolOutput {
        let result = await reply(body, arguments)
        guard case .success(let reply) = result else { return result.output }
        return describe(reply, for: target, success: success)
    }

    private func describe(_ reply: PageReply, for target: PageTarget?, success: (PageReply) -> ToolOutput) -> ToolOutput {
        let label = target?.label ?? "", line = reply.target?.line ?? label
        let list = (reply.items ?? []).map { "- " + $0.line }.joined(separator: "\n")
        switch reply.status {
        case "ok": return success(reply)
        case "none": return .failure("Öğe bulunamadı: \(label)" + (target?.fields["selector"] == nil ? "\nYalnızca görünen öğeler aranır; snapshot ile bak ya da wait_for ile bekle." : ""))
        case "many": return .failure("\(reply.count ?? 0) öğe eşleşti; hiçbirine dokunulmadı. Doğru olanı ref ile seç:\n\(list)")
        case "stale": return .failure("Bu ref artık sayfada yok: \(label)\nYeniden snapshot al.")
        case "changed": return .failure("Bu ref'in gösterdiği öğe değişti; dokunulmadı. Şu an: \(line)")
        case "disabled": return .failure("Öğe devre dışı: \(line)")
        case "readonly": return .failure("Bu öğeye yazılamaz: \(line)")
        case "covered": return .failure("Öğenin üstünü başka bir öğe kapatıyor; dokunulmadı: \(line)\nÜstteki:\n\(list)"
            + (reply.flag == true ? "\nBu, açık bir menünün saydam arka planı olabilir; önce o menüden seç ya da press_key ile Escape bas." : ""))
        case "select": return .failure("Bu yerel bir seçim kutusu; select_option ile seç: \(line)")
        case "nooption": return .failure("Seçenek bulunamadı. Görünen seçenekler:\n\(list.isEmpty ? "(yok)" : list)")
        case "noscroll": return .failure("Bu yönde kaydırılabilen bir alan yok.")
        case "badkey": return .failure("Bilinmeyen tuş. Örnek: Enter, Escape, Tab, ArrowDown, a, Shift+Tab, Meta+a")
        default: return .failure("Sayfadan beklenmeyen yanıt geldi: \(reply.status)")
        }
    }

    private static func note(_ reply: PageReply) -> String {
        var text = ""
        if let count = reply.count, count > 1 { text += "\nNot: seçiciyle \(count) öğe eşleşti; ilki kullanıldı." }
        if let top = reply.items?.first { text += "\nNot: öğenin üstünde başka bir öğe var; gerçek fare yerine betikle tıklandı: \(top.line)" }
        return text
    }
}

private extension Result where Failure == ToolProblem {
    var problem: ToolProblem {
        if case .failure(let problem) = self { return problem }
        return ToolProblem("")
    }
    var output: ToolOutput { .failure(problem.message) }
}
