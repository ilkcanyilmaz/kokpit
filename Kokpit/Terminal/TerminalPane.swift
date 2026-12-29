import AppKit
import SwiftTerm
import SwiftUI

struct TerminalPane: NSViewRepresentable {
    let sessionID: Session.ID
    let kind: Session.Kind
    let hook: HookContext?
    let directory: String
    let configDir: String?
    let launch: ClaudeLaunch
    let mcpConfigPath: String?
    let fontSize: Double
    var startupCommand: String?
    var keepScrollback = false
    /// Terminal ekran kartıyla (Metal) çizilsin mi.
    var usesMetal = false
    /// Claude sekmesi istem önerisi açık başlatılsın mı; yalnızca süreç başlarken okunur.
    var promptSuggestions = false
    /// Adresi dahili tarayıcıda açar: ⌘-tıkta yalnızca yerel adresler (localhost), sağ tık menüsünde her web adresi.
    var onLocalLink: ((URL) -> Void)?
    /// Yeni Claude sekmesine komut satırından verilen ilk istem.
    var initialPrompt: String?
    /// Çıktıdaki dosya yolu ⌘-tıklanınca çağrılır.
    var onFileLink: ((FileLink) -> Void)?
    /// ⌥⌘ ile tıklanan dosya yolu; ayardan bağımsız olarak dış editörde açılır.
    var onExternalFileLink: ((FileLink) -> Void)?
    /// Sağ tık menüsünden seçilen dosya yolu; ayardan bağımsız olarak Dosyalar panelinde açılır.
    var onPanelFileLink: ((FileLink) -> Void)?
    /// Menüdeki "editörde aç" seçeneğinin editörü.
    var editor = Editor.system
    var optionKey = OptionKey.characters
    let isActive: Bool
    /// Sekme ekranda görünüyor mu; yalnızca görünen terminal bırakılan dosyaları alır.
    var isVisible = false
    let focusToken: Int
    let pendingInput: InputRequest?
    let onInputConsumed: (InputRequest) -> Void
    let onTitle: (String) -> Void
    let onExit: (WorkspaceStore.Exit) -> Void

    /// Görünüme göre değişen zemin; SwiftUI yüzeyleri bunu kullanır.
    static let background = NSColor(name: nil) { appearance in
        TerminalTheme.background(dark: appearance.bestMatch(from: [.darkAqua, .aqua]) != .aqua)
    }

    private static let scrollbackNote: LocalizedStringResource = "önceki oturumun çıktısı (salt okunur)"
    static let scrollbackMarker = String(localized: scrollbackNote)

    /// Satır, önceki açılışlardan birinin ayırıcısı mı. O açılışta arayüz başka dilde olabilir; iki dil de tanınır.
    static func isScrollbackMarker(_ line: some StringProtocol) -> Bool { scrollbackMarkers.contains { line.contains($0) } }

    private static let scrollbackMarkers = [String(scrollbackNote, in: .turkish), String(scrollbackNote, in: .english)]

    /// Açık terminal görünümleri; çıktıyı kaydetmek için. Görünüm kaldırılınca kayıt silinir.
    @MainActor static var views: [Session.ID: KokpitTerminalView] = [:]
    /// Sekmelerin sütun ve satır sayısı; uzaktaki telefon ekranı aynı ölçüyle kurar.
    @MainActor static var sizes: [Session.ID: (cols: Int, rows: Int)] = [:]
    /// Sekmenin bir hücresinin boyutu (yazı tipine göre).
    @MainActor static func cellSize(of sessionID: Session.ID) -> CGSize? {
        guard let view = views[sessionID], let size = sizes[sessionID], size.cols > 0, size.rows > 0 else { return nil }
        let optimal = view.getOptimalFrameSize().size
        guard optimal.width > 0, optimal.height > 0 else { return nil }
        return CGSize(width: optimal.width / CGFloat(size.cols), height: optimal.height / CGFloat(size.rows))
    }

    /// Tam `fit` kadar hücreyi alan görünüm boyutu. Yarım hücrelik pay sayının aşağı ya da yukarı yuvarlanmasını önler;
    /// boyut yalnızca `fit` ve hücreye bağlıdır ki her güncellemede aynı çıksın (sütun sayısı oynamasın).
    static func size(for fit: TerminalFit, cell: CGSize) -> CGSize {
        CGSize(width: (CGFloat(fit.cols) + 0.5) * cell.width, height: (CGFloat(fit.rows) + 0.5) * cell.height)
    }

