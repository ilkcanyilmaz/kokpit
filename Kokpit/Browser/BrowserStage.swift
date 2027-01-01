import AppKit
import ObjectiveC
import WebKit

/// Sayfanın yerleştiği görüntü alanı (CSS pikseli). Panelin genişliğinden bağımsızdır: dar panelde sayfa küçültülerek gösterilir,
/// böylece siteler mobil ya da kırpık düzene düşmez.
enum BrowserViewport: Equatable, Sendable {
    /// 1440 × 900; panel bundan büyükse paneli doldurur.
    case desktop
    /// Panelin kendi boyutu.
    case panel
    case fixed(width: Int, height: Int)

    static let desktopSize = NSSize(width: 1440, height: 900)
    static let widths = 320...2560, heights = 240...2000

    /// Verilen alanda sayfanın boyutu ve gösterim ölçeği.
    func layout(in area: NSSize) -> (size: NSSize, scale: Double) {
        let size: NSSize
        switch self {
        case .panel: return (area, 1)
        case .desktop:
            if area.width >= Self.desktopSize.width, area.height >= Self.desktopSize.height { return (area, 1) }
            size = Self.desktopSize
        case .fixed(let width, let height): size = NSSize(width: width, height: height)
        }
        guard area.width > 0, area.height > 0 else { return (size, 1) }
        return (size, min(area.width / size.width, area.height / size.height, 1))
    }
}

/// Bir sayfanın ekrandaki yeri. Sayfa panelde gösterilir; panel kapalıyken ya da pencere simge durumundayken Claude onu
/// kullanıyorsa ekrana hiç gelmeyen bir pencerede çalışmayı sürdürür.
///
/// WebKit görünmez saydığı sayfada `requestAnimationFrame` ve `IntersectionObserver` çalıştırmaz, zamanlayıcıları saniyede bire
/// indirir. Bölümlerini görününce oluşturan sayfalar bu yüzden yarım kalır. Claude'un kullandığı sayfa görünür sayılır; son
/// kullanımdan bir süre sonra WebKit'in olağan kısması geri gelir.
@MainActor
final class BrowserStage {
    static let lingering = Duration.seconds(120)

    let webView: WKWebView
    var viewport = BrowserViewport.desktop {
        didSet { if viewport != oldValue { layout() } }
    }
    private(set) var isAwake = false
    private weak var host: BrowserHostView?
    private var parking: ParkingWindow?
    private var sleep: Task<Void, Never>?
    private var hostObserver: (any NSObjectProtocol)?

    init(webView: WKWebView) { self.webView = webView }

    /// Sayfanın gösterildiği pencere; ekrana gelmeyen pencere sayılmaz.
    var visibleWindow: NSWindow? { webView.window is ParkingWindow ? nil : webView.window }
    var size: NSSize { webView.frame.size }
    var scale: Double { isParked || host == nil ? 1 : viewport.layout(in: host!.bounds.size).scale }
    private var isParked: Bool { webView.window is ParkingWindow }

    /// Sayfayı en az bir süre görünür tutar. Görünmezken görünür olduysa `true`; sayfanın çizilmesi için kısa bir bekleme gerekir.
    func wake() -> Bool {
        let wasVisible = isAwake && webView.window != nil && (isParked || isHostVisible)
        isAwake = true
        if isHostVisible { showInHost() } else { park() }
        announceVisibility()
        sleep?.cancel()
        sleep = Task { [weak self] in
            try? await Task.sleep(for: Self.lingering)
            guard !Task.isCancelled else { return }
            self?.rest()
        }
        return !wasVisible
    }

    /// Kullanım bitti: WebKit sayfanın görünürlüğüne yeniden kendisi karar verir.
    func rest() {
        sleep?.cancel()
        isAwake = false
        announceVisibility()
    }

    func close() {
        rest()
        hostObserver.map(NotificationCenter.default.removeObserver)
        hostObserver = nil
        if isParked { webView.removeFromSuperview() }
        parking?.contentView = nil
        parking = nil
    }

    // MARK: Panel

