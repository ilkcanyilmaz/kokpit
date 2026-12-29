import AppKit
import SwiftUI

/// Çerçevesiz, üzerine gelince dolgusu beliren yuvarlak düğme.
struct ChromeButton: View {
    let symbol: String
    let label: String
    var tint: Color?
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(tint ?? .primary)
                .opacity(isEnabled ? 1 : 0.3)
                .frame(width: 30, height: 28)
                .background(.primary.opacity(isHovered && isEnabled ? 0.1 : 0), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

extension View {
    /// Araç çubuğundaki grupların ortak zemini: ince çizgili yüzey.
    func browserControlSurface() -> some View {
        background(Surface.raised, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Surface.line).allowsHitTesting(false))
    }
}

/// Adres alanı: boştayken sitenin adı ortada durur, tıklayınca adresin tamamı düzenlenir.
struct BrowserAddressField: View {
    @Bindable var controller: BrowserController
    let isEditing: FocusState<Bool>.Binding
    let isCompact: Bool
    let onSubmit: () -> Void

    var body: some View {
        TextField("Adres", text: $controller.addressText, prompt: Text(isEditing.wrappedValue ? "localhost:3000" : ""))
            .textFieldStyle(.plain)
            .foregroundStyle(isEditing.wrappedValue ? AnyShapeStyle(.primary) : AnyShapeStyle(.clear))
            .focused(isEditing)
            .onSubmit(onSubmit)
            .onExitCommand {
                controller.addressText = controller.currentURL ?? ""
                isEditing.wrappedValue = false
            }
            .overlay {
                if !isEditing.wrappedValue {
                    Text(controller.addressText.isEmpty ? String(localized: "Adres yaz") : BrowserController.shortAddress(controller.addressText))
                        .foregroundStyle(controller.addressText.isEmpty ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .overlay(alignment: .trailing) { claudeBadge }
            .browserControlSurface()
            .contentShape(Capsule())
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Surface.accent, lineWidth: isEditing.wrappedValue ? 1.5 : 0).allowsHitTesting(false))
            .onTapGesture { isEditing.wrappedValue = true }
            .help(controller.currentURL ?? String(localized: "Adres"))
            .onChange(of: isEditing.wrappedValue) { _, editing in
                // Alan düzenleyicisi bir sonraki turda kurulur; adresin tamamı seçili gelir.
                if editing { Task { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) } }
            }
    }

    private var claudeBadge: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let last = controller.lastClaudeUse, context.date.timeIntervalSince(last) < 4 {
                Label("Claude kullanıyor", systemImage: "sparkle")
                    .labelStyle(BadgeStyle(isCompact: isCompact))
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.tint.opacity(0.25), in: Capsule())
                    .padding(.trailing, 5)
            }
        }
    }
}

/// Dar panelde yalnızca simge kalır.
struct BadgeStyle: LabelStyle {
    let isCompact: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            if !isCompact { configuration.title }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Chrome kuruluysa ve bu hesaba henüz bir şey aktarılmadıysa görünen öneri. Kapatılınca bir daha çıkmaz.
struct BrowserImportBanner: View {
    let account: Account
    @AppStorage("hidesBrowserImportBanner") private var isHidden = false
    @AppStorage("settingsTab") private var settingsTab = SettingsTab.general.rawValue
    @AppStorage("browserImportAccount") private var importAccount = ""
    @Environment(\.openSettings) private var openSettings
    @State private var icon: NSImage?