    /// Yeni bir terminal görünümü kurulunca, süreç başlamadan önce çağrılır (uzaktan erişim çıktıyı buradan bağlar).
    @MainActor static var onViewCreated: ((Session.ID, KokpitTerminalView) -> Void)?

    /// Sekmenin ekrandaki ve geçmişindeki metni. Kütüphane tamponu doğrudan vermediği için geçici bir "tümünü seç"
    /// ile okunur; kullanıcının o anki bir seçimi varsa bozmamak için okunmaz.
    @MainActor static func text(of sessionID: Session.ID) -> String? {
        guard let view = views[sessionID], view.getSelection() == nil else { return nil }
        view.selectAll()
        let text = view.getSelection()
        view.selectNone()
        return text
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onTitle: onTitle, onExit: onExit)
    }

    func makeNSView(context: Context) -> TerminalHost {
        let view = KokpitTerminalView(frame: .zero)
        view.processDelegate = context.coordinator
        view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        context.coordinator.fontSize = fontSize
        applyTheme(to: view, dark: context.environment.colorScheme == .dark, coordinator: context.coordinator)
        view.onLocalLink = onLocalLink
        view.onFileLink = onFileLink
        view.onExternalFileLink = onExternalFileLink
        view.onPanelFileLink = onPanelFileLink
        view.editor = editor
        optionKey.apply(to: view)
        view.directory = directory
        view.isShown = isVisible
        view.wantsMetal = usesMetal
        Self.views[sessionID] = view
        context.coordinator.sessionID = sessionID
        view.watchOutput()
        Self.onViewCreated?(sessionID, view)

        // Önceki açılıştan kalan çıktı, süreç başlamadan önce soluk olarak geri yazılır.
        if kind == .shell, keepScrollback, let previous = Scrollback.load(sessionID) {
            // Önceki açılışların ayırıcı satırları birikmesin diye atılır.
            let body = previous.replacingOccurrences(of: "\u{1B}", with: "")
                .split(separator: "\n", omittingEmptySubsequences: false)
                .filter { !Self.isScrollbackMarker($0) }
                .joined(separator: "\r\n")
            view.feed(text: "\u{1B}[2m" + body + "\r\n── \(Self.scrollbackMarker) ──\u{1B}[0m\r\n")
        }

        let env = ProcessEnvironment.make(
            from: ProcessInfo.processInfo.environment,
            configDir: configDir,
            sessionID: sessionID,
            hook: kind == .claude ? hook : nil,
            promptSuggestions: kind == .claude && promptSuggestions,
            terminalImages: kind == .claude
        )
        let shell = ProcessEnvironment.shell(from: env)
        let launch = kind == .claude ? launch.attachingToBackground { BackgroundConversation.job(of: $0, configDir: configDir) } : launch
        view.startProcess(
            executable: shell,
            args: ProcessEnvironment.arguments(for: kind, shell: shell, settingsPath: hook?.settingsPath, launch: launch, mcpConfigPath: mcpConfigPath,
                                               prompt: kind == .claude ? initialPrompt : nil),
            environment: env.map { "\($0.key)=\($0.value)" },
            execName: nil,
            currentDirectory: directory
        )
        if kind == .shell, let command = startupCommand?.trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty {
            // Kabuk hazır olduktan sonra yazılır; komut kullanıcının bu sekme için kaydettiği açılış komutudur.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak view] in
                view?.send(txt: command.replacingOccurrences(of: "\n", with: " ") + "\r")
            }
        }
        return TerminalHost(view)
    }

    private func applyTheme(to view: KokpitTerminalView, dark: Bool, coordinator: Coordinator) {
        view.nativeBackgroundColor = TerminalTheme.background(dark: dark)
        view.nativeForegroundColor = TerminalTheme.foreground(dark: dark)
        view.installColors(TerminalTheme.palette(dark: dark))
        coordinator.isDark = dark
    }

    func updateNSView(_ host: TerminalHost, context: Context) {
        let view = host.terminal
        let coordinator = context.coordinator
        coordinator.onTitle = onTitle
        coordinator.onExit = onExit
        view.onLocalLink = onLocalLink
        view.onFileLink = onFileLink
        view.onExternalFileLink = onExternalFileLink
        view.onPanelFileLink = onPanelFileLink
        view.editor = editor
        optionKey.apply(to: view)
        view.isShown = isVisible
        view.wantsMetal = usesMetal
        let dark = context.environment.colorScheme == .dark
        if coordinator.isDark != dark { applyTheme(to: view, dark: dark, coordinator: coordinator) }
        // Odak yalnızca sekme etkinleştiği anda alınır; her güncellemede alınırsa başka denetimlerden odağı çalar.
        if isActive, !coordinator.wasActive || coordinator.focusToken != focusToken {
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        }
        coordinator.wasActive = isActive
        coordinator.focusToken = focusToken
        if coordinator.fontSize != fontSize {
            view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
            coordinator.fontSize = fontSize
        }
        // İstek depodan bir sonraki turda silinir; arada gelen güncelleme aynı metni ikinci kez göndermesin.
        if let pendingInput, pendingInput.id != coordinator.sentInput {
            coordinator.sentInput = pendingInput.id
            // Yapıştırma kipinde gönderilir: metindeki satır sonları Return sayılmaz, yani hiçbir şey kendiliğinden gönderilmez.
            let text = pendingInput.text.replacingOccurrences(of: "\u{1B}", with: "")
            if pendingInput.raw {
                view.send(txt: pendingInput.text)
            } else if pendingInput.submit {
                // Komut yazılır, Return ayrı gönderilir: aynı anda gelirse Claude Code bunu yapıştırma sayıp satır sonu ekler.
                // Çok satırlı istem yapıştırma kipinde yazılır; satırları korunur.
                if text.contains("\n"), !pendingInput.keepsDraft {
                    view.send(txt: "\u{1B}[200~" + text + "\u{1B}[201~")
                } else {
                    view.send(txt: (pendingInput.keepsDraft ? InputRequest.stashKey : "") + text.replacingOccurrences(of: "\n", with: " "))
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak view] in view?.send(txt: "\r") }
            } else {
                view.send(txt: "\u{1B}[200~" + text + "\u{1B}[201~")
            }
            let consumed = onInputConsumed
            // Sıradaki istek Return gönderilmeden yazılırsa iki metin birleşirdi.
            DispatchQueue.main.asyncAfter(deadline: .now() + (pendingInput.submit && !pendingInput.raw ? 0.45 : 0)) { consumed(pendingInput) }
        }
    }

    static func dismantleNSView(_ host: TerminalHost, coordinator: Coordinator) {
        let view = host.terminal
        if let id = views.first(where: { $0.value === view })?.key {
            views[id] = nil
            sizes[id] = nil
        }
        view.processDelegate = nil
        view.terminate()
    }

    @MainActor
    final class Coordinator: NSObject, LocalProcessTerminalViewDelegate {
        var onTitle: (String) -> Void
        var onExit: (WorkspaceStore.Exit) -> Void
        var sentInput: UUID?
        var sessionID: Session.ID?
        var wasActive = false
        var focusToken = 0
        var fontSize = 13.0
        var isDark: Bool?

        init(onTitle: @escaping (String) -> Void, onExit: @escaping (WorkspaceStore.Exit) -> Void) {
            self.onTitle = onTitle
            self.onExit = onExit
        }

        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {
            if let sessionID { TerminalPane.sizes[sessionID] = (newCols, newRows) }
        }

        func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
            onTitle(title)
        }

        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

        func processTerminated(source: TerminalView, exitCode: Int32?) {
            onExit(exitCode.map { .code($0) } ?? .unknown)
        }

        func processFailedToStart(source: TerminalView, error: LocalProcessError) {
            onExit(.failedToStart)
        }
    }
}