    fileprivate func attach(_ view: BrowserHostView) {
        host = view
        hostObserver.map(NotificationCenter.default.removeObserver)
        // Simge durumundan ya da gizlenmeden dönen pencere sayfayı geri alır.
        hostObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: view.window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.isParked, self.isHostVisible { self.showInHost() } }
        }
        showInHost()
        if isAwake { announceVisibility() }
    }

    fileprivate func detach(_ view: BrowserHostView) {
        guard host === view else { return }
        host = nil
        hostObserver.map(NotificationCenter.default.removeObserver)
        hostObserver = nil
        if isAwake {
            park()
            announceVisibility()
        }
    }

    fileprivate func layout() {
        if isParked || host == nil { return layoutParked() }
        host?.place(webView, viewport)
    }

    private var isHostVisible: Bool { host.map { $0.window?.isVisible == true && !$0.isHiddenOrHasHiddenAncestor } ?? false }

    private func showInHost() { host?.place(webView, viewport) }

    private func layoutParked() {
        let size = viewport == .panel && !webView.frame.isEmpty ? webView.frame.size : viewport.layout(in: .zero).size
        let area = size.width > 0 && size.height > 0 ? size : BrowserViewport.desktopSize
        parking?.setContentSize(area)
        webView.frame = NSRect(origin: .zero, size: area)
    }

    private func park() {
        guard !isParked else { return }
        let window = parking ?? ParkingWindow()
        parking = window
        webView.removeFromSuperview()
        layoutParked()
        window.contentView?.addSubview(webView)
        window.makeFirstResponder(webView)
    }

    private func announceVisibility() {
        parking?.isPresented = isAwake && isParked
        Self.setOcclusionDetection(!isAwake, of: webView)
        // WebKit görünürlüğü yalnızca pencerenin bildirimlerinde yeniden değerlendirir.
        guard let window = webView.window else { return }
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        if isParked { NotificationCenter.default.post(name: isAwake ? NSWindow.didBecomeKeyNotification : NSWindow.didResignKeyNotification, object: window) }
    }

    /// Başka pencerenin örttüğü, başka masaüstündeki ya da macOS'in yanlışlıkla "görünmüyor" bildirdiği pencerede sayfa durmasın.
    /// Genel API'de karşılığı yok; WebKit bu ayarı kaldırırsa sayfa örtülü pencerede yine kısılır, başka bir şey bozulmaz.
    private static func setOcclusionDetection(_ isOn: Bool, of webView: WKWebView) {
        let selector = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        guard webView.responds(to: selector), let method = webView.method(for: selector) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method, to: Setter.self)(webView, selector, isOn)
    }
}

/// Ekrana hiç getirilmeyen pencere. İçindeki sayfa kullanılırken kendini görünür ve odakta bildirir; kullanıcının penceresine,
/// odağına ve yazdığına dokunmaz.
///
/// AppKit de bu bildirime inanır: sayfaya bir sistem kutusu (ör. geçiş anahtarı) bağlanınca ya da uygulama gizlenip geri
/// gelince pencereyi öne getirir, kutu kapanınca da ekranda bırakır. Kenarlıksız pencereyi kullanıcı kapatamaz; o yüzden öne
/// getirme istekleri yok sayılır. Bilinmeyen bir yoldan yine de gelirse saydamdır ve tıklamaları altındakine bırakır.
private final class ParkingWindow: NSWindow {
    var isPresented = false

    init() {
        super.init(contentRect: NSRect(origin: .zero, size: BrowserViewport.desktopSize), styleMask: [.borderless], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        contentView = NSView()
        alphaValue = 0
        ignoresMouseEvents = true
    }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWindowNumber: Int) {
        if place == .out { super.order(place, relativeTo: otherWindowNumber) }
    }

    // Bu ikisi `order(_:relativeTo:)`ten geçmez.
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func orderFrontRegardless() {}

    /// Sayfanın açtığı küçük pencereler (tarih seçici, öneri listesi, doğrulama balonu) da kullanıcının ekranında belirmez.
    override func addChildWindow(_ childWindow: NSWindow, ordered place: NSWindow.OrderingMode) {}

    override var occlusionState: NSWindow.OcclusionState { isPresented ? .visible : super.occlusionState }
    override var isVisible: Bool { isPresented || super.isVisible }
    override var isKeyWindow: Bool { isPresented || super.isKeyWindow }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Sayfanın doğrudan üstündeki görünüm. Sayfa bir tuşu işlemezse WebKit tuşun komutunu yukarı iletir; Esc'in komutu
/// (`cancelOperation`) pencereye varınca pencere tam ekrandan çıkar. Araçların bastığı tuşların komutu pencereye uğramaz,
/// kullanıcınınki yoluna devam eder.
private final class BrowserCanvas: NSView {
    override func doCommand(by selector: Selector) {
        guard subviews.contains(where: { ($0 as? PageView)?.isLastKeyFromTool == true }) else { return super.doCommand(by: selector) }
        // Zincirin sonunda WebKit'in kendi alıcısı durur; komut ona ulaşmazsa tuş işlenmiş sayılır ve sayfa Tab'la ya da oklarla
        // yapacağı işi yapmaz.
        var last: NSResponder = self
        while let next = last.nextResponder { last = next }
        if !last.responds(to: selector) { last.doCommand(by: selector) }
    }
}

/// Sayfanın panelde durduğu alan: görüntü alanını panele sığdırır, yatayda ortalar.
final class BrowserHostView: NSView {
    private let stage: BrowserStage
    private let canvas = BrowserCanvas()

    init(stage: BrowserStage) {
        self.stage = stage
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(canvas)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmaz") }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stage.detach(self) } else { stage.attach(self) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if stage.webView.superview === canvas { stage.layout() }
    }

    fileprivate func place(_ webView: WKWebView, _ viewport: BrowserViewport) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let (size, scale) = viewport.layout(in: bounds.size)
        canvas.frame = NSRect(x: ((bounds.width - size.width * scale) / 2).rounded(), y: 0, width: size.width * scale, height: size.height * scale)
        canvas.bounds = NSRect(origin: .zero, size: size)
        if webView.superview !== canvas {
            webView.removeFromSuperview()
            canvas.addSubview(webView)
        }
        // `canvas.bounds` ölçek yüzünden 1439,99… okunabilir; boyut oradan alınmaz.
        webView.frame = NSRect(origin: .zero, size: size)
    }
}
