import SwiftTerm
import SwiftUI
import UIKit

/// Mac'teki sekmenin terminali. Mac'ten gelen ham çıktı aynı terminal kütüphanesiyle, Mac'teki sütun ve satır sayısıyla
/// çizilir; ekrana sığması için küçültülür, iki parmakla yakınlaştırılabilir. Parmakla sürükleyince geçmiş kaydırılır;
/// ekranı kendi çizen programlarda (tam ekran) sürükleme Mac'e kaydırma olarak gider.
struct RemoteTerminal: UIViewRepresentable {
    let client: RemoteClient
    let sessionID: UUID
    var handle: TerminalHandle?
    /// Mac'teki sekme telefonun boyutuna daraltılsın mı.
    var fitsMac = true

    func makeUIView(context: Context) -> TerminalContainer {
        let container = TerminalContainer()
        let client = client, sessionID = sessionID
        container.onInput = { data in client.send(.input(session: sessionID, data: data)) }
        container.onFit = { [weak container] cols, rows in
            if let container { client.fit(sessionID, owner: container, cols: cols, rows: rows) }
        }
        container.onDismantle = { [weak container] in
            if let container { client.unsubscribe(sessionID, owner: container) }
        }
        container.applyTheme(context.environment.colorScheme)
        container.fitsMac = fitsMac
        handle?.container = container
        client.subscribe(sessionID, owner: container) { [weak container] data, reset, cols, rows in
            container?.apply(data, reset: reset, cols: cols, rows: rows)
        }
        return container
    }

    func updateUIView(_ view: TerminalContainer, context: Context) {
        view.applyTheme(context.environment.colorScheme)
        view.fitsMac = fitsMac
    }

    static func dismantleUIView(_ view: TerminalContainer, coordinator: ()) {
        view.onDismantle?()
    }

    func makeCoordinator() {}
}

extension RemoteTerminal {
    @MainActor static func make(client: RemoteClient, sessionID: UUID, fitsMac: Bool, handle: TerminalHandle? = nil) -> some View {
        RemoteTerminal(client: client, sessionID: sessionID, handle: handle, fitsMac: fitsMac).id(sessionID)
    }
}

/// Ekranın terminale (çizdiği metne) erişmesi için.
@MainActor
final class TerminalHandle {
    fileprivate(set) weak var container: TerminalContainer?
    /// Geçmiş dahil terminaldeki metin; satır sonlarındaki boşluklar atılır.
    var text: String { container?.plainText() ?? "" }
}

/// Yalnızca gösteren terminal: klavye odağı almaz, dokunuşla fare olayı üretmez; kaydırması kendi geçmişinde çalışır.
private final class MirrorTerminalView: TerminalView {
    override var canBecomeFirstResponder: Bool { false }
}

final class TerminalContainer: UIView, UIScrollViewDelegate, TerminalViewDelegate, UIGestureRecognizerDelegate {
    static let fontSize: CGFloat = 12
    /// Telefonda tutulan geçmiş satırı.
    static let scrollback = 5000
    private let scroll = UIScrollView()
    private var scheme: ColorScheme?

    func applyTheme(_ value: ColorScheme) {
        guard value != scheme else { return }
        scheme = value
        let dark = value == .dark
        backgroundColor = TerminalTheme.background(dark: dark)
        scroll.backgroundColor = backgroundColor
        terminal.nativeBackgroundColor = TerminalTheme.background(dark: dark)
        terminal.nativeForegroundColor = TerminalTheme.foreground(dark: dark)
        terminal.installColors(TerminalTheme.palette(dark: dark))
        terminal.setNeedsDisplay()
    }

