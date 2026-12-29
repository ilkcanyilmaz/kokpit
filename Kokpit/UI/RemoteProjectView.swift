import AppKit
import SwiftTerm
import SwiftUI

extension RemoteSession {
    /// Kenar çubuğu ve sekme çubuğundaki simge için yerel durum karşılığı.
    var sessionStatus: SessionStatus {
        switch status {
        case .idle: .idle
        case .working: .working
        case .waiting: .waiting(waitingText)
        case .done: .done
        }
    }
}

/// Başka bir Mac'teki projenin sekmeleri: terminaller orada çalışır, burada gösterilir ve klavye oraya gider.
struct RemoteProjectView: View {
    let store: WorkspaceStore
    let macs: RemoteMacs
    let link: RemoteProjectLink

    @State private var sync: SyncthingStatus.Report?
    /// Claude çalışırken kapatılmak istenen uzak sekme; onay bekler.
    @State private var pendingClose: RemoteSession?
    @State private var confirmsReturn = false
    @State private var isReturning = false
    private var connection: RemoteMacConnection? { macs.connection(for: link.host) }
    private var project: RemoteProject? { connection?.snapshot.projects.first { $0.id == link.projectID } }
    private var sessions: [RemoteSession] { project?.sessions.filter(\.isRunning) ?? [] }
    /// Projede seçili sekme (kenar çubuğuyla ortak); Mac'teki seçimi değiştirmez.
    private var selected: UUID? {
        get { store.remoteSessionSelection[link.id] }
        nonmutating set { store.remoteSessionSelection[link.id] = newValue }
    }
    private var showsChanges: Bool {
        get { store.remoteChangesShown.contains(link.id) }
        nonmutating set { if newValue { store.remoteChangesShown.insert(link.id) } else { store.remoteChangesShown.remove(link.id) } }
    }
    private var current: RemoteSession? {
        sessions.first { $0.id == selected } ?? sessions.first { $0.id == project?.selectedSessionID } ?? sessions.first
    }

