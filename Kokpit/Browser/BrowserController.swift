import AppKit
import Observation
import WebKit

enum ToolOutput: Equatable, Sendable {
    case text(String)
    case image(Data, note: String? = nil)
    case failure(String)
}

/// Dahili tarayıcının tek bir sekmesi. Çerezler hesap başına ayrı depoda tutulur.
@MainActor
@Observable
final class BrowserController: NSObject, Identifiable, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    nonisolated let id = UUID()
    @ObservationIgnored let webView: PageView
    /// Sayfanın durduğu yer ve görüntü alanı.
    @ObservationIgnored let stage: BrowserStage
    /// Sayfanın yüklenmiş adresi; boş sekmede `nil`.
    private(set) var currentURL: String?
    /// Sayfa yeni pencere istediğinde (target="_blank", window.open) çağrılır; pencerenin açıldığı sekmeyi döner.
    @ObservationIgnored var onNewWindow: ((WKWebViewConfiguration) -> BrowserController?)?
    /// Sayfa kendi penceresini kapattığında (`window.close()`) çağrılır.
    @ObservationIgnored var onClose: (() -> Void)?
    /// Sekmeyi kullanıcı değil, başka bir sayfa açtı.
    @ObservationIgnored var isOpenedByPage = false
    /// İnen dosyalar; projenin bütün sekmeleri aynı listeyi kullanır.
    @ObservationIgnored var downloads = BrowserDownloads()
    /// Tarayıcının açamadığı adresi (`mailto:`, `zoommtg:`) ait olduğu uygulamada açar.
    @ObservationIgnored var openInOtherApp: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var addressText = ""
    private(set) var pageTitle = ""
    /// Sitenin simgesi; sayfa yüklenince bulunur, başka siteye geçince silinir.
    private(set) var icon: NSImage?
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var console: [String] = []
    /// Claude'un tarayıcıyı en son kullandığı an; "Claude kullanıyor" göstergesi buna bakar.
    private(set) var lastClaudeUse: Date?
    /// Kapalıyken Claude'un araç çağrıları reddedilir.
    var allowsClaude = true
    /// Claude yerel sunucu dışındaki sayfalarda da JavaScript çalıştırabilir.
    @ObservationIgnored var allowsScripts = false
    /// Claude'un dosya yükleyebileceği klasörler.
    @ObservationIgnored var uploadRoots: [URL] = []
    /// Bu klasörlerin dışındaki dosya için kullanıcıya sorar: dosya ve açık sayfanın sitesi.
    @ObservationIgnored var askUpload: (URL, String) async -> UploadPermission.Answer = { _, _ in .unanswered }
    /// Kullanıcının bu çağrı için onayladığı dosyalar ve onayladığı site.
    @ObservationIgnored var approvedUploads: [URL: String] = [:]
    /// Claude'un yüklemek istediği dosya; sayfa dosya seçiciyi açınca bir kez verilir.
    @ObservationIgnored var pendingUpload: URL?
    /// Her yeni sayfada artar; öğe referansları önceki sayfayla karışmaz.
    @ObservationIgnored private(set) var pageGeneration = 0
    /// Kullanıcı sayfada bir öğe seçiyor.
    private(set) var isPicking = false
    @ObservationIgnored private var onPick: ((PickedElement) -> Void)?
    @ObservationIgnored var onURLChange: ((String) -> Void)?
    /// Son yüklemenin hatası; yeni yükleme başlayınca silinir.
    private(set) var loadError: LoadError?
    /// Kullanıcı adres alanında; sayfanın kendi adresi yazdığını ezmez.
    @ObservationIgnored var isEditingAddress = false
    @ObservationIgnored private var loadWaiters: [UUID: CheckedContinuation<LoadOutcome, Never>] = [:]
    @ObservationIgnored private var runningTools = 0
    @ObservationIgnored private var isInputBusy = false
    @ObservationIgnored private var inputWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    struct LoadError: Equatable {
        var message: String
        var address: String?
    }

    /// Sayfanın hatalarını konsol listesine taşır. `fetch` ve `XMLHttpRequest` sarmalanmaz: sayfa kendi işlevlerini bulmalı.
    /// Yüklenemeyen kaynağın adresi sorgusuz yazılır; sorguda oturum anahtarı olabilir.
    private static let consoleScript = """
    (function(){function send(l,a){try{window.webkit.messageHandlers.kokpit.postMessage(l+': '+Array.from(a).map(function(x){try{return typeof x==='string'?x:JSON.stringify(x)}catch(e){return String(x)}}).join(' '))}catch(e){}}
    function reason(r){try{if(r instanceof Event)return r.type+' olayı'+(r.target&&r.target.src?' — '+String(r.target.src).split('?')[0]:'');return (r&&r.message)||String(r)}catch(e){return 'bilinmiyor'}}
    ['error','warn'].forEach(function(l){var o=console[l];console[l]=function(){send(l,arguments);o.apply(console,arguments)}});
    window.addEventListener('error',function(e){var t=e.target;
      if(t&&t!==window&&t.tagName){var u=t.src||t.href;if(u)send('error',['Yüklenemedi: <'+t.tagName.toLowerCase()+'> '+String(u).split('?')[0]]);return}
      send('error',[e.message+' — '+(e.filename||'')+':'+(e.lineno||'')])},true);
    window.addEventListener('unhandledrejection',function(e){send('error',['Unhandled rejection: '+reason(e.reason)])});})();
    """

    /// `dataStore` verilmezse hesabın kalıcı deposu kullanılır.
    convenience init(account: Account, dataStore: WKWebsiteDataStore? = nil) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore ?? Self.dataStore(for: account)
        configuration.applicationNameForUserAgent = BrowserIdentity.applicationName
        // Varsayılan ayar, pencerede olmayan sayfayı (kapalı panel, seçili olmayan sekme) bütünüyle dondurur: istekleri ve
        // oturum yenilemesi yarıda kalır, Claude'un açtığı sayfa boş görünür. Kısılmış çalışma işlemciyi yine sınırlar.
        configuration.preferences.inactiveSchedulingPolicy = .throttle
        self.init(configuration: configuration)
    }

    /// Açılır pencerede WebKit'in verdiği yapılandırma kullanılır; depo, kimlik ve açan sayfayla bağ onunla gelir.
    init(configuration: WKWebViewConfiguration) {
        // Açan sekmenin ileti alıcısı paylaşılmasın.
        configuration.userContentController = WKUserContentController()
        webView = PageView(frame: NSRect(origin: .zero, size: BrowserViewport.desktopSize), configuration: configuration)
        stage = BrowserStage(webView: webView)
        super.init()
        #if DEBUG
        // Safari'nin Web Denetçisi başarısız istekleri adresiyle gösterir.
        webView.isInspectable = true
        #endif
        configuration.userContentController.addUserScript(WKUserScript(source: Self.consoleScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        configuration.userContentController.add(self, name: "kokpit")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        // Tek sayfalık uygulamalar adresi yükleme olmadan değiştirir; gezinme olayları gelmez.
        let refresh: @Sendable (WKWebView) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.sync() } }
        observations = [
            webView.observe(\.url) { view, _ in refresh(view) },
            webView.observe(\.title) { view, _ in refresh(view) },
            webView.observe(\.canGoBack) { view, _ in refresh(view) },
            webView.observe(\.canGoForward) { view, _ in refresh(view) },
            webView.observe(\.isLoading) { view, _ in refresh(view) },
        ]
    }

    /// Hesabın çerezlerinin ve site verilerinin deposu.
    static func dataStore(for account: Account) -> WKWebsiteDataStore {
        account.isDefault ? .default() : WKWebsiteDataStore(forIdentifier: account.id)
    }

    /// Sekme şeridinde görünen ad: sayfa başlığı, yoksa adresin sunucusu.
    var displayTitle: String {
        if !pageTitle.isEmpty { return pageTitle }
        if let currentURL, let host = URL(string: currentURL)?.host() { return host }
        return String(localized: "Yeni sekme")
    }

    /// Sekme kapanırken çağrılır: yüklemeyi durdurur ve sayfayla bağını keser.
    func teardown() {
        cancelPicking()
        observations = []
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "kokpit")
        resumeWaiters(.failed("Tarayıcı sekmesi kapandı."))
        stage.close()
    }

    /// Adres çubuğuna yazılanı URL'ye çevirir. Yalnızca http ve https açılır.
    nonisolated static func normalizedURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        let withScheme: String
        if trimmed.contains("://") {
            withScheme = trimmed
        } else if trimmed.hasPrefix("localhost") || trimmed.hasPrefix("127.0.0.1") || trimmed.hasPrefix("[::1]") {
            withScheme = "http://" + trimmed
        } else {
            withScheme = "https://" + trimmed
        }
        guard let url = URL(string: withScheme), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    static func withoutFragment(_ url: URL) -> String {
        url.absoluteString.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
    }

    @discardableResult
    func open(_ text: String) -> Bool {
        guard let url = Self.normalizedURL(text) else { return false }
        webView.load(URLRequest(url: url))
        return true
    }

    /// Sayfayı yeniler; son yükleme başarısız olduysa (sunucu o an kapalıydı gibi) aynı adresi yeniden dener.
    func reload() {
        if let loadError {
            open(loadError.address ?? addressText)
        } else if webView.url == nil {
            open(addressText)
        } else {
            webView.reload()
        }
    }

    func clearConsole() { console.removeAll() }

    // MARK: Kullanıcının Claude'a gönderdikleri

    /// Sayfanın görünen kısmını PNG olarak verilen klasöre yazar; dosyanın yolunu döner.
    func saveScreenshot(to directory: URL) async -> String? {
        guard webView.bounds.width > 0, let image = try? await webView.takeSnapshot(configuration: WKSnapshotConfiguration()),
              let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return nil }
        let file = directory.appending(path: "tarayici-\(UUID().uuidString.prefix(8)).png")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try png.write(to: file, options: .atomic)
            return file.path(percentEncoded: false)
        } catch {
            return nil
        }
    }

    /// Öğe seçme kipini açar: kullanıcı sayfada bir öğeye tıklayınca `completion` çağrılır. Esc vazgeçer.
    func pickElement(_ completion: @escaping (PickedElement) -> Void) {
        onPick = completion
        isPicking = true
        // Esc sayfaya gitsin.
        stage.visibleWindow?.makeFirstResponder(webView)
        webView.evaluateJavaScript(Self.pickerScript)
    }

    func cancelPicking() {
        guard isPicking else { return }
        isPicking = false
        onPick = nil
        webView.evaluateJavaScript("window.__kokpitPickCancel && window.__kokpitPickCancel()")
    }

    private static let pickerScript = """
    (function(){
      if (window.__kokpitPickCancel) window.__kokpitPickCancel();
      var last=null, old='';
      function mark(e){ if(last){last.style.outline=old} last=e; if(e){old=e.style.outline; e.style.outline='2px solid #0a84ff'} }
      function selector(e){ var parts=[]; while(e && e.nodeType===1 && parts.length<5){ var s=e.tagName.toLowerCase();
        if(e.id){ parts.unshift(s+'#'+CSS.escape(e.id)); break }
        var c=(e.getAttribute('class')||'').trim().split(/\\s+/).filter(Boolean).slice(0,2).map(function(x){return '.'+CSS.escape(x)}).join('');
        var p=e.parentElement; if(p){ var same=Array.prototype.filter.call(p.children,function(x){return x.tagName===e.tagName}); if(same.length>1) c+=':nth-of-type('+(same.indexOf(e)+1)+')' }
        parts.unshift(s+c); e=p } return parts.join(' > ') }
      function over(ev){ mark(ev.target) }
      function stop(){ mark(null); document.removeEventListener('mouseover',over,true); document.removeEventListener('click',click,true); document.removeEventListener('keydown',key,true); window.__kokpitPickCancel=null }
      function click(ev){ ev.preventDefault(); ev.stopPropagation(); var e=ev.target; stop();
        window.webkit.messageHandlers.kokpit.postMessage({pick:{selector:selector(e), html:(e.outerHTML||'').slice(0,1500), text:(e.innerText||'').trim().slice(0,300)}}) }
      function key(ev){ if(ev.key==='Escape'){ stop(); window.webkit.messageHandlers.kokpit.postMessage({pick:null}) } }
      document.addEventListener('mouseover',over,true); document.addEventListener('click',click,true); document.addEventListener('keydown',key,true);
      window.__kokpitPickCancel=stop;
    })();
    """

    // MARK: Claude'un araçları

    /// WebKit engellenen bir isteği bazen didFail yerine about:blank ile tamamlar.
    func navigationResult(target: URL, loadedURL: URL?, title: String?) -> ToolOutput {
        guard let loadedURL, let scheme = loadedURL.scheme?.lowercased(), ["http", "https"].contains(scheme),
              loadedURL.host()?.isEmpty == false else {
            let message = "Tarayıcı istenen web sayfasını yükleyemedi."
            loadError = LoadError(message: String(localized: "Tarayıcı istenen web sayfasını yükleyemedi."), address: target.absoluteString)
            if !isEditingAddress { addressText = target.absoluteString }
            return .failure("Açılamadı: \(target.absoluteString)\n\(message)")
        }
        return .text("Açıldı: \(loadedURL.absoluteString)\nBaşlık: \(title ?? "")")
    }

    func runTool(_ name: String, arguments: [String: Any]) async -> ToolOutput {
        guard allowsClaude else { return .failure(Self.takenOver) }
        // Soru, öteki araç çağrılarını bekletmesin ve sayfanın kutularını kapatmasın diye araç başlamadan sorulur.
        if name == "upload_file", let problem = await requestUpload(arguments) { return .failure(problem.message) }
        guard allowsClaude else { return .failure(Self.takenOver) }
        lastClaudeUse = Date()
        runningTools += 1
        defer {
            runningTools -= 1
            lastClaudeUse = Date()
        }
        // Yeni görünür olan sayfanın bekleyen çizimleri ve görünürlük gözlemleri işlensin.
        if stage.wake() { try? await Task.sleep(for: .milliseconds(200)) }
        let known = Set(downloads.items.map(\.id))
        guard Self.inputTools.contains(name) else { return await noteDownloads(since: known, in: perform(name, arguments)) }
        // Aynı anda gelen iki çağrının tuşları ve fare olayları birbirine karışmasın.
        await lockInput()
        defer { unlockInput() }
        guard allowsClaude else { return .failure(Self.takenOver) }
        return await noteDownloads(since: known, in: perform(name, arguments))
    }

    private static let inputTools: Set = ["click", "type_text", "press_key", "scroll", "select_option", "upload_file"]
    private static let takenOver = "Kullanıcı tarayıcının kontrolünü aldı. Devam etmeden önce kullanıcıya sor."

    private func lockInput() async {
        guard isInputBusy else { return isInputBusy = true }
        await withCheckedContinuation { inputWaiters.append($0) }
    }

    private func unlockInput() {
        if inputWaiters.isEmpty { isInputBusy = false } else { inputWaiters.removeFirst().resume() }
    }

    enum LoadOutcome: Sendable {
        case finished, timedOut
        /// Adres sayfa değil, dosyaydı.
        case downloaded
        case failed(String)
    }

    enum ScriptOutcome: Sendable {
        case value(text: String, flag: Bool)
        case failed(String)
        case timedOut

        var problem: String {
            switch self {
            case .value: ""
            case .failed(let message): "Sayfada çalıştırılamadı: \(message)"
            case .timedOut: "Sayfa 15 saniyede yanıt vermedi."
            }
        }
    }

    /// Sayfada betik çalıştırır. Yanıt vermeyen sayfa (sonsuz döngü, hiç bitmeyen söz) çağrıyı sonsuza dek bekletmez.
    func script(_ body: String, _ arguments: [String: Any] = [:], in world: WKContentWorld = .page) async -> ScriptOutcome {
        await withCheckedContinuation { continuation in
            let gate = Gate(continuation)
            webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: world) { result in
                switch result {
                case .success(let value): gate.finish(.value(text: value as? String ?? "", flag: value as? Bool ?? false))
                case .failure(let error): gate.finish(.failed(error.localizedDescription))
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(15))
                gate.finish(.timedOut)
            }
        }
    }

    func waitForLoad() async -> LoadOutcome {
        let id = UUID()
        return await withCheckedContinuation { continuation in
            loadWaiters[id] = continuation
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(20))
                self?.loadWaiters.removeValue(forKey: id)?.resume(returning: .timedOut)
            }
        }
    }

    /// Tıklama gezinme başlatabilir; kısa bir an bekleyip yükleme sürüyorsa bitmesini bekler.
    func settle() async {
        try? await Task.sleep(for: .milliseconds(300))
        if webView.isLoading { _ = await waitForLoad() }
    }

    private func resumeWaiters(_ outcome: LoadOutcome) {
        let waiters = loadWaiters.values
        loadWaiters.removeAll()
        waiters.forEach { $0.resume(returning: outcome) }
    }

    private func sync() {
        pageTitle = webView.title ?? ""
        isLoading = webView.isLoading
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        // Adres yalnızca sayfa değişince yazılır; kullanıcının yazmakta olduğu ezilmez.
        if let url = webView.url?.absoluteString, url != "about:blank", url != currentURL {
            if !isEditingAddress { addressText = url }
            if URL(string: url)?.host() != currentURL.flatMap({ URL(string: $0)?.host() }) { icon = nil }
            currentURL = url
            onURLChange?(url)
        }
    }

    /// Sayfanın belirttiği simge, yoksa `/favicon.ico`. Çerez gönderilmeden istenir ve diske yazılmaz.
    private func loadIcon() async {
        guard let page = webView.url, let origin = URL(string: "/favicon.ico", relativeTo: page)?.absoluteURL else { return }
        let outcome = await script("const l = document.querySelectorAll('link[rel~=\"icon\" i]'); return l.length ? l[l.length - 1].href : ''")
        var candidates = [origin.absoluteString]
        if case .value(let text, _) = outcome, !text.isEmpty { candidates.insert(text, at: 0) }
        for address in candidates {
            guard let data = await Self.iconData(address), let image = NSImage(data: data), image.isValid else { continue }
            // İstek sürerken başka siteye geçildiyse simge ona ait değildir.
            if webView.url?.host() == page.host() { icon = image }
            return
        }
    }

    private static let iconSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()

    nonisolated static func iconData(_ text: String, limit: Int = 1_000_000) async -> Data? {
        // `URL` gömülü simgenin metnini yeniden kodlar; ham haliyle çözülür.
        if text.lowercased().hasPrefix("data:") {
            guard text.count <= limit, let comma = text.firstIndex(of: ",") else { return nil }
            let body = String(text[text.index(after: comma)...]).removingPercentEncoding ?? ""
            return text[..<comma].hasSuffix(";base64") ? Data(base64Encoded: body) : Data(body.utf8)
        }
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), let (data, response) = try? await iconSession.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty, data.count <= limit else { return nil }
        return data
    }

    /// Adres alanında boştayken duran kısa hali: sitenin adı. Yerel sunucuda kapı ve yol da görünür.
    nonisolated static func shortAddress(_ text: String) -> String {
        guard let url = normalizedURL(text), let host = url.host() else { return text }
        let port = url.port.map { ":\($0)" } ?? ""
        if ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host) { return host + port + (url.path() == "/" ? "" : url.path()) }
        return (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host) + port
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadError = nil
        sync()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // Yükleme başlarken değil, sayfa değişirken temizlenir: iptal edilen istekler ("Load failed") eski sayfanındır.
        console.removeAll()
        pageGeneration += 1
        // Önceki sayfadaki tıklama yeni sayfaya izin vermez.
        self.webView.forgetUserInput()
        // Seçme betiği eski sayfayla birlikte gitti.
        cancelPicking()
        sync()
        if !isEditingAddress, let currentURL { addressText = currentURL }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        sync()
        resumeWaiters(.finished)
        Task { await loadIcon() }
    }

    /// Sekmede henüz hiçbir sayfa açılmadı.
    private var isBlank: Bool { webView.backForwardList.currentItem == nil && pageTitle.isEmpty }

    /// Bu yöntem olmadan WebKit, açamadığı her adresi sormadan macOS'e verir: sayfa kendiliğinden başka uygulama açabilir, uygulama
    /// yoksa kullanıcının önüne "uygulama yok" penceresi gelir. TikTok sayfaları her yüklemede `bytedance:` ister.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler(isForOtherApp(navigationAction) ? .cancel : navigationAction.shouldPerformDownload ? .download : .allow)
    }

    /// Tarayıcının açamadığı bir adres istendi. Uygulaması yalnızca kullanıcı bu sayfaya az önce dokunduysa açılır.
    private func isForOtherApp(_ action: WKNavigationAction) -> Bool {
        guard let url = action.request.url, let scheme = url.scheme, !WKWebView.handlesURLScheme(scheme) else { return false }
        // Tıklanan bağlantının uygulaması yoksa bunu macOS söyler; betiğin isteği sessizce düşer.
        if webView.wasJustUsedByUser, action.navigationType == .linkActivated || NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
            openInOtherApp(url)
        } else if isDrivenByClaude {
            console.append("engellendi: sayfa başka bir uygulama açmak istedi — \(scheme):")
        }
        return true
    }

    /// Tarayıcının gösteremediği türler ve sunucunun "ek" olarak gönderdiği dosyalar iner. Bu yöntem ve aşağıdakiler
    /// olmadan WebKit indirmeleri sessizce iptal eder.
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let disposition = (navigationResponse.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        let isAttachment = disposition.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment")
        return isAttachment || !navigationResponse.canShowMIMEType ? .download : .allow
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        downloads.add(download)
        // Dosya için açılan pencerede gösterilecek sayfa yoktur.
        if navigationResponse.isForMainFrame, isOpenedByPage, isBlank { Task { onClose?() } }
    }

    /// `download` özniteliği olan bağlantı.
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { downloads.add(download) }

    /// Sağ tık menüsündeki indirme komutları. WebKit'in açık başlıklarında yoktur; çağrılmazsa yalnızca o komutlar çalışmaz.
    @objc(_webView:contextMenuDidCreateDownload:)
    func webView(_ webView: WKWebView, contextMenuDidCreate download: WKDownload) { downloads.add(download) }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { failed(error) }

    private func failed(_ error: any Error) {
        let error = error as NSError
        sync()
        // Yeni bir gezinme öncekini iptal eder; bekleyen yenisinin sonucunu bekler.
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled {
            if !webView.isLoading { resumeWaiters(.failed("Yükleme durduruldu.")) }
            return
        }
        // "Frame load interrupted": adres indirmeye dönüştü, açık sayfa yerinde kaldı.
        if error.domain == "WebKitErrorDomain", error.code == 102 {
            if isBlank {
                // WebKit yüklenmekte olan adresi de sayfanın adresi sayar; saklanırsa dosya her açılışta yeniden iner.
                currentURL = nil
                onURLChange?("")
            }
            if !isEditingAddress { addressText = currentURL ?? "" }
            return resumeWaiters(.downloaded)
        }
        let address = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.absoluteString
        console.append("error: Sayfa açılamadı — \(error.localizedDescription)")
        loadError = LoadError(message: error.localizedDescription, address: address)
        if let address, !isEditingAddress { addressText = address }
        resumeWaiters(.failed(error.localizedDescription))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loadError = LoadError(message: String(localized: "Sayfa beklenmedik biçimde kapandı."), address: currentURL)
        resumeWaiters(.failed("Sayfa beklenmedik biçimde kapandı."))
    }

    // MARK: WKUIDelegate

    /// Yeni pencere isteyen sayfa yeni bir sekmede açılır. Yalnızca http, https ve adresi sonradan verilen boş pencere.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        let address = navigationAction.request.url?.absoluteString ?? ""
        guard !isForOtherApp(navigationAction), navigationAction.targetFrame == nil, ["", "about:blank"].contains(address) || Self.normalizedURL(address) != nil else { return nil }
        if let tab = onNewWindow?(configuration) { return tab.webView }
        // Sekme sınırı doluysa adres bu sekmede açılır.
        open(address)
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) { onClose?() }

    /// Claude'un aracı çalışırken açılan kutuyu kimse yanıtlamaz; sayfa ve araç çağrısı kilitlenmesin diye kendiliğinden kapanır.
    private var isDrivenByClaude: Bool { runningTools > 0 }

    private func ask(_ message: String, frame: WKFrameInfo, cancellable: Bool, field: NSTextField? = nil) async -> Bool {
        guard let window = stage.visibleWindow else { return false }
        let alert = NSAlert()
        alert.messageText = frame.securityOrigin.host.isEmpty ? String(localized: "Sayfa") : String(localized: "\(frame.securityOrigin.host) diyor ki")
        alert.informativeText = String(message.prefix(2000))
        alert.addButton(withTitle: String(localized: "Tamam"))
        if cancellable { alert.addButton(withTitle: String(localized: "Vazgeç")) }
        if let field {
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
        }
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        if isDrivenByClaude { return console.append("alert: \(message.prefix(2000))") }
        _ = await ask(message, frame: frame, cancellable: false)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        if isDrivenByClaude {
            console.append("confirm (kendiliğinden reddedildi): \(message.prefix(2000))")
            return false
        }
        return await ask(message, frame: frame, cancellable: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        if isDrivenByClaude {
            console.append("prompt (kendiliğinden kapatıldı): \(prompt.prefix(2000))")
            return nil
        }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        return await ask(prompt, frame: frame, cancellable: true, field: field) ? field.stringValue : nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        if let file = pendingUpload {
            pendingUpload = nil
            return [file]
        }
        guard !isDrivenByClaude, let window = stage.visibleWindow else { return nil }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
    }

    /// PDF görüntüleyicinin kaydet düğmesi. WebKit'in açık başlıklarında yoktur; çağrılmazsa yalnızca o düğme çalışmaz.
    @objc(_webView:saveDataToFile:suggestedFilename:mimeType:originatingURL:)
    func webView(_ webView: WKWebView, saveDataToFile data: Data, suggestedFilename: String, mimeType: String, originatingURL: URL) {
        downloads.save(data, suggestedName: suggestedFilename)
    }

    // MARK: WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // Öğe seçimi yalnızca kullanıcı seçme kipini açtıysa kabul edilir; sayfa kendiliğinden gönderemez.
        if let body = message.body as? [String: Any], body.keys.contains("pick") {
            guard isPicking else { return }
            let completion = onPick
            isPicking = false
            onPick = nil
            if let pick = body["pick"] as? [String: Any], let selector = pick["selector"] as? String {
                completion?(PickedElement(selector: selector, html: pick["html"] as? String ?? "", text: pick["text"] as? String ?? ""))
            }
            return
        }
        guard let text = message.body as? String else { return }
        console.append(String(text.prefix(2000)))
        if console.count > 100 { console.removeFirst(console.count - 100) }
    }
}