/// Terminalin SwiftUI ağacındaki yuvası. Süreç yuvaya bağlıdır; terminal görünümünün kendisi, oturum ayrı pencereye
/// alınınca oradaki `TerminalGuest`e geçer ve pencere kapanınca geri döner. Böylece taşınırken süreç sonlanmaz.
final class TerminalHost: NSView {
    let terminal: KokpitTerminalView

    init(_ terminal: KokpitTerminalView) {
        self.terminal = terminal
        super.init(frame: .zero)
        terminal.home = self
        adopt()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func adopt() {
        terminal.frame = bounds
        terminal.autoresizingMask = [.width, .height]
        addSubview(terminal)
    }

    override func layout() {
        super.layout()
        if terminal.superview === self { terminal.frame = bounds }
    }
}

/// Ayrı pencerede bir oturumun terminalini gösterir; terminalin yuvası ana pencerede kalır.
struct TerminalGuest: NSViewRepresentable {
    let sessionID: Session.ID

    final class Container: NSView {
        weak var terminal: KokpitTerminalView?

        override func layout() {
            super.layout()
            if let terminal, terminal.superview === self { terminal.frame = bounds }
        }

        func take(_ view: KokpitTerminalView?) {
            guard let view, view.superview !== self else { return }
            terminal = view
            view.frame = bounds
            addSubview(view)
            DispatchQueue.main.async { [weak view] in view?.window?.makeFirstResponder(view) }
        }
    }