    var body: some View {
        VStack(spacing: 0) {
            // Bağlantı kopunca terminal kaldırılmaz: son görülen hali üstte bir uyarıyla kalır, bağlantı dönünce sürer.
            if let connection, project != nil, connection.isConnected || connection.isReconnecting {
                if !connection.isConnected {
                    lostBanner(connection)
                } else if store.hasLocalContinuation(link) {
                    returnBanner(connection)
                }
                tabs(connection)
                    .disabled(!connection.isConnected)
                Divider()
                HStack(spacing: 0) {
                    if let session = current {
                        RemoteTerminal(connection: connection, sessionID: session.id, fontSize: store.preferences.fontSize,
                                       optionKey: store.preferences.optionKey)
                            .id("\(link.host)|\(session.id)")
                            .padding(.leading, 6)
                            .opacity(connection.isConnected ? 1 : 0.55)
                            .allowsHitTesting(connection.isConnected)
                    } else {
                        placeholder(String(localized: "Açık sekme yok"), detail: String(localized: "Yeni bir Claude ya da terminal sekmesi aç. Sekme \(connection.name) üzerinde çalışır."))
                    }
                    if showsChanges, connection.supportsChanges {
                        Divider()
                        RemoteChangesPane(connection: connection, link: link, session: current) { showsChanges = false }
                            .frame(width: 440)
                            .background(Surface.panel)
                    }
                }
            } else {
                unavailable
            }
        }
        .background { Surface.terminal.ignoresSafeArea() }
        // Görünen sekme sabitlenir: seçim boş kalsaydı o Mac'te sekme değiştirilince burada da ekran ve odak değişirdi.
        .onChange(of: current?.id, initial: true) { _, id in
            if let id, selected != id, !sessions.contains(where: { $0.id == selected }) { selected = id }
        }
        .confirmationDialog("Sekme kapatılsın mı?", isPresented: Binding { pendingClose != nil } set: { if !$0 { pendingClose = nil } },
                            presenting: pendingClose) { session in
            Button("Sekmeyi kapat", role: .destructive) { connection?.closeSession(session.id) }
        } message: { session in
            Text(Self.closeWarning(for: session) ?? "")
        }
        .confirmationDialog("Eve dönülsün mü?", isPresented: $confirmsReturn) {
            Button("Eve dön") { returnHome() }
        } message: {
            Text(returnWarnings.joined(separator: "\n\n"))
        }
        .task(id: "\(link.id)|\(store.preferences.syncthingStatus)") {
            guard store.preferences.syncthingStatus else {
                sync = nil
                return
            }
            while !Task.isCancelled {
                sync = await SyncthingStatus.check(paths: syncPaths)
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    /// Projenin klasörü ve bu Mac'te onun konuşmalarının tutulduğu klasör.
    private var syncPaths: [String] {
        let configDir = store.account(forPath: link.path).configDir
        let history = HistoryReader.directory(projectPath: link.path, configDir: configDir, home: URL.homeDirectory)
        return [link.path, history.path(percentEncoded: false)]
    }

    private var hasLocalCopy: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: link.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    @ViewBuilder
    private var syncLine: some View {
        if let sync {
            Label(sync.summary, systemImage: sync.isUpToDate ? "checkmark.circle" : "arrow.triangle.2.circlepath")
                .foregroundStyle(sync.isUpToDate ? Surface.done : Surface.waiting)
                .help(String(localized: "Eşitlenen paylaşımlar: \(sync.folders.joined(separator: ", "))"))
        } else if store.preferences.syncthingStatus {
            Label("Syncthing durumu okunamadı", systemImage: "questionmark.circle").foregroundStyle(.secondary)
        }
    }

    /// Bağlantı yokken bu Mac'te devam edilmişti, Mac geri geldi: yerel sekmeler kapanıp oradaki konuşmalar sürdürülür.
    private func returnBanner(_ connection: RemoteMacConnection) -> some View {
        let busy = macs.isBusyAtHome(link) ? String(localized: "\(connection.name) üzerindeki Claude hâlâ çalışıyor; bitince dönebilirsin") : nil
        return HStack(spacing: 12) {
            Image(systemName: "arrow.uturn.backward.circle.fill").font(.title2).foregroundStyle(Surface.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(connection.name) geri geldi. Bu projeye bu Mac'te devam ediyordun.").fontWeight(.semibold)
                Text("Eve dönünce \(connection.name) üzerindeki Claude sekmeleri buradaki konuşmayla yeniden başlar, bunun için burada açılan sekmeler kapanır. Önce dosyaların ve konuşmaların eşitlendiğinden emin ol.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                syncLine.font(.caption)
                if let busy { Label(busy, systemImage: "clock").font(.caption).foregroundStyle(Surface.waiting) }
            }
            Spacer()
            let isSyncing = store.preferences.syncthingStatus && sync?.isSyncing == true
            Button("Eve dön") { returnWarnings.isEmpty ? returnHome() : (confirmsReturn = true) }
                .buttonStyle(.borderedProminent)
                .disabled(isReturning || busy != nil || isSyncing)
                .help(busy ?? (isSyncing ? String(localized: "Syncthing eşitlemeyi bitirince açılır") : ""))
        }
        .padding(12)
        .background(Surface.raised)
    }

    /// Dönmeden önce sorulacaklar: burada çalışan Claude ve bittiği doğrulanamayan eşitleme. Eşitleme okunamıyorsa ya da bir
    /// cihaz bağlı değilse düğme kilitli kalmaz; hiç bitmeyecek bir eşitleme beklenirdi.
    private var returnWarnings: [String] {
        var warnings = [store.returnWarning(link.id)].compactMap(\.self)
        if store.preferences.syncthingStatus, sync?.isUpToDate != true {
            let state = sync?.summary ?? String(localized: "Syncthing durumu okunamadı")
            warnings.append(String(localized: "Eşitlemenin bittiği doğrulanamadı (\(state)). Dosyalar ya da konuşmalar oraya ulaşmadıysa Claude orada eski halleriyle başlar."))
        }
        return warnings
    }

    private func returnHome() {
        isReturning = true
        Task {
            await macs.returnHome(link.id)
            isReturning = false
        }
    }

    /// Yerel sekmelerdeki gibi: çalışan ya da yanıt bekleyen Claude sormadan kapatılmaz.
    static func closeWarning(for session: RemoteSession) -> String? {
        guard session.isClaude else { return nil }
        return switch session.status {
        case .working: String(localized: "Claude bu sekmede hâlâ çalışıyor; süreç sonlanır.")
        case .waiting: String(localized: "Claude bu sekmede yanıtını bekliyor; süreç sonlanır.")
        case .idle, .done: nil
        }
    }

    private func requestClose(_ session: RemoteSession, _ connection: RemoteMacConnection) {
        if Self.closeWarning(for: session) == nil { connection.closeSession(session.id) } else { pendingClose = session }
    }

    private func tabs(_ connection: RemoteMacConnection) -> some View {
        HStack(spacing: 2) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(sessions) { session in
                        let isSelected = session.id == current?.id
                        HStack(spacing: 6) {
                            StatusIcon(status: session.sessionStatus)
                            Text(session.title.isEmpty ? (session.isClaude ? "Claude" : "Terminal") : session.title)
                                .lineLimit(1).truncationMode(.tail).frame(maxWidth: 220, alignment: .leading)
                            Button { requestClose(session, connection) } label: {
                                Image(systemName: "xmark").font(.caption2.weight(.semibold)).frame(width: 16, height: 16)
                            }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                            .help("Sekmeyi \(connection.name) üzerinde kapat")
                        }
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(isSelected ? Color.primary.opacity(0.09) : .clear, in: .rect(cornerRadius: 7))
                        .contentShape(Rectangle())
                        .onTapGesture { selected = session.id }
                    }
                }
                .padding(.horizontal, 8)
            }
            if let current, connection.loading.contains(current.id) {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Yükleniyor").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
                .help("Sekmenin güncel ekranı \(connection.name) üzerinden alınıyor; o zamana kadar son görülen hâli gösterilir.")
            }
            Menu {
                Button("Claude oturumu aç") { connection.newSession(in: link.projectID, kind: "claude") }
                Button("Terminal aç") { connection.newSession(in: link.projectID, kind: "shell") }
            } label: {
                Glyph("add", 15)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("\(connection.name) üzerinde yeni sekme")
            Button { showsChanges.toggle() } label: {
                Image("kp-changes").foregroundStyle(showsChanges ? Surface.accent : Color.secondary)
            }
            .buttonStyle(.borderless)
            .disabled(!connection.supportsChanges)
            .help(connection.supportsChanges ? "Değişiklikler (\(connection.name) üzerindeki çalışma kopyası)"
                  : "\(connection.name) üzerindeki Kokpit değişiklikleri gösteremiyor; o Mac'te Kokpit'i güncelle.")
            .accessibilityLabel("Değişiklikler")
            .padding(.trailing, 10)
        }
        .frame(height: 40)
    }

    @ViewBuilder
    private var unavailable: some View {
        if !macs.isEnabled {
            placeholder(String(localized: "Uzak Mac'ler kapalı"), detail: String(localized: "Ayarlar › Uzaktan erişim › Başka Mac'lerdeki Kokpit'e bağlan'ı aç."))
        } else if let connection {
            switch connection.phase {
            case .denied(let reason):
                placeholder(String(localized: "\(connection.name) bağlantıyı reddetti"), detail: String(localized: "\(reason) Ayarlar › Uzaktan erişim'den eşleştirmeyi kaldırıp yeniden ekle."))
            case .connected:
                placeholder(String(localized: "Proje bulunamadı"), detail: String(localized: "\(link.name) artık \(connection.name) üzerindeki Kokpit'te yok. Kenar çubuğundan kaldırabilirsin."))
            case .idle, .connecting:
                // Bağlantı koptuktan sonraki denemelerde çevrimdışı ekranı kalır; düğmeler kaybolup geri gelmez.
                if connection.lostAt != nil {
                    offline(connection, reason: String(localized: "Bağlantı kesildi"))
                } else {
                    placeholder(String(localized: "\(connection.name) bağlanıyor…"), detail: nil, progress: true)
                }
            case .failed(let reason):
                offline(connection, reason: reason)
            }
        } else {
            placeholder(String(localized: "Mac eşleşmiş değil"), detail: String(localized: "Bu projenin Mac'i (\(link.host)) artık eşleşmiş değil. Ayarlar › Uzaktan erişim'den yeniden ekle."))
        }
    }

    /// Bağlantı koptu ama terminal duruyor: kendiliğinden yeniden bağlanılır; beklemek istemeyen burada devam edebilir.
    private func lostBanner(_ connection: RemoteMacConnection) -> some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(connection.name) ile bağlantı kesildi, yeniden bağlanıyor…").fontWeight(.semibold)
                Text(lostDetail(connection))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            retryButton(connection)
            if let localID = link.localProjectID, store.hasLocalContinuation(link) {
                Button("Bu Mac'teki kopyaya git") { store.selectProject(localID) }
            } else if hasLocalCopy {
                Button("Bu Mac'te devam et") { store.continueLocally(link.id) }
                    .help("\(link.path.abbreviatingHome) bu Mac'te açılır ve Claude konuşmaları buradaki hesapla sürdürülür. Dosyalar bu Mac'teki kopyada değişir.")
            }
        }
        .padding(12)
        .background(Surface.raised)
    }