/// İki yoldan bitebilen beklemeyi (yanıt ya da süre) bir kez sürdürür.
@MainActor
private final class Gate<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) { self.continuation = continuation }

    func finish(_ value: Value) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

/// Kullanıcının sayfada seçtiği öğe.
struct PickedElement: Equatable, Sendable {
    var selector: String
    var html: String
    var text: String

    /// Claude'a yazılacak metin. Sayfa içeriği güvenilmez olduğu için alıntı olarak verilir.
    func prompt(address: String) -> String {
        var lines = [String(localized: "Tarayıcıdaki şu öğe hakkında (\(address)):"), String(localized: "Seçici: \(selector)")]
        if !text.isEmpty { lines.append(String(localized: "Görünen metin: \(text)")) }
        lines.append("HTML:\n\(html)")
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Bir projenin tarayıcı sekmeleri. Her zaman en az bir sekme vardır; Claude'un araçları seçili sekmede çalışır.
@MainActor
@Observable
final class BrowserTabs {
    static let limit = 12

    private(set) var tabs: [BrowserController]
    private(set) var selectedID: BrowserController.ID
    /// Kapalıyken Claude'un araç çağrıları bütün sekmelerde reddedilir.
    var allowsClaude = true {
        didSet { tabs.forEach { $0.allowsClaude = allowsClaude } }
    }
    /// Sekmelerin görüntü alanı. Claude `viewport` aracıyla, kullanıcı panelin menüsünden değiştirir.
    var viewport = BrowserViewport.desktop {
        didSet { tabs.forEach { $0.stage.viewport = viewport } }
    }
    /// Claude'un araç çağrısından önce ayarlardan ve projeden alınır.
    @ObservationIgnored var allowsScripts = false
    @ObservationIgnored var uploadRoots: [URL] = []
    @ObservationIgnored var askUpload: (URL, String) async -> UploadPermission.Answer = { _, _ in .unanswered }
    @ObservationIgnored let account: Account
    let downloads: BrowserDownloads
    /// Açık adresler ve seçili sekmenin adresi değişince çağrılır (kaldığı yerden açılış için).
    @ObservationIgnored var onChange: (([String], String?) -> Void)?
    /// Sayfa kapanınca (kullanıcı ya da sayfanın kendisi kapattı) çağrılır; ayrı penceresi varsa o da kapansın diye.
    @ObservationIgnored var onPageClosed: ((BrowserController.ID) -> Void)?
    /// Sayfanın kendisi yeni bir sayfa açınca çağrılır; yan panel onu göstersin diye.
    @ObservationIgnored var onPageOpened: (() -> Void)?
    /// Ayrı penceredeki sayfalar. Sekme takımında kalırlar; yalnızca yan panelin şeridinde görünmezler.
    private(set) var detached: Set<BrowserController.ID> = []
    private var panelID: BrowserController.ID?

    @ObservationIgnored private let dataStore: WKWebsiteDataStore?
    /// Açılır pencereyi hangi sekmenin açtığı; pencere kendini kapatınca oraya dönülür.
    @ObservationIgnored private var openers: [BrowserController.ID: BrowserController.ID] = [:]

    init(account: Account, urls: [String] = [], selected: String? = nil, dataStore: WKWebsiteDataStore? = nil, downloads: BrowserDownloads = BrowserDownloads()) {
        self.account = account
        self.downloads = downloads
        self.dataStore = dataStore
        let restored = urls.prefix(Self.limit).map { url in
            let tab = BrowserController(account: account, dataStore: dataStore)
            tab.open(url)
            return (tab, url)
        }
        let all = restored.isEmpty ? [BrowserController(account: account, dataStore: dataStore)] : restored.map(\.0)
        tabs = all
        selectedID = restored.first { $0.1 == selected }?.0.id ?? all[0].id
        all.forEach(wire)
    }

    var selected: BrowserController { tabs.first { $0.id == selectedID } ?? tabs[0] }

    /// Yan panelin şeridindeki sayfalar.
    var docked: [BrowserController] { tabs.filter { !detached.contains($0.id) } }

    /// Yan panelde görünen sayfa: seçili sayfa ayrı penceredeyse panelde en son bakılan. Hepsi ayrı penceredeyse `nil`.
    var panelPage: BrowserController? {
        let docked = docked
        return docked.first { $0.id == selectedID } ?? docked.first { $0.id == panelID } ?? docked.last
    }

    func setDetached(_ isDetached: Bool, _ id: BrowserController.ID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        if isDetached { detached.insert(id) } else { detached.remove(id) }
    }

    /// Seçili sekmenin yanında yeni bir sekme açar ve onu seçer. Sınır doluysa adres seçili sekmede açılır.
    @discardableResult
    func newTab(url: String? = nil) -> BrowserController {
        guard tabs.count < Self.limit else {
            if let url { selected.open(url) }
            return selected
        }
        let tab = BrowserController(account: account, dataStore: dataStore)
        insert(tab)
        if let url { tab.open(url) }
        select(tab.id)
        return tab
    }

    private func insert(_ tab: BrowserController) {
        wire(tab)
        tabs.insert(tab, at: (tabs.firstIndex { $0.id == selectedID } ?? tabs.count - 1) + 1)
    }

    /// Sayfanın istediği pencere; sayfayı WebKit yükler. Sınır doluysa `nil`.
    private func openWindow(_ configuration: WKWebViewConfiguration, from opener: BrowserController.ID) -> BrowserController? {
        guard tabs.count < Self.limit else { return nil }
        let tab = BrowserController(configuration: configuration)
        tab.isOpenedByPage = true
        openers[tab.id] = opener
        insert(tab)
        select(tab.id)
        onPageOpened?()
        return tab
    }

    func select(_ id: BrowserController.ID) {
        guard id != selectedID, tabs.contains(where: { $0.id == id }) else { return }
        selected.cancelPicking()
        selectedID = id
        if !detached.contains(id) { panelID = id }
        notify()
    }

    func teardown() {
        onChange = nil
        tabs.forEach { $0.teardown() }
    }

    /// Sekmeyi kapatır; son sekme kapanırsa yerine boş bir sekme açılır.
    func close(_ id: BrowserController.ID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].teardown()
        tabs.remove(at: index)
        detached.remove(id)
        onPageClosed?(id)
        if tabs.isEmpty {
            let tab = BrowserController(account: account, dataStore: dataStore)
            wire(tab)
            tabs = [tab]
        }
        let opener = openers.removeValue(forKey: id)
        if selectedID == id { selectedID = tabs.first { $0.id == opener }?.id ?? tabs[min(index, tabs.count - 1)].id }
        notify()
    }

    /// Claude'un araç çağrısı. `navigate` için `new_tab` doğruysa adres yeni sekmede açılır.
    func runTool(_ name: String, arguments: [String: Any]) async -> ToolOutput {
        if allowsClaude, name == "navigate", arguments["new_tab"] as? Bool == true { newTab() }
        if allowsClaude, name == "viewport" {
            switch BrowserViewport.parse(arguments) {
            case .failure(let problem): return .failure(problem.message)
            case .success(let new): if let new { viewport = new }
            }
        }
        let tab = selected
        tab.allowsScripts = allowsScripts
        tab.uploadRoots = uploadRoots
        tab.askUpload = askUpload
        let output = await tab.runTool(name, arguments: arguments)
        // Sonraki araçlar seçili sekmede çalışır; açılan pencere sessizce hedef değiştirmesin.
        if case .text(let text) = output, tab !== selected { return .text(text + "\nNot: yeni sekme açıldı ve seçildi; araçlar artık orada çalışır.") }
        return output
    }

    private func wire(_ tab: BrowserController) {
        tab.allowsClaude = allowsClaude
        tab.stage.viewport = viewport
        tab.downloads = downloads
        tab.onURLChange = { [weak self] _ in self?.notify() }
        tab.onNewWindow = { [weak self, id = tab.id] configuration in self?.openWindow(configuration, from: id) }
        tab.onClose = { [weak self, id = tab.id] in self?.close(id) }
    }

    private func notify() {
        onChange?(tabs.compactMap(\.currentURL), selected.currentURL)
    }
}

/// Proje başına bir sekme takımı; paneller kapansa da sayfa durumu yaşar.
@MainActor
@Observable
final class BrowserHub {
    private var all: [Project.ID: (account: Account.ID, tabs: BrowserTabs)] = [:]

