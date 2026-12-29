import AppKit
import SwiftUI

/// Yan panel sekmelerinin içeriğini çizmek için gereken ortak nesneler.
@MainActor
struct SideContext {
    let store: WorkspaceStore
    let browsers: BrowserHub
    let turns: TurnLog
    let devices: DeviceHub
    let files: FilesHub
}

/// Ana alan ile yan panelin genişlikleri.
enum SideLayout {
    static let headerHeight: CGFloat = 52
    static let railWidth: CGFloat = 48
    static let minimumSide: CGFloat = 320
    static let minimumMain: CGFloat = 260

    /// Yan panelin genişliği. `share`: kullanıcının sürükleyerek ayarladığı oran.
    static func sideWidth(total: CGFloat, share: Double, isShrunk: Bool, isExpanded: Bool) -> CGFloat {
        if isShrunk { return min(railWidth, total) }
        if isExpanded { return total }
        return open(total: total, share: share)
    }

    /// Açık (genişletilmemiş) panelin genişliği. Pencere ikisine de yetmiyorsa alan eşit bölünür.
    static func open(total: CGFloat, share: Double) -> CGFloat {
        guard total >= minimumSide + minimumMain else { return (total / 2).rounded() }
        return min(max((total * share).rounded(), minimumSide), total - minimumMain)
    }
}

/// Şeritte görünen tek bir sekme. Tarayıcının her sayfası ayrı sekmedir.
enum SideChip: Identifiable {
    case tab(SideTab)
    case page(BrowserController)

    var id: String {
        switch self {
        case .tab(let tab): tab.rawValue
        case .page(let page): "page:\(page.id)"
        }
    }

    var tab: SideTab { if case .tab(let tab) = self { tab } else { .browser } }
    var page: BrowserController? { if case .page(let page) = self { page } else { nil } }
}

extension SideContext {
    /// Şeritteki sekmeler, sırasıyla. Tarayıcı sayfaları ilk kez gösterilene kadar tek sekme olarak durur; böylece
    /// açılışta hiçbir sayfa yüklenmez.
    func chips(of project: Project) -> [SideChip] {
        store.dockedTabs(of: project).flatMap { tab -> [SideChip] in
            guard tab == .browser, let tabs = browsers.existing(for: project.id) else { return [.tab(tab)] }
            return tabs.docked.map { .page($0) }
        }
    }

    func isActive(_ chip: SideChip, in project: Project) -> Bool {
        guard store.side(of: project).active == chip.tab else { return false }
        guard let page = chip.page else { return true }
        return browsers.existing(for: project.id)?.panelPage?.id == page.id
    }

    func title(of chip: SideChip, in project: Project) -> String {
        switch chip {
        case .page(let page):
            return page.displayTitle
        case .tab(.session(let id)):
            return project.sessions.first { $0.id == id }.map(store.title(for:)) ?? SideTab.session(id).title
        case .tab(.device(let platform, let id)):
            return id.flatMap { devices.device($0, platform) }?.name ?? platform.label
        case .tab(let tab): return tab.title
        }
    }

    /// Üzerine gelince görünen yazı: cihazda sürümü ve açık olup olmadığı da yazar.
    func help(of chip: SideChip, in project: Project) -> String {
        guard let device = device(of: chip) else { return title(of: chip, in: project) }
        return "\(device.name) · " + (device.isRunning ? String(localized: "\(device.system) · açık") : String(localized: "\(device.system) · kapalı"))
    }

    func device(of chip: SideChip) -> VirtualDevice? {
        guard case .device(let platform, let id?) = chip.tab else { return nil }
        return devices.device(id, platform)
    }

    func select(_ chip: SideChip, in project: Project) {
        if let page = chip.page { browsers.existing(for: project.id)?.select(page.id) }
        store.openSideTab(chip.tab, for: project.id)
    }