    var body: some View {
        // Boş `Group` ekrana gelmiş sayılmaz ve `onAppear` hiç çağrılmaz.
        VStack(spacing: 0) {
            if let icon, !isHidden {
                HStack(spacing: 10) {
                    Image(nsImage: icon).resizable().frame(width: 28, height: 28).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Verileri Chrome'dan içe aktar").font(.callout.weight(.medium))
                        Text("Seçtiğin sitelerin çerezlerini yerleşik tarayıcıya aktar").font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 8)
                    Button {
                        settingsTab = SettingsTab.browser.rawValue
                        importAccount = account.id.uuidString
                        openSettings()
                    } label: {
                        Text("İçe aktar").font(.callout).padding(.horizontal, 12).frame(height: 28).browserControlSurface().contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    ChromeButton(symbol: "xmark", label: String(localized: "Bu öneriyi bir daha gösterme")) { isHidden = true }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                Divider()
            }
        }
        .onAppear(perform: refresh)
        // Ayarlar penceresinde aktarma yapılıp geri dönüldüğünde bant kalkar.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in refresh() }
    }

    private func refresh() {
        let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome")
        guard let chrome, CookieStore.importedSites(for: account).isEmpty else { return icon = nil }
        if icon == nil { icon = NSWorkspace.shared.icon(forFile: chrome.path(percentEncoded: false)) }
    }
}

enum SettingsTab: String, CaseIterable {
    case general, side, accounts, prompts, browser, phone, shortcuts, extensions

    /// Ayarlar penceresi sekme görselini 32 pt'ye gerer; küçük görsel bulanıklaşır. Bu yüzden ortak 18 pt simgeler yerine
    /// 32 pt tuvalli kopyaları kullanılır. Yan panel, kısayollar ve eklentiler sistem simgesiyle gösterilir.
    var image: String {
        switch self {
        case .general: "kp-tab-settings"
        case .side: "sidebar.right"
        case .accounts: "kp-tab-accounts"
        case .prompts: "kp-tab-prompts"
        case .browser: "kp-tab-browser"
        case .phone: "kp-tab-phone"
        case .shortcuts: "keyboard"
        case .extensions: "puzzlepiece.extension"
        }
    }

    var usesSystemSymbol: Bool { self == .side || self == .shortcuts || self == .extensions }
}

/// İnen ve inmiş dosyalar; satır, kullanıcı kapatana kadar durur.
struct BrowserDownloadsBar: View {
    let downloads: BrowserDownloads

    var body: some View {
        ForEach(downloads.items.suffix(3).reversed()) { item in
            Divider()
            HStack(spacing: 8) {
                row(item)
                Spacer(minLength: 0)
                switch item.state {
                case .running:
                    Button("Vazgeç") { downloads.remove(item) }
                case .finished(let file):
                    Button("Finder'da göster") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    closeButton(item)
                case .failed:
                    closeButton(item)
                }
            }
            .font(.caption)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder private func row(_ item: BrowserDownload) -> some View {
        switch item.state {
        case .running:
            Image(systemName: "arrow.down.circle").foregroundStyle(.secondary).accessibilityHidden(true)
            if item.name.isEmpty { Text("İndiriliyor…") } else { name(item) }
            if let progress = item.progress {
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    HStack(spacing: 8) {
                        if progress.totalUnitCount > 0 {
                            ProgressView(value: min(max(progress.fractionCompleted, 0), 1)).frame(maxWidth: 160)
                        } else {
                            ProgressView().controlSize(.mini)
                        }
                        Text(progress.completedUnitCount, format: .byteCount(style: .file)).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                    }
                }
            }
        case .finished:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
            name(item)
            Text("İndirilenler klasörüne kaydedildi").foregroundStyle(.secondary).lineLimit(1)
        case .failed(let message):
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).accessibilityHidden(true)
            if !item.name.isEmpty { name(item) }
            Text("İndirilemedi: \(message)").foregroundStyle(.red).lineLimit(3).help(message)
        }
    }

    private func name(_ item: BrowserDownload) -> some View {
        Text(item.name).lineLimit(1).truncationMode(.middle).help(item.name)
    }

    private func closeButton(_ item: BrowserDownload) -> some View {
        Button { downloads.remove(item) } label: { Image(systemName: "xmark") }
            .buttonStyle(.plain)
            .help("Listeden kaldır")
            .accessibilityLabel("Listeden kaldır")
    }
}