    private let terminal: TerminalView
    private let bottomButton = UIButton(configuration: .filled())
    private lazy var remotePan = UIPanGestureRecognizer(target: self, action: #selector(remotePanned(_:)))
    /// Sürüklemenin henüz satıra dönüşmemiş kısmı.
    private var panRemainder: CGFloat = 0
    /// Mac'teki program fare olaylarını SGR biçiminde istedi (`CSI ? 1006 h`).
    private var sgrMouse = false
    private var modeTail: [UInt8] = []
    private var offsetWatch: NSKeyValueObservation?
    private var cols = 80
    private var rows = 24
    private var fittedWidth: CGFloat = 0
    var onInput: ((Data) -> Void)?
    /// Mac'e istenen boyutu bildirir; `cols` 0 ise Mac eski boyutuna döner.
    var onFit: ((Int, Int) -> Void)?
    var fitsMac = true {
        didSet {
            guard fitsMac != oldValue else { return }
            requested = nil
            setNeedsLayout()
        }
    }
    private var requested: (cols: Int, rows: Int)?
    private var fitTask: Task<Void, Never>?
    /// Saklanan çıktı yazılırken eski kopyalama istekleri telefonun panosunu değiştirmesin diye.
    private var ignoresClipboardUntil = ContinuousClock.now
    private var userZoomed = false
    var onDismantle: (() -> Void)?

    override init(frame: CGRect) {
        terminal = MirrorTerminalView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), font: .monospacedSystemFont(ofSize: Self.fontSize, weight: .regular))
        super.init(frame: frame)
        terminal.changeScrollback(Self.scrollback)
        // Dokunuşlar Mac'e fare olayı olarak gitmez; tek parmak her zaman kaydırır.
        terminal.allowMouseReporting = false
        terminal.terminalDelegate = self
        scroll.delegate = self
        scroll.maximumZoomScale = 1.5
        scroll.bouncesZoom = false
        scroll.showsHorizontalScrollIndicator = true
        scroll.addSubview(terminal)
        addSubview(scroll)
        remotePan.delegate = self
        remotePan.maximumNumberOfTouches = 1
        addGestureRecognizer(remotePan)
        bottomButton.configuration?.image = UIImage(systemName: "arrow.down.to.line")
        bottomButton.configuration?.cornerStyle = .capsule
        bottomButton.accessibilityLabel = String(localized: "En alta dön")
        bottomButton.isHidden = true
        bottomButton.addAction(UIAction { [weak self] _ in self?.scrollToBottom() }, for: .primaryActionTriggered)
        addSubview(bottomButton)
        // Parmakla kaydırmada terminal haber vermez; konum doğrudan kaydırma görünümünden izlenir.
        offsetWatch = terminal.observe(\.contentOffset) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updateBottomButton() }
        }
        resize(cols: cols, rows: rows)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    func apply(_ data: Data, reset: Bool, cols: Int, rows: Int) {
        if cols > 0, rows > 0, cols != self.cols || rows != self.rows { resize(cols: cols, rows: rows) }
        if reset {
            // Tam sıfırlama: önceki bağlantıdan kalan ekran ve kipler temizlenir, saklanan çıktı baştan yazılır.
            terminal.feed(text: "\u{1B}c")
            ignoresClipboardUntil = .now + .seconds(1)
            sgrMouse = false
            modeTail = []
        }
        if !data.isEmpty {
            let bytes = [UInt8](data)
            noteMouseEncoding(bytes)
            terminal.feed(byteArray: ArraySlice(bytes))
        }
        // Ekranı kendi çizen programda geçmiş yoktur; sürükleme o zaman Mac'e gider.
        let remote = scrollsRemotely
        if terminal.isScrollEnabled == remote, !terminal.isTracking {
            terminal.isScrollEnabled = !remote
            // Yerel kaydırma kapanırken geçmişin ortasında kalınmasın: geri dönmenin yolu kalmazdı.
            if remote { scrollToBottom() }
        }
        // Ekran baştan kuruldu: geçmişte bir yere takılı kalan kaydırma, yeni çıktıyı görünmez yapardı.
        if reset {
            DispatchQueue.main.async { [weak self] in
                self?.terminal.layoutIfNeeded()
                self?.scrollToBottom()
            }
        }
        updateBottomButton()
    }

    // MARK: Kaydırma

    private var scrollsRemotely: Bool {
        guard let state = terminal.terminalInputStateSnapshot() else { return false }
        return state.isAlternateBuffer || state.mouseMode != .off
    }

    /// Çıktıdaki `CSI ? … h/l` dizilerinden fare olaylarının SGR biçiminde istenip istenmediğini izler.
    private func noteMouseEncoding(_ chunk: [UInt8]) {
        let bytes = modeTail + chunk
        var index = 0
        while index + 2 < bytes.count {
            guard bytes[index] == 0x1B, bytes[index + 1] == 0x5B, bytes[index + 2] == 0x3F else {
                index += 1
                continue
            }
            var end = index + 3
            while end < bytes.count, bytes[end] == 0x3B || (0x30...0x39).contains(bytes[end]) { end += 1 }
            guard end < bytes.count else { break }
            if bytes[end] == 0x68 || bytes[end] == 0x6C,
               String(decoding: bytes[(index + 3)..<end], as: UTF8.self).split(separator: ";").contains("1006") {
                sgrMouse = bytes[end] == 0x68
            }
            index = end
        }
        // Parça sınırında bölünen dizi bir sonraki parçayla birlikte okunur.
        modeTail = Array(bytes.suffix(24))
        if let escape = modeTail.lastIndex(of: 0x1B) { modeTail = Array(modeTail[escape...]) } else { modeTail = [] }
    }

    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard gesture === remotePan else { return super.gestureRecognizerShouldBegin(gesture) }
        let velocity = remotePan.velocity(in: self)
        return scrollsRemotely && !userZoomed && abs(velocity.y) > abs(velocity.x)
    }

    @objc private func remotePanned(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .changed else {
            panRemainder = 0
            return
        }
        let optimal = terminal.getOptimalFrameSize().size
        let cell = max(optimal.height / CGFloat(max(rows, 1)) * scroll.zoomScale, 4)
        panRemainder += gesture.translation(in: self).y
        gesture.setTranslation(.zero, in: self)
        let lines = Int(panRemainder / cell)
        guard lines != 0 else { return }
        panRemainder -= CGFloat(lines) * cell
        // Parmak aşağı gidince içerik aşağı iner: eskiye doğru kaydırma.
        let up = lines > 0
        guard let core = terminal.terminalInputStateSnapshot() else { return }
        let step: String
        if core.mouseMode != .off {
            // SGR istemeyen programa fare olayı yazılmaz; yanlış biçim sekmeye metin olarak düşerdi.
            guard sgrMouse else { return }
            step = "\u{1B}[<\(up ? 64 : 65);\(max(cols / 2, 1));\(max(rows / 2, 1))M"
        } else {
            step = "\u{1B}\(core.applicationCursor ? "O" : "[")\(up ? "A" : "B")"
        }
        onInput?(Data(String(repeating: step, count: min(abs(lines), 12)).utf8))
    }

    private func scrollToBottom() {
        terminal.scrollDown(lines: Self.scrollback + rows)
        updateBottomButton()
    }

    private func updateBottomButton() {
        // Yalnızca görünümün ölçülerine bakılır: bu, terminal kaydırılırken (kilidi tutulurken) de çağrılır.
        let bottom = terminal.contentSize.height - terminal.bounds.height
        let away = bottom > 1 && terminal.contentOffset.y < bottom - 8
        if bottomButton.isHidden == away { bottomButton.isHidden = !away }
    }

    /// Geçmiş dahil terminaldeki metin.
    func plainText() -> String {
        let raw = String(decoding: terminal.getBufferAsData(kind: .active), as: UTF8.self)
        var lines = raw.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            var line = Substring(line)
            while let last = line.last, last == " " || last == "\r" || last == "\0" { line.removeLast() }
            return String(line)
        }
        while let last = lines.last, last.isEmpty { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    /// Terminali Mac'teki ölçüye getirir ve görünümü tam o kadar hücreyi alacak boyuta ayarlar.
    private func resize(cols: Int, rows: Int) {
        // Yalnızca satır sayısı değiştiyse (klavye açıldı) kullanıcının yakınlaştırması korunur.
        let zoom = userZoomed && cols == self.cols ? scroll.zoomScale : nil
        self.cols = cols
        self.rows = rows
        userZoomed = zoom != nil
        scroll.zoomScale = 1
        terminal.resize(cols: cols, rows: rows)
        let size = terminal.getOptimalFrameSize().size
        terminal.frame = CGRect(x: 0, y: 0, width: ceil(size.width) + 1, height: ceil(size.height) + 1)
        scroll.contentSize = terminal.frame.size
        if let zoom { scroll.zoomScale = zoom }
        fittedWidth = 0
        setNeedsLayout()
        // Boyut değişince terminalin kaydırma konumu eski ölçüye göre kalır; yeni ölçü oturunca en alta dönülür.
        DispatchQueue.main.async { [weak self] in
            self?.terminal.layoutIfNeeded()
            self?.scrollToBottom()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        scroll.frame = bounds
        bottomButton.frame = CGRect(x: bounds.width - 56, y: bounds.height - 56, width: 44, height: 44)
        guard bounds.width > 0, bounds.height > 0, terminal.bounds.width > 0 else { return }
        requestFit()
        // Genişliğe sığdır; kullanıcı kendi yakınlaştırdıysa onun ölçeği korunur.
        let fit = min(bounds.width / terminal.bounds.width, 1)
        scroll.minimumZoomScale = fit
        if !userZoomed || scroll.zoomScale < fit { scroll.zoomScale = fit }
        if fittedWidth != bounds.width || !userZoomed {
            fittedWidth = bounds.width
            // İstem satırı altta durur; içerik ekrandan uzunsa alt kısım görünür kalsın.
            let bottom = max(scroll.contentSize.height - bounds.height, 0)
            if !userZoomed { scroll.contentOffset = CGPoint(x: 0, y: bottom) }
        }
    }

    /// Ekrana sığan sütun ve satır sayısını Mac'e bildirir.
    private func requestFit() {
        guard fitsMac else {
            if requested == nil {
                requested = (0, 0)
                fitTask?.cancel()
                onFit?(0, 0)
            }
            return
        }
        let optimal = terminal.getOptimalFrameSize().size
        guard cols > 0, rows > 0, optimal.width > 0, optimal.height > 0 else { return }
        let cell = CGSize(width: optimal.width / CGFloat(cols), height: optimal.height / CGFloat(rows))
        let wanted = (cols: max(Int((bounds.width - 2) / cell.width), 20), rows: max(Int((bounds.height - 2) / cell.height), 5))
        guard requested?.cols != wanted.cols || requested?.rows != wanted.rows else { return }
        requested = wanted
        // Klavye ve soru kartı açılıp kapanırken ara boyutlar Mac'e gitmez; her biri sekmeyi yeniden çizdirirdi.
        fitTask?.cancel()
        fitTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self else { return }
            self.onFit?(wanted.cols, wanted.rows)
        }
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        userZoomed = scale > scrollView.minimumZoomScale + 0.01
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { terminal }

    // MARK: TerminalViewDelegate

    /// Bu terminal yalnızca bir aynadır: Mac'ten gelen çıktıdaki sorgulara (başlık, imleç konumu, renk…) kendi verdiği
    /// yanıtlar Mac'e GÖNDERİLMEZ. Gönderilseydi yanıtlar sekmeye klavye girdisi olarak yazılırdı; sorguları Mac'teki
    /// terminal zaten yanıtlar. Girdi yalnızca tuş satırından ve istem kutusundan gider.
    func send(source: TerminalView, data: ArraySlice<UInt8>) {}
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) { updateBottomButton() }
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func bell(source: TerminalView) {}
    func clipboardCopy(source: TerminalView, content: Data) {
        guard ContinuousClock.now > ignoresClipboardUntil else { return }
        if let text = String(data: content, encoding: .utf8) { UIPasteboard.general.string = text }
    }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