    /// Sekmeyi kapatır. Oturum sekmesinde çalışan iş varsa önce sorulur; tarayıcının son sayfası kapanınca sekmesi de kalkar.
    func close(_ chip: SideChip, in project: Project) {
        switch chip {
        case .tab(.session(let id)): store.requestClose(id)
        case .tab(let tab): store.closeSideTab(tab, for: project.id)
        case .page(let page):
            guard let tabs = browsers.existing(for: project.id) else { return }
            let isLast = tabs.docked.count <= 1
            tabs.close(page.id)
            if isLast { store.closeSideTab(.browser, for: project.id) }
        }
    }

    func detach(_ chip: SideChip, in project: Project) {
        guard let page = chip.page, let tabs = browsers.existing(for: project.id) else {
            return store.detachSideTab(chip.tab, for: project.id)
        }
        store.detachSideTab(.browser, page: page.id, for: project.id, remainingPages: tabs.docked.count - 1)
        tabs.setDetached(true, page.id)
    }

    /// Ayrı penceredeki sekmeyi panele geri alır. Pencerenin kendisi depo değişince kapanır.
    func dock(_ window: WorkspaceStore.SideWindow) {
        if let page = window.page, let tabs = browsers.existing(for: window.projectID) {
            tabs.setDetached(false, page)
            if store.sideWindows.contains(window) { tabs.select(page) }
        }
        store.dockSideWindow(window)
    }

    func newPage(in project: Project) {
        // Sayfalar ilk kez kuruluyorsa zaten boş bir sayfayla gelir.
        let isNew = browsers.existing(for: project.id) == nil
        let tabs = browsers.tabs(for: project, store: store)
        if !isNew, tabs.panelPage?.currentURL != nil || tabs.docked.isEmpty || store.side(of: project).tabs.contains(.browser) { tabs.newTab() }
        store.openSideTab(.browser, for: project.id)
    }

    func open(_ tab: SideTab, in project: Project) {
        if tab == .browser { return newPage(in: project) }
        guard let platform = tab.platform, tab.deviceID == nil else { return store.openSideTab(tab, for: project.id) }
        // İlkinde projenin cihazı gelir; cihaz sekmesi varken yeni bir cihaz seçilir.
        let hasDevice = store.side(of: project).tabs.contains { $0.platform == platform && $0.deviceID != nil }
        store.openSideTab(hasDevice ? tab : store.deviceTab(platform, in: project), for: project.id)
    }
}

extension SideTab {
    var glyph: String {
        switch self {
        case .changes: "changes"
        case .files: "files"
        case .browser: "browser"
        case .device: "phone"
        case .design: "design"
        case .session: "terminal"
        }
    }

    var shortcutAction: ShortcutAction? {
        switch self {
        case .changes: .toggleChanges
        case .files: .toggleFiles
        case .browser: .toggleBrowser
        case .device(.ios, _): .toggleIOSSimulator
        case .device(.android, _): .toggleAndroidEmulator
        case .design: .toggleDesign
        case .session: nil
        }
    }

    @MainActor var shortcut: String? { shortcutAction.flatMap { Shortcuts.shared.label(for: $0) } }

    var summary: String {
        switch self {
        case .changes: String(localized: "Claude'un değiştirdiği dosyalar ve farkları")
        case .files: String(localized: "Kodları ve Markdown dosyalarını oku, düzenle")
        case .browser: String(localized: "Yerel siteni ya da bir web sayfasını aç")
        case .device(.ios, _): String(localized: "iPhone ve iPad'de dene")
        case .device(.android, _): String(localized: "Pixel ve öteki sanal cihazlarda dene")
        case .design: String(localized: "Projedeki tasarım dosyalarını önizle")
        case .session: String(localized: "Claude'un yanında ikinci bir komut satırı")
        }
    }
}

// MARK: Panel

/// Yan panelin başlığı, sekme şeridi ve içeriği. Oturum sekmesinin terminali burada değil, `ProjectView`daki ortak
/// terminal listesinde çizilir; bu yüzden içerik alanı o sekmede boş kalır.
struct SidePanelView: View {
    let context: SideContext
    let project: Project
    /// Kenar çubuğu kapalıyken genişletilmiş panelin başlığı pencere düğmelerinin altında kalmasın diye.
    let leadingInset: CGFloat