    func existing(for project: Project.ID) -> BrowserTabs? { all[project]?.tabs }

    /// Kaldırılan projelerin sayfalarını kapatır.
    func prune(keeping ids: [Project.ID]) {
        for id in all.keys where !ids.contains(id) {
            let tabs = all.removeValue(forKey: id)?.tabs
            tabs?.teardown()
            tabs?.downloads.removeAll()
        }
    }

    /// Projenin sekmeleri, depoya bağlanmış olarak: açık adresler saklanır, kapanan sayfanın penceresi kaldırılır.
    func tabs(for project: Project, store: WorkspaceStore) -> BrowserTabs {
        let id = project.id
        let tabs = tabs(for: project, account: store.account(for: project)) { [weak store] in store?.setBrowserTabs($0, selected: $1, for: id) }
        if tabs.onPageClosed == nil {
            tabs.viewport = store.preferences.browserFitsPanel ? .panel : .desktop
            tabs.onPageClosed = { [weak store] in store?.forgetSidePage($0) }
            tabs.onPageOpened = { [weak store] in store?.openSideTab(.browser, for: id) }
        }
        return tabs
    }

    func tabs(for project: Project, account: Account, onChange: @escaping ([String], String?) -> Void) -> BrowserTabs {
        let existing = all[project.id]
        if let existing {
            if existing.account == account.id { return existing.tabs }
            // Hesap değişti: aynı adresler yeni hesabın çerezleriyle yeniden açılır.
            existing.tabs.teardown()
        }
        let urls = project.browserTabURLs ?? project.browserURL.map { [$0] } ?? []
        let tabs = BrowserTabs(account: account, urls: urls, selected: project.browserURL, downloads: existing?.tabs.downloads ?? BrowserDownloads())
        tabs.onChange = onChange
        all[project.id] = (account.id, tabs)
        return tabs
    }
}
