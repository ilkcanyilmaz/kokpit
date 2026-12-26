import SwiftUI
import WebKit

struct BrowserPane: View {
    let store: WorkspaceStore
    let tabs: BrowserTabs
    let page: BrowserController
    @State private var isAddressInvalid = false
    @State private var width = 600.0
    @AppStorage("settingsTab") private var settingsTab = SettingsTab.general.rawValue
    @AppStorage("browserImportAccount") private var importAccount = ""
    @Environment(\.openSettings) private var openSettings
    @FocusState private var isEditingAddress: Bool

    private var canSend: Bool { store.activeSession?.kind == .claude }
    private var isCompact: Bool { width < 520 }

    /// Sayfadan bir şeyi etkin Claude sekmesine yazan menü.
    private var askMenu: some View {
        let controller = page
        return Menu {
            Button("Öğe seç ve gönder", systemImage: "cursorarrow.rays") {
                controller.pickElement { element in store.requestInput(element.prompt(address: controller.addressText)) }
            }
            Button("Ekran görüntüsünü gönder", systemImage: "camera") {
                Task {
                    let directory = RuntimeDirectory.make(beside: WorkspaceStore.defaultFileURL).appending(path: "shots")
                    if let path = await controller.saveScreenshot(to: directory) {
                        store.requestInput(String(localized: "Tarayıcının ekran görüntüsü (\(controller.addressText)): \(path) "))
                    } else {
                        store.errorMessage = String(localized: "Ekran görüntüsü alınamadı. Sayfa açıkken yeniden dene.")
                    }
                }
            }
            Button("Konsol kayıtlarını gönder", systemImage: "exclamationmark.triangle") {
                store.requestInput(String(localized: "Tarayıcı konsolundaki kayıtlar (\(controller.addressText)):\n") + controller.console.suffix(20).joined(separator: "\n"))
            }
            .disabled(controller.console.isEmpty)
        } label: {
            Label("Claude'a sor", systemImage: "cursorarrow.rays")
                .labelStyle(BadgeStyle(isCompact: isCompact))
                .font(.callout)
                .padding(.horizontal, 11)
                .frame(height: 32)
                .browserControlSurface()
                .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!canSend)
        .help(canSend ? "Seçtiğini etkin sekmeye yazar; göndermek için Return'e sen basarsın" : "Önce bir Claude sekmesi seç")
    }