    private var store: WorkspaceStore { context.store }

    var body: some View {
        let side = store.side(of: project)
        if side.isShrunk {
            SideRail(context: context, project: project)
        } else {
            let isExpanded = store.isSideExpanded(project)
            VStack(spacing: 0) {
                SideHeader(context: context, project: project, isExpanded: isExpanded)
                    .padding(.leading, isExpanded ? leadingInset : 0)
                Divider()
                if let tab = store.visibleSideTab(of: project) {
                    SideContent(context: context, project: project, tab: tab, page: nil, isExpanded: isExpanded)
                        .id("\(project.id)|\(tab.rawValue)")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    SideChooser(context: context, project: project)
                }
                if isExpanded { SideReplyBar(store: store) }
            }
            .background(Surface.panel)
        }
    }
}

private struct SideHeader: View {
    let context: SideContext
    let project: Project
    let isExpanded: Bool
    @State private var hovered: String?

    private var store: WorkspaceStore { context.store }

    var body: some View {
        let chips = context.chips(of: project)
        HStack(spacing: 6) {
            if isExpanded {
                Button { store.toggleSideExpanded() } label: {
                    Label("Oturumu göster", systemImage: "sidebar.left").labelStyle(.titleAndIcon).fixedSize().padding(.horizontal, 10).frame(height: 28)
                        .background(Surface.raised, in: .rect(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help(Shortcuts.shared.titled(String(localized: "Paneli eski genişliğine döndürür"), .expandSidePanel))
            }
            if chips.isEmpty {
                Text("Yan panel").font(.callout.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 6)
            } else {
                // Sığıyorsa + düğmesi son sekmenin yanında durur; sığmıyorsa şerit kayar.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 2) { ForEach(chips) { chipView($0) } }
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 2) { ForEach(chips) { chipView($0).id($0.id) } }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .onChange(of: chips.first { context.isActive($0, in: project) }?.id, initial: true) { _, id in
                            if let id { proxy.scrollTo(id) }
                        }
                    }
                }
                .layoutPriority(1)
            }
            SideAddMenu(context: context, project: project)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                if let active = chips.first(where: { context.isActive($0, in: project) }) {
                    SideIconButton("macwindow.on.rectangle", String(localized: "Bu sekmeyi yeni pencereye taşı"), .detachSideTab) { context.detach(active, in: project) }
                }
                SideIconButton(isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                               isExpanded ? String(localized: "Yan paneli eski genişliğine döndür") : String(localized: "Yan paneli genişlet"), .expandSidePanel) { store.toggleSideExpanded() }
                SideIconButton("sidebar.right", String(localized: "Yan paneli küçült"), .toggleSidePanel) { store.setSideShrunk(true, for: project.id) }
            }
            .fixedSize()
        }
        .padding(.horizontal, 10)
        .frame(height: SideLayout.headerHeight)
        .modifier(DeviceMarks(hub: context.devices, platforms: Set(chips.compactMap(\.tab.platform))))
    }

    private func chipView(_ chip: SideChip) -> some View {
        let isActive = context.isActive(chip, in: project)
        let title = context.title(of: chip, in: project)
        return HStack(spacing: 6) {
            Button { context.select(chip, in: project) } label: {
                HStack(spacing: 6) {
                    SideChipIcon(context: context, chip: chip, project: project)
                    Text(title).lineLimit(1).truncationMode(.middle).frame(maxWidth: 150, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isActive ? .isSelected : [])
            Button { context.close(chip, in: project) } label: {
                Glyph("close", 11).frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .opacity(isActive || hovered == chip.id ? 1 : 0)
            .help(context.device(of: chip)?.isRunning == true ? "Sekmeyi kapatır; cihaz açık kalır" : "Sekmeyi kapat")
            .accessibilityLabel("\(title) sekmesini kapat")
        }
        .font(.callout)
        .fontWeight(isActive ? .medium : .regular)
        .foregroundStyle(isActive ? .primary : .secondary)
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .frame(height: 30)
        .background(isActive ? Surface.raised : Color.primary.opacity(hovered == chip.id ? 0.07 : 0), in: .rect(cornerRadius: 7))
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? chip.id : (hovered == chip.id ? nil : hovered) }
        .help(context.help(of: chip, in: project))
        .contextMenu {
            if let id = chip.tab.sessionID { Button("Yeniden adlandır…") { context.store.sessionRenaming = id } }
            Button("Yeni pencereye taşı") { context.detach(chip, in: project) }
            if let id = chip.tab.sessionID { Button("Ana alana al") { store.returnToMain(id) } }
            Divider()
            if let device = context.device(of: chip), device.isRunning {
                Button("Cihazı kapat") { DeviceStop.ask([device], hub: context.devices, store: store, projectID: project.id) }
            }
            Button("Sekmeyi kapat") { context.close(chip, in: project) }
        }
    }
}

/// Sekmenin simgesi: çalışan cihazda yeşil, oturumda durum noktası taşır.
private struct SideChipIcon: View {
    let context: SideContext
    let chip: SideChip
    let project: Project
    var size: CGFloat = 15

    var body: some View {
        switch chip.tab {
        case .session(let id):
            let kind = project.sessions.first { $0.id == id }?.kind ?? .shell
            HStack(spacing: 4) {
                Glyph(kind.glyph, size)
                StatusIcon(status: context.store.status(of: id))
            }
        case .device:
            Glyph("phone", size).overlay(alignment: .topTrailing) {
                if context.device(of: chip)?.isRunning == true {
                    Circle().fill(Surface.done).frame(width: 6, height: 6).offset(x: 2, y: -1).accessibilityLabel("Cihaz açık")
                }
            }
        case let tab: Glyph(tab.glyph, size)
        }
    }
}

/// Şeritteki cihaz sekmelerinin adını ve açık işaretini güncel tutar. Cihaz Kokpit dışında da açılıp kapanabilir.
private struct DeviceMarks: ViewModifier {
    let hub: DeviceHub
    let platforms: Set<DevicePlatform>

    func body(content: Content) -> some View {
        content.task(id: platforms) {
            while !Task.isCancelled, !platforms.isEmpty {
                if NSApp.isActive || platforms.contains(where: { !hub.isChecked.contains($0) }) {
                    for platform in platforms { await hub.refreshIfStale(platform) }
                }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }
}

private struct SideIconButton: View {
    let symbol: String
    let title: String
    let shortcut: ShortcutAction
    let action: () -> Void
    @State private var isHovered = false

    init(_ symbol: String, _ title: String, _ shortcut: ShortcutAction, action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.shortcut = shortcut
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .frame(width: 30, height: 28)
                .background(.primary.opacity(isHovered ? 0.08 : 0), in: .rect(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .onHover { isHovered = $0 }
        .help(Shortcuts.shared.titled(title, shortcut))
        .accessibilityLabel(title)
    }
}

private struct SideAddMenu: View {
    let context: SideContext
    let project: Project

    var body: some View {
        Menu {
            ForEach(SideTab.choices, id: \.self) { tab in
                Button { context.open(tab, in: project) } label: { Label { Text(tab.title) } icon: { Image("kp-\(tab.glyph)") } }
            }
            Button { context.store.addSideTerminal(to: project.id) } label: { Label { Text("Terminal") } icon: { Image("kp-terminal") } }
            let main = context.store.mainSessions(of: project)
            if main.count > 1 {
                Section("Açık oturumu yana al") {
                    ForEach(main) { session in
                        Button(context.store.title(for: session)) { context.store.moveToSide(session.id) }
                    }
                }
            }
        } label: {
            Glyph("add", 15).frame(width: 26, height: 28).contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(Surface.accent)
        .help("Yan panelde yeni sekme aç")
        .accessibilityLabel("Yan panelde yeni sekme aç")
    }
}

/// Boş panel: yanda ne açılacağı seçilir.
private struct SideChooser: View {
    let context: SideContext
    let project: Project

    var body: some View {
        ViewThatFits(in: .vertical) {
            list
            ScrollView { list }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Yanda ne açılsın?").font(.title3.weight(.semibold)).padding(.leading, 10)
            VStack(spacing: 2) {
                ForEach(SideTab.choices.prefix(5), id: \.self) { row($0) }
                SideChoice(glyph: "terminal", title: String(localized: "Terminal"), summary: String(localized: "Claude'un yanında ikinci bir komut satırı"), shortcut: nil) {
                    context.store.addSideTerminal(to: project.id)
                }
                ForEach(SideTab.choices.dropFirst(5), id: \.self) { row($0) }
            }
        }
        .frame(maxWidth: 400, alignment: .leading)
        .padding(20)
    }

    private func row(_ tab: SideTab) -> some View {
        SideChoice(glyph: tab.glyph, title: tab.title, summary: tab.summary, shortcut: tab.shortcut) { context.open(tab, in: project) }
    }
}

private struct SideChoice: View {
    let glyph: String
    let title: String
    let summary: String
    let shortcut: String?
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Glyph(glyph, 18).foregroundStyle(Surface.accent).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(.medium)
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let shortcut { Text(shortcut).font(.caption.monospaced()).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.primary.opacity(isHovered ? 0.07 : 0), in: .rect(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// Küçültülmüş panel: yalnızca sekme simgeleri.
private struct SideRail: View {
    let context: SideContext
    let project: Project

    var body: some View {
        VStack(spacing: 4) {
            SideIconButton("sidebar.right", String(localized: "Yan paneli aç"), .toggleSidePanel) { context.store.setSideShrunk(false, for: project.id) }
                .frame(height: SideLayout.headerHeight)
            ForEach(context.chips(of: project)) { chip in
                let title = context.help(of: chip, in: project)
                Button { context.select(chip, in: project) } label: {
                    SideChipIcon(context: context, chip: chip, project: project, size: 17).frame(width: 34, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(title)
                .accessibilityLabel(title)
            }
            SideAddMenu(context: context, project: project)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Surface.panel)
        .modifier(DeviceMarks(hub: context.devices, platforms: Set(context.chips(of: project).compactMap(\.tab.platform))))
    }
}

/// Sekmenin içeriği; hem panelde hem ayrı pencerede kullanılır.
struct SideContent: View {
    let context: SideContext
    let project: Project
    let tab: SideTab
    /// Ayrı penceredeki tarayıcı sayfası; panelde `nil`.
    let page: UUID?
    let isExpanded: Bool

    private var store: WorkspaceStore { context.store }
    private var session: Session? { project.sessions.first { $0.id == project.selectedSessionID } }
    private var directory: String { session.map { store.directory(of: $0, in: project) } ?? project.path }

    var body: some View {
        switch tab {
        case .changes:
            if let shown = store.commitFiles[project.id] {
                CommitFilePane(store: store, project: project, shown: shown)
            } else {
                ChangesTab(store: store, turns: context.turns, project: project, session: session, isExpanded: isExpanded) { path, line in
                    context.files.open(path, line: line, in: project, store: store)
                }
            }
        case .files: FilesPane(store: store, model: context.files.model(for: project, store: store), project: project, directory: directory)
        case .browser: browser
        case .device(let platform, let id): DevicePane(store: store, hub: context.devices, platform: platform, deviceID: id, project: project, directory: directory)
        case .design: DesignPane(store: store, directory: directory)
        case .session: Color.clear
        }
    }

    @ViewBuilder private var browser: some View {
        let account = store.account(for: project).id
        if let tabs = context.browsers.existing(for: project.id), tabs.account.id == account,
           let shown = page.flatMap({ id in tabs.tabs.first { $0.id == id } }) ?? tabs.panelPage {
            BrowserPane(store: store, tabs: tabs, page: shown)
        } else {
            // Sayfalar çizim sırasında değil, görünüm belirince kurulur. Hepsi ayrı penceredeyse yeni bir sayfa açılır.
            Color.clear.task(id: account) {
                let tabs = context.browsers.tabs(for: project, store: store)
                if tabs.docked.isEmpty { tabs.newTab() }
            }
        }
    }
}

/// Genişletilmiş panelde oturum görünmediği için Claude'un durumu ve kısa yanıt alanı altta durur.
private struct SideReplyBar: View {
    let store: WorkspaceStore
    @State private var draft = ""

    var body: some View {
        if let session = store.activeSession, session.kind == .claude {
            let status = store.status(of: session.id)
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 10) {
                    StatusIcon(status: status)
                    Text(Self.label(status, title: store.title(for: session))).font(.callout).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 280, alignment: .leading).fixedSize()
                    TextField("Claude'a yaz", text: $draft, prompt: Text("Claude'a yaz"))
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Surface.terminal, in: .rect(cornerRadius: 8))
                        .onSubmit(send)
                    Button(action: send) { Glyph("send", 16).frame(width: 30, height: 30).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .foregroundStyle(canSend ? Surface.accent : .secondary)
                        .disabled(!canSend)
                        .accessibilityLabel("Gönder")
                }
                .padding(.horizontal, 14)
                .frame(height: 50)
            }
        }
    }

    private var canSend: Bool {
        guard let session = store.activeSession else { return false }
        return store.canPrompt(session.id) && !store.isAsking(session.id) && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard let session = store.activeSession, store.sendPrompt(draft, to: session.id) else { return }
        draft = ""
    }

    static func label(_ status: SessionStatus, title: String) -> String {
        switch status {
        case .idle: title
        case .working: String(localized: "\(title) · çalışıyor")
        case .waiting: String(localized: "\(title) · yanıtını bekliyor")
        case .done: String(localized: "\(title) · bitti")
        }
    }
}

// MARK: Ayrı pencere

/// Yan panelden ayrılmış bir sekmenin penceresi. Kapatılınca sekme panele döner.
struct SideWindowView: View {
    let context: SideContext
    let window: WorkspaceStore.SideWindow
    @State private var floats = false

    private var store: WorkspaceStore { context.store }

    var body: some View {
        if let project = store.projects.first(where: { $0.id == window.projectID }), store.sideWindows.contains(window) {
            let page = window.page.flatMap { id in context.browsers.existing(for: project.id)?.tabs.first { $0.id == id } }
            let title = context.title(of: page.map { .page($0) } ?? .tab(window.tab), in: project)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.headline).lineLimit(1)
                        Text(project.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Toggle("Üstte tut", isOn: $floats).toggleStyle(.button).help("Pencere öteki uygulamaların da üstünde kalır")
                    Button("Yan panele al") { context.dock(window) }
                }
                .controlSize(.regular)
                .padding(.leading, 84)
                .padding(.trailing, 12)
                .frame(height: SideLayout.headerHeight)
                Divider()
                content(project).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Surface.panel)
            .ignoresSafeArea(.container, edges: .top)
            .navigationTitle(title)
            .background(WindowLevel(floats: floats))
            .onDisappear { context.dock(window) }
        }
    }

    @ViewBuilder private func content(_ project: Project) -> some View {
        if let id = window.tab.sessionID {
            if let session = project.sessions.first(where: { $0.id == id }) {
                ZStack {
                    TerminalGuest(sessionID: id).padding(.horizontal, 12).padding(.vertical, 6).background(Surface.terminal)
                    if store.view(of: session) == .chat { ConversationPane(store: store, session: session, isFocused: true) }
                    if let exit = store.exits[id] {
                        ExitOverlay(exit: exit, restart: { store.restart(id) }, close: { store.closeSession(id) })
                    }
                }
            }
        } else {
            SideContent(context: context, project: project, tab: window.tab, page: window.page, isExpanded: true)
        }
    }
}

/// Pencerenin öteki pencerelerin üstünde kalıp kalmayacağı.
private struct WindowLevel: NSViewRepresentable {
    let floats: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let floats = floats
        DispatchQueue.main.async { view.window?.level = floats ? .floating : .normal }
    }
}
