import AppKit
import SwiftUI

struct AccountsSettingsView: View {
    let store: WorkspaceStore

    private enum Source: Hashable {
        case newDirectory
        case existingDirectory
    }

    @AppStorage(LiveLimits.preference) private var liveUsageEnabled = false
    @State private var removal: Account?
    @State private var clearingBrowserData = false
    @State private var removalError = ""
    @State private var newName = ""
    @State private var source = Source.newDirectory
    @State private var shareSettings = false
    @State private var existingPath: String?
    @State private var tint = Account.Tint.teal
    @State private var errorMessage: String?

    private let home = FileManager.default.homeDirectoryForCurrentUser

    var body: some View {
        Form {
            Section("Limitler") {
                Toggle("Canlı limit sorgusu", isOn: $liveUsageEnabled)
                Text("Açıkken Kokpit her hesap için yaklaşık 5 dakikada bir Claude Code’un /usage ekranını arka planda açar. Claude Code kullanım bilgilerini internetten alır. Kapalıyken yalnızca son yerel ölçüm okunur.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            ForEach(store.accounts) { account in
                Section {
                    TextField("Ad", text: Binding { account.name } set: { store.updateAccount(account.id, name: $0) })
                    Picker("Renk", selection: Binding { account.tint } set: { store.updateAccount(account.id, tint: $0) }) {
                        AccountColorChoices()
                    }
                    LabeledContent("Klasör") {
                        Text(account.configDir ?? String(localized: "~/.claude (Claude Code varsayılanı)"))
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                    }
                    LabeledContent("Klasör kuralı") {
                        VStack(alignment: .trailing, spacing: 6) {
                            ForEach(account.folders ?? [], id: \.self) { folder in
                                HStack(spacing: 6) {
                                    Text(displayPath(folder))
                                        .font(.callout.monospaced())
                                        .textSelection(.enabled)
                                    Button { store.removeFolder(folder, from: account.id) } label: {
                                        Image(systemName: "minus.circle")
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Bu klasör kuralını kaldır")
                                    .accessibilityLabel("\(displayPath(folder)) kuralını kaldır")
                                }
                            }
                            Button("Klasör ekle…") { pickRuleFolder(for: account.id) }
                                .help("Hesabı elle seçilmemiş projeler bu klasörün altındaysa bu hesapla açılır")
                        }
                    }
                    LabeledContent("Giriş") {
                        if let identity = AccountIdentity.read(configDir: account.configDir, home: home), let email = identity.email {
                            Text([email, identity.organization].compactMap(\.self).joined(separator: " · "))
                        } else {
                            VStack(alignment: .trailing, spacing: 6) {
                                Text("Giriş yapılmamış")
                                    .foregroundStyle(.secondary)
                                Button("Giriş yap…") { login(account.id) }
                                    .help("Bu hesapla bir Claude sekmesi açar; Claude Code giriş ekranını gösterir")
                            }
                        }
                    }
                    if store.accounts.count > 1 {
                        Toggle("Hesap değiştirme önerilerine katılsın", isOn: Binding { account.joinsSwitching } set: {
                            store.updateAccount(account.id, joinsSwitching: $0)
                        })
                        .help("Kapalıyken bu hesabın sekmelerinde geçiş önerisi çıkmaz ve bu hesap başka sekmelere hedef olarak önerilmez. İş ve kişisel konuşmaları ayrı tutmak için kapat.")
                    }
                    if !account.isDefault {
                        let inUse = store.sessionCount(using: account.id)
                        Button("Listeden kaldır…", role: .destructive) { removal = account }
                            .disabled(inUse > 0 || clearingBrowserData)
                        Text(inUse > 0
                            ? "Bu hesapla açık \(inUse) sekme var; önce onları kapat."
                            : "Yalnızca listeden çıkar. Klasör ve içindeki giriş bilgisi yerinde kalır.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Label(account.name, image: "kp-account")
                        .foregroundStyle(account.tint.color)
                }
            }

            Section {
                Text("Hesabı elle seçilmemiş bir proje, kural klasörlerinden birinin altındaysa o hesapla açılır. Birden çok kural uyarsa en derindeki klasör kazanır; örneğin ana klasör (~) bir hesaba, ~/Projects/is başka bir hesaba bağlanabilir. Araç çubuğundaki hesap menüsünden yapılan seçim kuralın önüne geçer.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Klasör kuralları")
            }

            Section("Hesap ekle") {
                TextField("Ad", text: $newName, prompt: Text("İş"))
                Picker("Renk", selection: $tint) {
                    AccountColorChoices()
                }
                Picker("Klasör", selection: $source) {
                    Text("Yeni klasör oluştur").tag(Source.newDirectory)
                    Text("Var olan klasörü kullan").tag(Source.existingDirectory)
                }
                switch source {
                case .newDirectory:
                    Toggle("Ayarları, skill'leri ve eklentileri ana hesapla paylaş", isOn: $shareSettings)
                    let slug = AccountProvisioner.slug(newName)
                    Text("Yeni klasör ~/.claude-\(slug.isEmpty ? String(localized: "ad") : slug)")
                        .font(.caption).foregroundStyle(.secondary)
                    if shareSettings {
                        let items = AccountProvisioner.availableItems(home: home)
                        if items.isEmpty {
                            Text("Ana hesapta paylaşılabilecek dosya veya klasör bulunamadı.")
                        } else {
                            Text(items.joined(separator: ", ")).font(.caption.monospaced()).textSelection(.enabled)
                            Text("Bu öğeler ~/.claude içindeki asıllarına bağlanır. Bir hesaptaki değişiklik diğerini de etkiler. Ayar dosyaları gizli bilgiler ve çalıştırılacak komutlar içerebilir.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                case .existingDirectory:
                    LabeledContent("Seçilen") {
                        Text(existingPath ?? String(localized: "Seçilmedi")).font(.callout.monospaced())
                    }
                    Button("Klasör seç…", action: pickDirectory)
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
                Button("Hesabı ekle", action: add)
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || (source == .existingDirectory && existingPath == nil))
            }
        }
        .confirmationDialog("Hesabı listeden kaldır", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), presenting: removal) { account in
            Button("Yalnızca listeden kaldır", role: .destructive) {
                if !store.removeAccount(account.id) { removalError = String(localized: "Hesap listeden kaldırılamadı.") }
            }
            Button("Tarayıcı verilerini temizle ve kaldır", role: .destructive) {
                clearingBrowserData = true
                Task {
                    defer { clearingBrowserData = false }
                    guard store.sessionCount(using: account.id) == 0,
                          await CookieStore.clearBrowserData(for: account) else {
                        removalError = String(localized: "Tarayıcı verileri temizlenemedi. Hesap listede duruyor.")
                        return
                    }
                    if !store.removeAccount(account.id) {
                        removalError = String(localized: "Tarayıcı verileri temizlendi. Hesabı kaldırmak için açık sekmelerini kapat.")
                    }
                }
            }
        } message: { _ in
            Text("Tarayıcı temizliği bu hesabın Kokpit’teki site verilerini ve oturumlarını siler. Claude hesap klasörü ve kaynak tarayıcı korunur.")
        }
        .alert("Hesap kaldırma", isPresented: Binding(
            get: { !removalError.isEmpty }, set: { if !$0 { removalError = "" } }
        )) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(removalError)
        }
        .formStyle(.grouped)
        .frame(width: 604, height: 620)
    }

    private func displayPath(_ path: String) -> String {
        let homePath = home.path(percentEncoded: false).trimmingSuffix("/")
        if path == homePath { return "~" }
        return path.hasPrefix(homePath + "/") ? "~" + path.dropFirst(homePath.count) : path
    }

    private func pickRuleFolder(for accountID: Account.ID) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = home
        panel.prompt = String(localized: "Kural ekle")
        if panel.runModal() == .OK, let url = panel.url {
            store.addFolder(url.standardizedFileURL.path(percentEncoded: false), to: accountID)
        }
    }

    private func pickDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.directoryURL = home
        panel.prompt = String(localized: "Seç")
        if panel.runModal() == .OK, let url = panel.url {
            existingPath = url.standardizedFileURL.path(percentEncoded: false).trimmingSuffix("/")
        }
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        errorMessage = nil
        let path: String
        switch source {
        case .existingDirectory:
            guard let existingPath else { return }
            path = existingPath
        case .newDirectory:
            do throws(AccountProvisioner.Failure) {
                path = try AccountProvisioner.createDirectory(named: name, home: home, shareSettings: shareSettings)
            } catch {
                switch error {
                case .invalidName:
                    errorMessage = String(localized: "Addan klasör adı üretilemedi. Harf ya da rakam içeren bir ad yaz.")
                case .alreadyExists(let existing):
                    errorMessage = String(localized: "\(existing) zaten var. \"Var olan klasörü kullan\" ile ekleyebilirsin.")
                case .io(let reason):
                    errorMessage = String(localized: "Klasör oluşturulamadı: \(reason)")
                }
                return
            }
        }
        let id = store.addAccount(name: name, configDir: path, tint: tint)
        shareSettings = false
        newName = ""
        existingPath = nil
        // Girişi olmayan yeni hesap için giriş sekmesi hemen açılır; var olan klasörde giriş varsa gerek yoktur.
        if AccountIdentity.read(configDir: path, home: home)?.email == nil { login(id) }
    }

    private func login(_ id: Account.ID) {
        guard store.startLogin(for: id) != nil else {
            errorMessage = String(localized: "Giriş sekmesi açılamadı: önce ana pencereden bir proje ekle, sonra bu hesabın yanındaki \"Giriş yap\" düğmesine bas.")
            return
        }
        errorMessage = nil
        // Sekme ana pencerede açılır; Ayarlar'ın arkasında kalmasın diye öne getirilir.
        NSApp.windows.first { $0.identifier?.rawValue.contains("main") == true }?.makeKeyAndOrderFront(nil)
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        count > suffix.count && hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}

private struct AccountColorChoices: View {
    var body: some View {
        ForEach(Account.Tint.allCases, id: \.self) { tint in
            Label {
                Text(tint.label)
            } icon: {
                Image(systemName: "circle.fill").foregroundStyle(tint.color)
            }
            .tag(tint)
        }
    }
}