    /// Kaydı bu Mac'e eşitlenmemiş konuşmalar burada sürdürülemez; düğmeye basmadan önce söylenir.
    private var missingConversations: String? {
        let total = link.conversations?.count ?? 0
        let missing = total - store.resumableConversations(of: link).count
        return missing > 0 ? String(localized: "Oradaki \(total) Claude konuşmasından \(missing) tanesinin kaydı bu Mac'te yok; burada sürdürülemez.") : nil
    }

    private func lostDetail(_ connection: RemoteMacConnection) -> String {
        var parts = [String(localized: "Terminalde son görülen hali duruyor.")]
        if hasLocalCopy, !store.hasLocalContinuation(link), let missingConversations { parts.append(missingConversations) }
        if case .failed(let reason) = connection.phase { parts.append(reason + ".") }
        if let lostAt = connection.lostAt { parts.append(String(localized: "Kopma: \(lostAt.formatted(date: .omitted, time: .shortened)).")) }
        return parts.joined(separator: " ")
    }

    /// Mac'e ulaşılamıyor: klasör bu Mac'te de varsa (örneğin Syncthing ile) burada devam edilebilir.
    private func offline(_ connection: RemoteMacConnection, reason: String) -> some View {
        VStack(spacing: 12) {
            Text("\(connection.name) ulaşılamıyor").font(.title3.weight(.semibold))
            Text("\(reason). Kendiliğinden yeniden denenir.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 440)
            retryButton(connection)
            if let localID = link.localProjectID, store.hasLocalContinuation(link) {
                Button("Bu Mac'teki kopyaya git") { store.selectProject(localID) }
                    .buttonStyle(.borderedProminent)
            } else if hasLocalCopy {
                let count = store.resumableConversations(of: link).count
                Button("Bu Mac'te devam et") { store.continueLocally(link.id) }
                    .buttonStyle(.borderedProminent)
                Text(count > 0
                     ? "\(link.path.abbreviatingHome) bu Mac'te açılır ve oradaki \(count) Claude konuşması buradaki hesapla sürdürülür. Dosyalar bu Mac'teki kopyada değişir."
                     : "\(link.path.abbreviatingHome) bu Mac'te açılır ve yeni bir Claude sekmesi başlar. Dosyalar bu Mac'teki kopyada değişir.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 440)
                if let missing = missingConversations {
                    Text(missing).font(.caption).foregroundStyle(Surface.waiting).multilineTextAlignment(.center).frame(maxWidth: 440)
                }
                syncLine.font(.caption)
            } else {
                Text("\(link.path.abbreviatingHome) bu Mac'te yok; burada devam edilemez.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Kendiliğinden deneme 30 saniyeye kadar aralıklarla yapılır; beklemek istemeyen hemen dener.
    private func retryButton(_ connection: RemoteMacConnection) -> some View {
        Button("Şimdi dene") { connection.retryNow() }
            .disabled(connection.phase == .connecting)
            .help("\(connection.name) adresine hemen yeniden bağlanmayı dener.")
    }

    private func placeholder(_ title: String, detail: String?, progress: Bool = false) -> some View {
        VStack(spacing: 10) {
            if progress { ProgressView().controlSize(.small) }
            Text(title).font(.title3.weight(.semibold))
            if let detail { Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Uzaktaki sekmenin terminali: çıktı Mac'ten gelir, tuşlar Mac'e gider, boyut Mac'teki terminale bildirilir.
struct RemoteTerminal: NSViewRepresentable {
    let connection: RemoteMacConnection
    let sessionID: UUID
    let fontSize: Double
    var optionKey = OptionKey.characters

    func makeNSView(context: Context) -> RemoteTerminalView {
        let view = RemoteTerminalView(frame: .zero)
        optionKey.apply(to: view)
        view.connection = connection
        view.sessionID = sessionID
        view.fontSize = fontSize
        view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        view.applyTheme(dark: context.environment.colorScheme == .dark)
        let connection = connection, sessionID = sessionID
        view.onInput = { [weak connection] data in connection?.input(sessionID, data) }
        view.onSize = { [weak connection, weak view] cols, rows in
            guard let view else { return }
            connection?.fit(sessionID, owner: view, cols: cols, rows: rows)
        }
        connection.subscribe(sessionID, owner: view) { [weak view] data, reset, _, _ in
            view?.apply(data, reset: reset)
        }
        view.requestFit()
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ view: RemoteTerminalView, context: Context) {
        let dark = context.environment.colorScheme == .dark
        if view.isDark != dark { view.applyTheme(dark: dark) }
        optionKey.apply(to: view)
        if view.fontSize != fontSize {
            view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
            view.fontSize = fontSize
        }
    }

    static func dismantleNSView(_ view: RemoteTerminalView, coordinator: ()) {
        view.connection?.unsubscribe(view.sessionID, owner: view, screen: TerminalReplay.seed(of: view))
    }
}

final class RemoteTerminalView: TerminalView, TerminalViewDelegate {
    var onInput: ((Data) -> Void)?
    var onSize: ((Int, Int) -> Void)?
    var isDark: Bool?
    var fontSize: Double = 0
    weak var connection: RemoteMacConnection?
    var sessionID = UUID()

    override init(frame: CGRect) {
        super.init(frame: frame)
        terminalDelegate = self
        registerForDraggedTypes(KokpitTerminalView.dropTypes)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) kullanılmıyor") }

    func applyTheme(dark: Bool) {
        nativeBackgroundColor = TerminalTheme.background(dark: dark)
        nativeForegroundColor = TerminalTheme.foreground(dark: dark)
        installColors(TerminalTheme.palette(dark: dark))
        isDark = dark
    }

    /// Gelen çıktı şu an işleniyor. Çıktı ana iş parçacığında ve beklemeden işlenir; bayrak yalnızca orada değişir.
    private nonisolated(unsafe) var isFeeding = false
    /// Programın kopyaladığı metin (OSC 52) bu Mac'in panosuna yazılır.
    var onCopy: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// Saklanan çıktısı yeniden oynatılan ekranların, panoya yazma istekleri henüz atılmamış olanları.
    private var replays = 0

    func apply(_ data: Data, reset: Bool) {
        isFeeding = true
        defer { isFeeding = false }
        // Tam sıfırlama: önceki bağlantıdan kalan ekran ve kipler temizlenir, saklanan çıktı baştan yazılır.
        if reset {
            replays += 1
            feed(text: "\u{1B}c")
        }
        if !data.isEmpty { feed(byteArray: ArraySlice([UInt8](data))) }
        // Çıktının içindeki pano istekleri ana kuyrukta bundan önce sıraya girdi; hepsi atıldıktan sonra sayaç düşer.
        if reset { DispatchQueue.main.async { [weak self] in self?.replays -= 1 } }
    }

    /// Terminalin kendi yazdıkları. Çıktıdaki sorgulara (imleç konumu, terminal türü, renk…) verdiği yanıtlar gönderilmez:
    /// onları sekmenin çalıştığı Mac'teki terminal zaten yanıtlar, buradan gidenler istem satırına yazı olarak düşerdi.
    /// Fare olayları çıktı işlenirken oluşmaz ve gönderilir.
    override nonisolated func send(source: Terminal, data: ArraySlice<UInt8>) {
        guard !isFeeding else { return }
        super.send(source: source, data: data)
    }

    /// Görünümün son bilinen boyutu; kütüphane her boyut değişiminde bildirir.
    private var size: (cols: Int, rows: Int)?

    /// Mac'teki terminal bu görünümün boyutuna uysun.
    func requestFit() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let size else { return }
            onSize?(size.cols, size.rows)
        }
    }

    // MARK: TerminalViewDelegate

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        // Claude Code panodaki görüntüyü ⌃V ile alır, ama sekme o Mac'te çalıştığı için oranın panosunu okurdu.
        // Buradaki panoda dosya ya da görüntü varsa önce o Mac'e gönderilir.
        if Array(data) == [0x16], let uploads = Self.uploads(from: .general) {
            upload(uploads)
            return
        }
        onInput?(Data(data))
    }
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        size = (newCols, newRows)
        onSize?(newCols, newRows)
    }
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        if let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased()) { NSWorkspace.shared.open(url) }
    }
    func bell(source: TerminalView) {}
    func clipboardCopy(source: TerminalView, content: Data) {
        // Yeniden oynatılan eski çıktıdaki kopyalama, kullanıcının sonradan kopyaladığının yerine geçmesin.
        guard replays == 0, let text = String(data: content, encoding: .utf8) else { return }
        onCopy(text)
    }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    // MARK: Dosya gönderme

    /// Sekme o Mac'te çalışır; buradaki dosyanın yolu orada anlamsızdır. Yapıştırılan ya da bırakılan dosyalar ve
    /// görüntüler o Mac'e gönderilir, orada kaydedilip yolları istem satırına yazılır.
    override func paste(_ sender: Any) {
        guard let uploads = Self.uploads(from: .general) else {
            super.paste(sender)
            return
        }
        upload(uploads)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.availableType(from: KokpitTerminalView.dropTypes) != nil ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pasteboard = sender.draggingPasteboard
        window?.makeFirstResponder(self)
        if let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promises.isEmpty,
           pasteboard.availableType(from: [.fileURL]) == nil {
            receive(promises)
            return true
        }
        guard let uploads = Self.uploads(from: pasteboard, prefersText: false) else { return false }
        upload(uploads)
        return true
    }

    /// Panodaki dosyalar ya da görüntü; yalnızca yazı varsa (`prefersText` iken yazı da varsa) `nil`, yazı olarak yapıştırılır.
    /// Finder dosyayla birlikte adını da yazı olarak koyar; bu yüzden önce dosyalara bakılır.
    private static func uploads(from pasteboard: NSPasteboard, prefersText: Bool = true) -> RemoteUpload.Batch? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return RemoteUpload.read(urls)
        }
        if prefersText, pasteboard.availableType(from: [.string]) != nil { return nil }
        guard pasteboard.availableType(from: [.png, .tiff]) != nil, let data = NSImage(pasteboard: pasteboard)?.pngData else { return nil }
        return RemoteUpload.Batch(items: [.init(name: "gorsel.png", data: data)], skipped: [])
    }

    /// Söz verilen dosyalar (ekran görüntüsü önizlemesi, Fotoğraflar) önce buraya yazılır, sonra gönderilir.
    private func receive(_ promises: [NSFilePromiseReceiver]) {
        let destination = KokpitTerminalView.dropDirectory.appending(path: UUID().uuidString)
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
            MainActor.assumeIsolated { self?.upload(RemoteUpload.read(urls)) }
        }
    }

    /// Dosyalar sırayla gönderilir ki yolları istem satırına bırakılış sırasıyla yazılsın; sorun olursa toplu söylenir.
    private func upload(_ batch: RemoteUpload.Batch) {
        guard let connection else { return }
        let session = sessionID
        var problems = batch.skipped.map(RemoteUpload.skippedText)
        Task { @MainActor [weak self, weak connection] in
            for item in batch.items {
                guard let connection else { break }
                if let error = await connection.attach(item.data, name: item.name, to: session) { problems.append(error) }
            }
            guard let self, !problems.isEmpty else { return }
            let alert = NSAlert()
            alert.messageText = String(localized: "Dosya gönderilemedi")
            alert.informativeText = problems.joined(separator: "\n")
            if let window = self.window { alert.beginSheetModal(for: window, completionHandler: nil) } else { alert.runModal() }
        }
    }
}

/// Uzak sekmeye gönderilecek dosyalar.
enum RemoteUpload {
    struct Item: Equatable {
        var name: String
        var data: Data
    }