    private var moreMenu: some View {
        let controller = page
        return Menu {
            Button("Adresi kopyala", systemImage: "link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(controller.currentURL ?? "", forType: .string)
            }
            .disabled(controller.currentURL == nil)
            Button("Varsayılan tarayıcıda aç", systemImage: "safari") {
                if let url = controller.currentURL.flatMap(URL.init(string:)) { NSWorkspace.shared.open(url) }
            }
            .disabled(controller.currentURL == nil)
            Divider()
            Picker("Sayfa boyutu", selection: Binding { tabs.viewport == .panel } set: { isPanel in
                tabs.viewport = isPanel ? .panel : .desktop
                store.preferences.browserFitsPanel = isPanel
            }) {
                Text("Masaüstü (panele sığdır)").tag(false)
                Text("Panel genişliğinde").tag(true)
            }
            Divider()
            Button("Çerezleri içe aktar…", systemImage: "square.and.arrow.down") {
                settingsTab = SettingsTab.browser.rawValue
                importAccount = tabs.account.id.uuidString
                openSettings()
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).frame(width: 32, height: 32).browserControlSurface().contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Diğer")
        .accessibilityLabel("Diğer")
    }

    var body: some View {
        @Bindable var controller = page
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    ChromeButton(symbol: "arrow.left", label: String(localized: "Önceki sayfa")) { controller.webView.goBack() }
                        .disabled(!controller.canGoBack)
                    ChromeButton(symbol: "arrow.right", label: String(localized: "Sonraki sayfa")) { controller.webView.goForward() }
                        .disabled(!controller.canGoForward)
                    Divider().frame(height: 16).padding(.horizontal, 3)
                    ChromeButton(symbol: controller.isLoading ? "xmark" : "arrow.clockwise", label: controller.isLoading ? String(localized: "Yüklemeyi durdur") : String(localized: "Sayfayı yenile")) {
                        if controller.isLoading { controller.webView.stopLoading() } else { controller.reload() }
                    }
                }
                .padding(.horizontal, 2)
                .frame(height: 32)
                .browserControlSurface()
                askMenu
                BrowserAddressField(controller: controller, isEditing: $isEditingAddress, isCompact: isCompact) {
                    isAddressInvalid = !controller.open(controller.addressText)
                    if !isAddressInvalid { isEditingAddress = false }
                }
                ChromeButton(symbol: tabs.allowsClaude ? "hand.raised" : "hand.raised.slash.fill",
                             label: tabs.allowsClaude ? String(localized: "Kontrolü al: Claude'un bu tarayıcıyı kullanmasını durdurur") : String(localized: "Claude'a geri ver: Claude bu tarayıcıyı yeniden kullanabilir"),
                             tint: tabs.allowsClaude ? nil : .orange) { tabs.allowsClaude.toggle() }
                    .frame(height: 32)
                    .browserControlSurface()
                moreMenu
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            Divider()
            BrowserImportBanner(account: tabs.account)
            if isAddressInvalid {
                Text("Bu adres açılamıyor. http ya da https ile başlayan bir adres yaz; örnek: localhost:3000")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
            if let error = controller.loadError {
                HStack(spacing: 8) {
                    Text("Sayfa açılamadı: \(error.message)").foregroundStyle(.red).lineLimit(2)
                    Spacer()
                    Button("Yeniden dene") { controller.reload() }
                }
                .font(.caption)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            if controller.isPicking {
                HStack(spacing: 8) {
                    Image(systemName: "cursorarrow.rays").accessibilityHidden(true)
                    Text("Sayfada bir öğeye tıkla; seçici ve HTML'i etkin sekmeye yazılır.")
                    Spacer()
                    Button("Vazgeç") { controller.cancelPicking() }
                }
                .font(.caption)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            WebViewHost(stage: controller.stage)
                .id(controller.id)
                .overlay {
                    if controller.currentURL == nil, !controller.isLoading, controller.loadError == nil {
                        VStack(spacing: 10) {
                            Glyph("browser", 32).foregroundStyle(Surface.accent)
                            Text("Yeni sekme").font(.headline)
                            Text("Yerel sunucunu veya bir web sayfasını aç.")
                                .foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button("Adres yaz") { isEditingAddress = true }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Surface.terminal)
                    }
                }
            BrowserDownloadsBar(downloads: tabs.downloads)
            if let last = controller.console.last {
                Divider()
                HStack(spacing: 8) {
                    Text("Konsol").foregroundStyle(.secondary)
                    Text("\(controller.console.count) kayıt").monospacedDigit()
                    Text(last).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button("Claude'a gönder") {
                        store.requestInput(String(localized: "Tarayıcı konsolundaki kayıtlar (\(controller.addressText)):\n") + controller.console.suffix(20).joined(separator: "\n"))
                    }
                    .disabled(!canSend)
                    .help("Kayıtları etkin sekmeye yazar; göndermek için Return'e sen basarsın")
                    Button("Temizle") { controller.clearConsole() }
                }
                .font(.caption)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        }
        .background(Surface.panel)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        .onChange(of: page.id) { isAddressInvalid = false }
        .onChange(of: isEditingAddress) { tabs.tabs.forEach { $0.isEditingAddress = isEditingAddress } }
    }
}

private struct WebViewHost: NSViewRepresentable {
    let stage: BrowserStage

    func makeNSView(context: Context) -> BrowserHostView { BrowserHostView(stage: stage) }
    func updateNSView(_ view: BrowserHostView, context: Context) {}
}