    func makeNSView(context: Context) -> Container {
        let container = Container()
        container.take(TerminalPane.views[sessionID])
        return container
    }

    func updateNSView(_ container: Container, context: Context) { container.take(TerminalPane.views[sessionID]) }

    static func dismantleNSView(_ container: Container, coordinator: ()) {
        guard let terminal = container.terminal, terminal.superview === container else { return }
        terminal.home?.adopt()
    }
}

extension OptionKey {
    /// Ayarı terminale uygular. Karakter yazarken de oklar, Return ve Backspace gibi tuşlarda Option Meta kalır:
    /// Option+← kelime atlar, Option+Return Claude Code'da satır açar.
    @MainActor
    func apply(to view: TerminalView) {
        view.optionAsMetaKey = self != .characters
        view.optionAsMetaKeyForFunctionalKeys = true
        view.optionAsMetaSide = switch self {
        case .leftMeta: .left
        case .rightMeta: .right
        case .characters, .meta: .both
        }
    }
}

/// Yerel adresleri (localhost) dahili tarayıcıya yönlendiren terminal görünümü; diğer bağlantılar kütüphanenin
/// kendi denetiminden geçip sistemde açılır.
final class KokpitTerminalView: LocalProcessTerminalView {
    var onLocalLink: ((URL) -> Void)?
    var onFileLink: ((FileLink) -> Void)?
    /// ⌥⌘ ile tıklanan dosya yolu; ayardan bağımsız olarak dış editörde açılır.
    var onExternalFileLink: ((FileLink) -> Void)?
    /// Sağ tık menüsünden Dosyalar panelinde açılacak dosya yolu.
    var onPanelFileLink: ((FileLink) -> Void)?
    /// Ana penceredeki yuvası.
    weak var home: TerminalHost?
    /// Göreli dosya yollarının çözüleceği klasör.
    var directory = ""

    static func localURL(from link: String) -> URL? {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host()?.lowercased() else { return nil }
        let isLocal = host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".localhost")
        return isLocal ? url : nil
    }

    /// Menüde açılabilen web adresi (http, https); diğer şemalar yalnızca kopyalanır.
    static func webURL(from link: String) -> URL? {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host() != nil else { return nil }
        return url
    }

    /// Yeniden çizim isteği sürüyor; arka arkaya gelen istekler tek bir çizime düşer.
    private var repaintPending = false
    private var lastRepaint = ContinuousClock.now - .seconds(10)