    struct Batch: Equatable {
        var items: [Item]
        /// Gönderilemeyecek dosyaların adları: klasör, sınırdan büyük ya da okunamayan.
        var skipped: [String]
    }

    nonisolated static func skippedText(_ name: String) -> String {
        String(localized: "\(name) gönderilemedi: klasörler gönderilmez, dosya en fazla \(RemoteProtocol.attachmentLimit / 1_048_576) MB olabilir.")
    }

    nonisolated static func read(_ urls: [URL]) -> Batch {
        var batch = Batch(items: [], skipped: [])
        for url in urls where url.isFileURL {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true, let size = values?.fileSize, size > 0, size <= RemoteProtocol.attachmentLimit,
                  let data = try? Data(contentsOf: url) else {
                batch.skipped.append(url.lastPathComponent)
                continue
            }
            batch.items.append(Item(name: url.lastPathComponent, data: data))
        }
        return batch
    }
}

/// Uzak projenin değişiklikleri: liste ve diff o Mac'te hesaplanır, burada salt okunur gösterilir.
struct RemoteChangesPane: View {
    let connection: RemoteMacConnection
    let link: RemoteProjectLink
    let session: RemoteSession?
    let onClose: () -> Void
    @State private var changes: RemoteChanges?
    @State private var selectedPath: String?
    @State private var diff: [DiffLine] = []
    @State private var truncated = false
    /// Seçili dosyanın diff'i neden boş: yükleniyor, okunamadı ya da dosya artık değişmiş görünmüyor.
    @State private var diffState = DiffState.loading
    /// Son diff isteği; sekme ya da dosya değişince öncekinin geç gelen yanıtı yazılmaz.
    @State private var diffRequest = UUID()
    @State private var isLoading = false
    @State private var failed = false

    private enum DiffState { case loading, shown, unavailable, failed }

    /// Sekme değişince ya da Claude bir turu bitirince liste yenilenir.
    private var refreshKey: String { "\(session?.id.uuidString ?? "")|\(session?.status.rawValue ?? "")" }

    var body: some View {
        let files = changes?.files ?? []
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("Değişiklikler", image: "kp-changes").font(.headline).lineLimit(1).layoutPriority(1)
                if let branch = changes?.branch {
                    Label(branch, systemImage: "arrow.triangle.branch").font(.caption).lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal, 7).padding(.vertical, 3).background(.quaternary, in: .capsule).help(branch)
                }
                Spacer()
                if !files.isEmpty {
                    Text("\(changes?.total ?? files.count) dosya").foregroundStyle(.secondary).lineLimit(1)
                    Text("+\(files.compactMap(\.added).reduce(0, +))").foregroundStyle(Surface.done)
                    Text("−\(files.compactMap(\.removed).reduce(0, +))").foregroundStyle(.red)
                }
                Button { Task { await reload() } } label: { Glyph("refresh", 15) }
                    .help("Değişiklikleri yeniden oku").accessibilityLabel("Yenile")
                PanelCloseButton(title: String(localized: "Değişiklikleri kapat"), close: onClose)
            }
            .font(.callout).monospacedDigit().padding(10)
            Divider()
            if failed {
                ContentUnavailableView("\(connection.name) yanıt vermedi", systemImage: "exclamationmark.triangle",
                                       description: Text("Bağlantı yeniden kurulunca yenile."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if changes?.isRepository != true {
                ContentUnavailableView {
                    Label { Text(isLoading || changes == nil ? "Okunuyor…" : "Git deposu bulunamadı") } icon: { Glyph("folder", 32) }
                } description: {
                    Text(link.path.abbreviatingHome).lineLimit(2).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if files.isEmpty {
                ContentUnavailableView {
                    Label { Text("Değişiklik yok") } icon: { Glyph("done", 32).foregroundStyle(Surface.done) }
                } description: {
                    Text("Çalışma kopyası son commit ile aynı.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(files, selection: $selectedPath) { file in
                    HStack(spacing: 8) {
                        Text(file.status).font(.caption.monospaced()).foregroundStyle(.secondary).frame(width: 22, alignment: .leading)
                        Text(file.path).font(.callout.monospaced()).lineLimit(1).truncationMode(.head)
                        Spacer()
                        if let added = file.added { Text("+\(added)").foregroundStyle(Surface.done) }
                        if let removed = file.removed { Text("−\(removed)").foregroundStyle(.red) }
                    }
                    .font(.caption)
                    .tag(file.path)
                }
                .scrollContentBackground(.hidden)
                .frame(height: min(CGFloat(files.count) * 26 + 14, 170))
                if changes?.total != nil {
                    Text("Liste çok uzun; yalnızca ilk \(files.count) dosya gösteriliyor.").font(.caption).foregroundStyle(.secondary).padding(8)
                }
                Divider()
                GeometryReader { geometry in
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            diffNote
                            ForEach(diff) { DiffLineRow(line: $0) }
                            if truncated {
                                Text("Diff çok uzun; yalnızca başı gösteriliyor.").font(.caption).foregroundStyle(.secondary).padding(8)
                            }
                        }
                        .frame(minWidth: geometry.size.width, alignment: .leading)
                        .padding(.vertical, 6)
                    }
                }
                .background(Surface.terminal)
            }
        }
        .task(id: refreshKey) { await reload() }
        .onChange(of: selectedPath) {
            // Önceki dosyanın diff'i yeni seçilenin altında kalmasın.
            diff = []
            truncated = false
            diffState = .loading
            Task { await loadDiff() }
        }
    }

    @ViewBuilder
    private var diffNote: some View {
        let note: LocalizedStringKey? = switch diffState {
        case .loading: "Okunuyor…"
        case .shown: nil
        case .unavailable: "Bu dosya artık değişmiş görünmüyor. Listeyi yenile."
        case .failed: "Diff okunamadı; \(connection.name) yanıt vermedi."
        }
        if let note, selectedPath != nil { Text(note).font(.caption).foregroundStyle(.secondary).padding(8) }
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }
        let answer = await connection.changes(in: link.projectID, session: session?.id)
        // Bu sırada sekme değiştiyse yanıt başka bir çalışma kopyasınındır; yeni sekmenin isteği ayrıca gider.
        guard !Task.isCancelled else { return }
        guard let result = answer else {
            failed = true
            return
        }
        failed = false
        changes = result
        if let selectedPath, !result.files.contains(where: { $0.path == selectedPath }) { self.selectedPath = nil }
        if selectedPath == nil { selectedPath = result.files.first?.path } else { await loadDiff() }
    }

    private func loadDiff() async {
        guard let path = selectedPath else {
            diff = []
            return
        }
        let request = UUID()
        diffRequest = request
        let result = await connection.diff(of: path, in: link.projectID, session: session?.id)
        guard diffRequest == request, selectedPath == path else { return }
        diffState = switch result?.available {
        case true: .shown
        case false: .unavailable
        case nil: .failed
        }
        diff = (result?.lines ?? []).enumerated().map { index, line in
            let kind: DiffLine.Kind = switch line.kind {
            case .header: .header
            case .hunk: .hunk
            case .added: .added
            case .removed: .removed
            case .context: .context
            }
            return DiffLine(id: index, kind: kind, text: line.text)
        }
        truncated = result?.truncated ?? false
    }
}