    /// Sonradan bağlanan izleyici (telefon, başka Mac) yalnızca son çıktıyı alır. Tam ekran programlar (Claude Code'un tam
    /// ekran görünümü, vim) yalnızca değişen yerleri çizdiği için bu çıktı ekranın çoğunu taşımaz ve izleyici boş ekran görür.
    /// Programın ekranı baştan çizmesi için terminal bir satır kısaltılıp hemen `size()` boyutuna döner; iki boyut
    /// değişikliğini gören program her şeyi yeniden çizer.
    func repaintForViewer(size: @escaping @MainActor () -> (cols: Int, rows: Int)?) {
        guard !repaintPending, ContinuousClock.now - lastRepaint > .seconds(1), let process, process.running else { return }
        let fd = process.childfd
        var current = winsize()
        guard fd >= 0, ioctl(fd, TIOCGWINSZ, &current) == 0, current.ws_row > 2 else { return }
        repaintPending = true
        lastRepaint = .now
        var smaller = current
        smaller.ws_row -= 1
        _ = ioctl(fd, TIOCSWINSZ, &smaller)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in
            guard let self else { return }
            repaintPending = false
            guard let process = self.process, process.running, process.childfd >= 0 else { return }
            // Arada pencere ya da izleyicinin boyutu değişmiş olabilir: terminalin şimdiki boyutuna dönülür.
            var restored = winsize()
            _ = ioctl(process.childfd, TIOCGWINSZ, &restored)
            if let size = size(), size.cols > 0, size.rows > 0 {
                restored.ws_row = UInt16(clamping: size.rows)
                restored.ws_col = UInt16(clamping: size.cols)
            } else {
                restored.ws_row = current.ws_row
                restored.ws_col = current.ws_col
            }
            _ = ioctl(process.childfd, TIOCSWINSZ, &restored)
        }
    }

    override func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {
        if let onLocalLink, let url = Self.localURL(from: request.link) {
            onLocalLink(url)
            return
        }
        // Var olan bir dosyanın yolu editörde açılır; kütüphanenin denetimi yerel dosyaları açmayabilir.
        if let onFileLink, let file = FileLink.resolve(request.link, directory: directory) {
            if NSEvent.modifierFlags.contains(.option), let onExternalFileLink { onExternalFileLink(file) } else { onFileLink(file) }
            return
        }
        super.requestOpenLink(source: source, request: request)
    }

    override func pointerShowsHand(overLink link: String, isExplicit: Bool) -> Bool {
        linkUnderPointer = link
        return FileLink.resolve(link, directory: directory) != nil || FileLink.folder(link, directory: directory) != nil
            || super.pointerShowsHand(overLink: link, isExplicit: isExplicit)
    }

    // MARK: Bağlantı menüsü

    var editor = Editor.system
    /// İşaretçinin altındaki bağlantı. Kütüphane işaretçiyi her güncellediğinde önce `pointerCursor(modifiers:)`, altta
    /// bağlantı varsa ardından `pointerShowsHand` çağrılır; bu sırayla değer her güncellemede tazelenir.
    private var linkUnderPointer: String?
    /// Sağ tık menüyü açtıysa bırakma da programa gitmez.
    private var rightClickShowedMenu = false

    override func pointerCursor(modifiers: NSEvent.ModifierFlags) -> NSCursor {
        linkUnderPointer = nil
        return super.pointerCursor(modifiers: modifiers)
    }

    /// Fare altındaki bağlantının menüsü: dosya yolu ya da web adresi. Kütüphane bağlantıları yalnızca ⌘ basılıyken etkin
    /// sayar ve hücre konumunu dışarı vermez; işaretçi ⌘ basılıymış gibi yenilenince altındaki bağlantı `pointerShowsHand`
    /// ile bildirilir ve altı çizilir.
    private func menuUnderPointer() -> NSMenu? {
        refreshPointer(modifiers: .command)
        guard let link = linkUnderPointer else { return nil }
        return menu(forLink: link)
    }

    /// Bağlantının menüsü; menüsü olmayan bağlantı (var olmayan dosya, tanınmayan adres) için nil.
    func menu(forLink link: String) -> NSMenu? {
        if let file = FileLink.resolve(link, directory: directory) { return menu(for: file) }
        if let folder = FileLink.folder(link, directory: directory) { return menu(forFolder: folder) }
        if let url = Self.webURL(from: link) { return menu(for: url) }
        return nil
    }

    override func rightMouseDown(with event: NSEvent) {
        rightClickShowedMenu = false
        if let menu = menuUnderPointer() {
            rightClickShowedMenu = true
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            refreshPointer()
            return
        }
        refreshPointer()
        // Kütüphanenin bağlantı saymadığı sözcükler: noktasız göreli yol (`src/lib`) ya da yalın dosya adı
        // (`FileLink.swift:42`). Dosya adı projede aranır; arama sürerken sağ tık programa gitmez.
        if let word = wordUnderPointer(event) {
            if let menu = menu(forLink: word) {
                rightClickShowedMenu = true
                NSMenu.popUpContextMenu(menu, with: event, for: self)
                return
            }
            if let bare = FileLink.bareName(word), !directory.isEmpty {
                rightClickShowedMenu = true
                let point = convert(event.locationInWindow, from: nil)
                let directory = directory
                Task { [weak self] in
                    let found = await Task.detached(priority: .userInitiated) { FileLink.find(named: bare.name, in: directory) }.value
                    guard let self, self.window != nil else { return }
                    self.menu(forFound: found.map { FileLink(path: $0, line: bare.line) }, name: bare.name)
                        .popUp(positioning: nil, at: point, in: self)
                }
                return
            }
        }
        super.rightMouseDown(with: event)
    }

    /// İşaretçinin altındaki sözcük: boşluk, tırnak ve ayraçlarla sınırlanan hücreler.
    private func wordUnderPointer(_ event: NSEvent) -> String? {
        guard let snapshot = terminalContentSnapshot(region: .viewport) else { return nil }
        let cols = snapshot.dimensions.cols, rows = snapshot.dimensions.rows
        let optimal = getOptimalFrameSize().size
        guard cols > 0, rows > 0, optimal.width > 0, optimal.height > 0 else { return nil }
        let point = convert(event.locationInWindow, from: nil)
        let col = Int(point.x / (optimal.width / CGFloat(cols)))
        let row = Int((frame.height - point.y) / (optimal.height / CGFloat(rows)))
        guard point.x >= 0, point.y <= frame.height, snapshot.rows.indices.contains(row) else { return nil }
        return Self.word(in: snapshot.rows[row].cells.map(\.text), at: col)
    }

    static func word(in cells: [String], at col: Int) -> String? {
        func belongs(_ text: String) -> Bool {
            guard let scalar = text.unicodeScalars.first, text != "\u{0}" else { return false }
            return !CharacterSet.whitespacesAndNewlines.contains(scalar) && !"\"'`()[]{}<>,;|│".unicodeScalars.contains(scalar)
        }
        guard cells.indices.contains(col), belongs(cells[col]) else { return nil }
        var start = col, end = col
        while start > 0, belongs(cells[start - 1]) { start -= 1 }
        while end + 1 < cells.count, belongs(cells[end + 1]) { end += 1 }
        return cells[start...end].joined()
    }

    /// Projede adı aranan dosyanın menüsü: tek dosyaysa kendi menüsü, birkaçsa her biri alt menüyle.
    func menu(forFound files: [FileLink], name: String) -> NSMenu {
        if files.count == 1, let file = files.first { return menu(for: file) }
        let menu = NSMenu()
        if files.isEmpty {
            let item = NSMenuItem(title: String(localized: "Projede “\(name)” bulunamadı"), action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            return menu
        }
        for file in files {
            let item = NSMenuItem(title: file.relativePath(to: directory) ?? file.path, action: nil, keyEquivalent: "")
            item.submenu = self.menu(for: file)
            menu.addItem(item)
        }
        return menu
    }

    override func rightMouseUp(with event: NSEvent) {
        if rightClickShowedMenu {
            rightClickShowedMenu = false
            return
        }
        super.rightMouseUp(with: event)
    }

    func menu(for file: FileLink) -> NSMenu {
        let menu = NSMenu()
        let url = URL(filePath: file.path)
        if let onPanelFileLink {
            menu.addItem(ClosureMenuItem(String(localized: "Dosyalar panelinde aç")) { onPanelFileLink(file) })
        }
        let appName = file.defaultAppName
        menu.addItem(ClosureMenuItem(appName.map { String(localized: "\($0) ile aç") } ?? String(localized: "Aç")) { NSWorkspace.shared.open(url) })
        if editor != .system {
            let editor = editor
            menu.addItem(ClosureMenuItem(String(localized: "\(editor.label) ile aç")) { file.open(with: editor) })
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(String(localized: "Finder’da göster")) { NSWorkspace.shared.activateFileViewerSelecting([url]) })
        menu.addItem(ClosureMenuItem(String(localized: "Yolu kopyala")) { Self.copy(file.path) })
        if let relative = file.relativePath(to: directory) {
            menu.addItem(ClosureMenuItem(String(localized: "Göreli yolu kopyala")) { Self.copy(relative) })
        }
        return menu
    }

    /// Klasörün menüsü. Uygulama gibi paketler Finder'da tek dosya görünür; "Aç" onları başlatır.
    func menu(forFolder path: String) -> NSMenu {
        let menu = NSMenu()
        let url = URL(filePath: path)
        let isPackage = NSWorkspace.shared.isFilePackage(atPath: path)
        menu.addItem(ClosureMenuItem(isPackage ? String(localized: "Aç") : String(localized: "Finder’da aç")) { NSWorkspace.shared.open(url) })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(String(localized: "Finder’da göster")) { NSWorkspace.shared.activateFileViewerSelecting([url]) })
        menu.addItem(ClosureMenuItem(String(localized: "Yolu kopyala")) { Self.copy(path) })
        if let relative = FileLink(path: path).relativePath(to: directory) {
            menu.addItem(ClosureMenuItem(String(localized: "Göreli yolu kopyala")) { Self.copy(relative) })
        }
        return menu
    }

    func menu(for url: URL) -> NSMenu {
        let menu = NSMenu()
        if let onLocalLink {
            menu.addItem(ClosureMenuItem(String(localized: "Kokpit tarayıcısında aç")) { onLocalLink(url) })
        }
        let browser = NSWorkspace.shared.urlForApplication(toOpen: url)
            .map { FileManager.default.displayName(atPath: $0.path(percentEncoded: false)).replacing(/\.app$/, with: "") }
        menu.addItem(ClosureMenuItem(browser.map { String(localized: "\($0) ile aç") } ?? String(localized: "Tarayıcıda aç")) {
            NSWorkspace.shared.open(url)
        })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(String(localized: "Bağlantıyı kopyala")) { Self.copy(url.absoluteString) })
        return menu
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// Terminal şu an ekranda gösterilen sekmelerden biri mi; gizli sekmeler ağaçta saydam durur.
    var isShown = false {
        didSet {
            acceptsDrops = isShown
            // Kütüphane, macOS pencereyi "görünmüyor" bildirince çizimi durdurur ve yazılan harf ancak bildirim değişince
            // ekrana gelir. Bildirimin yanlış ya da geç gelmesi yazmayı bekletmesin diye gösterilen terminal hep çizer; gizliler durur.
            suspendsRenderingWhenNotVisible = !isShown
            probe.isActive = isShown
            if isShown, !oldValue { shownAt = ProcessInfo.processInfo.systemUptime }
        }
    }

    // MARK: Gecikme

    nonisolated let probe = TypingProbe()
    private(set) var shownAt: TimeInterval?
    /// Yazılan bir harf ekrana çizildi; süreleriyle bildirilir.
    static var onTyped: ((KokpitTerminalView, TypingSample) -> Void)?
    /// Karesi hazırlanmış, ekrana verilmeyi bekleyen harfi olan terminaller.
    private static var framedViews: [KokpitTerminalView] = []

    /// Çıktıyı izlemeye başlar. Kütüphane yalnızca "çıktı işlendi" der, içeriğini vermez.
    func watchOutput() {
        // Hazırlanan her karede `rangeChanged` çağrılsın diye.
        notifyUpdateChanges = true
        setProcessOutputHandler { [weak self] in self?.outputApplied() }
    }

    /// Ayrıştırma iş parçacığında çalışır.
    nonisolated func outputApplied() {
        if probe.output(now: ProcessInfo.processInfo.systemUptime) { scheduleRedrawCheck() }
    }

    nonisolated private func scheduleRedrawCheck() {
        DispatchQueue.main.asyncAfter(deadline: .now() + TypingProbe.redrawDelay) { [weak self] in
            MainActor.assumeIsolated { self?.checkRedraw() }
        }
    }

    /// Kütüphane, çizimi ekranın tazeleme sinyaline bırakır; sinyal gelmezse yazılan harf ekranda görünmez. Sinyal
    /// zamanında gelmediyse kare burada çizilir.
    private func checkRedraw() {
        switch probe.check(now: ProcessInfo.processInfo.systemUptime) {
        case .done: break
        case .later: scheduleRedrawCheck()
        case .redraw: redrawNow()
        }
    }

    private func redrawNow() {
        guard window != nil else { return }
        // Kütüphanenin kareyi sinyal beklemeden hazırlayan tek açık yolu.
        viewDidUnhide()
        guard !isUsingMetalRenderer else { return }
        noteFrame()
        displayIfNeeded()
    }

    override func rangeChanged(source: TerminalView, startY: Int, endY: Int) {
        super.rangeChanged(source: source, startY: startY, endY: endY)
        noteFrame()
    }

    private func noteFrame() {
        guard probe.framed(now: ProcessInfo.processInfo.systemUptime) else { return }
        // Metal kareyi kendi iş parçacığında verir; orada ölçüm kare hazırlanınca biter.
        if isUsingMetalRenderer { finishSample() } else if !Self.framedViews.contains(self) { Self.framedViews.append(self) }
    }

    /// Bir terminal çizimini bitirdi (`TerminalView.onFramePresented`).
    static func framePresented() {
        guard !framedViews.isEmpty else { return }
        let views = framedViews
        framedViews = []
        views.forEach { $0.finishSample() }
    }

    private func finishSample() {
        if let sample = probe.presented(now: ProcessInfo.processInfo.systemUptime) { Self.onTyped?(self, sample) }
    }

    /// Tuş yazı mı: ⌘/⌃ kısayolları, oklar, Return, Esc ve silme sayılmaz.
    static func isText(_ characters: String?, _ modifiers: NSEvent.ModifierFlags) -> Bool {
        guard modifiers.isDisjoint(with: [.command, .control]), let scalar = characters?.unicodeScalars.first else { return false }
        return scalar.value >= 0x20 && scalar.value != 0x7F && !(0xF700...0xF8FF).contains(scalar.value)
    }

    // MARK: Çizim

    /// Ekran kartıyla çizim isteniyor mu. Metal yalnızca pencereye yerleşmiş görünümde açılabilir; pencere yoksa
    /// görünüm pencereye girince açılır. Açılamazsa (ekran kartı yoksa) işlemciyle çizime devam edilir.
    var wantsMetal = false {
        didSet { if wantsMetal != oldValue { applyRenderer() } }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyRenderer()
    }

    private func applyRenderer() {
        guard window != nil, wantsMetal != isUsingMetalRenderer else { return }
        try? setUseMetal(wantsMetal)
    }

    // MARK: Sürükle bırak

    /// Bırakılabilenler: dosyalar (Finder), dosya sözü (ekran görüntüsü önizlemesi, Fotoğraflar) ve düz görüntü verisi.
    static let dropTypes: [NSPasteboard.PasteboardType] =
        [.fileURL, .png, .tiff] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    /// Dosyası olmayan bırakılan görüntülerin yazıldığı klasör; yalnızca kullanıcının okuyabildiği geçici klasör.
    static var dropDirectory: URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "kokpit-birakilan")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return directory
    }

    /// Terminal.app gibi: kabuğun özel saydığı karakterler ters bölüyle kaçırılır.
    nonisolated static func shellEscaped(_ path: String) -> String {
        let special: Set<Character> = [" ", "\t", "\n", "!", "\"", "#", "$", "&", "'", "(", ")", "*", ",", ";", "<", "=", ">", "?",
                                       "[", "\\", "]", "^", "`", "{", "|", "}", "~"]
        return path.reduce(into: "") { result, character in
            if special.contains(character) { result.append("\\") }
            result.append(character)
        }
    }

    /// Bırakılan dosyaların terminale yazılacak hali: kaçırılmış yollar, aralarında ve sonunda birer boşluk.
    /// Adında denetim karakteri olan dosya atlanır: satır başı ters bölüyle kaçırılamaz ve yapıştırma kipi kapalı bir
    /// kabukta Enter sayılır, yarım yazılmış komutu çalıştırırdı.
    nonisolated static func dropText(for urls: [URL]) -> String? {
        let paths = urls.filter(\.isFileURL).map { $0.path(percentEncoded: false) }
            .filter { !$0.unicodeScalars.contains { $0.properties.generalCategory == .control } }
            .map(shellEscaped)
        return paths.isEmpty ? nil : paths.joined(separator: " ") + " "
    }

    /// Gizli sekmeler görünenle aynı yerde, saydam olarak durur ve AppKit bırakma hedefini seçerken saydamlığa bakmaz.
    /// Hepsi kayıtlı olsaydı dosya en üstteki gizli sekmeye düşerdi; bu yüzden yalnızca görünen terminal kayıtlıdır.
    var acceptsDrops = false {
        didSet {
            guard acceptsDrops != oldValue else { return }
            if acceptsDrops { registerForDraggedTypes(Self.dropTypes) } else { unregisterDraggedTypes() }
        }
    }

    private func accepts(_ info: NSDraggingInfo) -> Bool {
        info.draggingPasteboard.availableType(from: Self.dropTypes) != nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepts(sender) ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepts(sender) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pasteboard = sender.draggingPasteboard
        window?.makeFirstResponder(self)
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let text = Self.dropText(for: urls) {
            pasteText(text)
            return true
        }
        if let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promises.isEmpty {
            receive(promises)
            return true
        }
        if let image = NSImage(pasteboard: pasteboard), let data = image.pngData {
            let file = Self.dropDirectory.appending(path: "\(UUID().uuidString).png")
            guard (try? data.write(to: file, options: .atomic)) != nil, let text = Self.dropText(for: [file]) else { return false }
            pasteText(text)
            return true
        }
        return false
    }

    /// Söz verilen dosyalar yazılınca hepsi tek seferde yapıştırılır.
    private func receive(_ promises: [NSFilePromiseReceiver]) {
        let destination = Self.dropDirectory.appending(path: UUID().uuidString)
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let queue = OperationQueue()
        let group = DispatchGroup()
        let lock = NSLock()
        nonisolated(unsafe) var received: [URL] = []
        for promise in promises {
            group.enter()
            promise.receivePromisedFiles(atDestination: destination, options: [:], operationQueue: queue) { url, error in
                if error == nil { lock.withLock { received.append(url) } }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            let urls = lock.withLock { received.sorted { $0.lastPathComponent < $1.lastPathComponent } }
            MainActor.assumeIsolated {
                if let text = Self.dropText(for: urls) { self?.pasteText(text) }
            }
        }
    }
}

extension NSImage {
    var pngData: Data? {
        guard let tiff = tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}

/// Eylemini kapanışla çalıştıran menü öğesi.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) kullanılmaz")
    }

    @objc private func run() {
        handler()
    }
}
