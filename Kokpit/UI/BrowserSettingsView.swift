import AppKit
import SwiftUI

/// Ayarlar › Tarayıcı: Chrome ya da Safari'deki çerezlerden kullanıcının seçtiği siteleri dahili tarayıcıya aktarır.
struct BrowserSettingsView: View {
    @Bindable var store: WorkspaceStore

    private enum Source: String, CaseIterable { case chrome = "Chrome", safari = "Safari" }

    @State private var source = Source.chrome
    @State private var profiles: [ChromeCookies.Profile] = []
    @State private var profileID: String?
    /// Tarayıcı panelinden gelindiyse o panelin hesabı seçili açılır.
    @AppStorage("browserImportAccount") private var accountID = ""
    @State private var sites: [CookieSite] = []
    @State private var chosen: Set<String> = []
    @State private var filter = ""
    @State private var isBusy = false
    @State private var failure: CookieImportError?
    @State private var notice: String?
    @State private var imported: Set<String> = []
    @State private var confirmsRemoval = false
    @State private var picksUploadFolder = false
    @State private var picksChromeFolder = false

    private var account: Account { store.accounts.first { $0.id.uuidString == accountID } ?? store.accounts[0] }
    private var profile: ChromeCookies.Profile? { profiles.first { $0.id == profileID } ?? profiles.first }
    private var visible: [CookieSite] {
        let query = filter.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? sites : sites.filter { $0.name.localizedStandardContains(query) }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Claude her sitede JavaScript çalıştırabilsin", isOn: $store.preferences.claudeRunsPageScripts)
            } header: {
                Text("Claude'un araçları")
            } footer: {
                Text("Kapalıyken Claude yalnızca yerel sunucu sayfalarında (localhost) betik çalıştırır. Açarsan oturum açtığın sitelerde senin adına istek gönderebilir ve sayfanın sakladığı verileri okuyabilir. Tıklama ve yazma bu ayara bağlı değildir.")
            }
            Section {
                ForEach(store.preferences.uploadFolders, id: \.self) { folder in
                    HStack {
                        Text((folder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Kaldır") { store.preferences.uploadFolders.removeAll { $0 == folder } }
                            .accessibilityLabel("\(folder) klasörünü kaldır")
                    }
                }
                Button("Klasör ekle…") { picksUploadFolder = true }
                    .fileImporter(isPresented: $picksUploadFolder, allowedContentTypes: [.folder]) { result in
                        guard case .success(let url) = result else { return }
                        let path = url.standardizedFileURL.path(percentEncoded: false)
                        if !store.preferences.uploadFolders.contains(path) { store.preferences.uploadFolders.append(path) }
                    }
            } header: {
                Text("Dosya yükleme klasörleri")
            } footer: {
                Text("Claude proje klasöründeki ve buraya eklediğin klasörlerdeki dosyaları açık sayfaya sormadan yükleyebilir. Başka bir klasördeki dosya için her seferinde sana sorar. Gizli dosya ve klasörler her zaman reddedilir.")
            }
            Section {
                Picker("Tarayıcı", selection: $source) {
                    ForEach(Source.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                if source == .chrome, profiles.count > 1 {
                    Picker("Chrome profili", selection: Binding { profile?.id } set: { profileID = $0 }) {
                        ForEach(profiles) { Text($0.name).tag(String?.some($0.id)) }
                    }
                }
                if store.accounts.count > 1 {
                    Picker("Aktarılacak hesap", selection: Binding { account.id } set: { accountID = $0.uuidString }) {
                        ForEach(store.accounts) { Text($0.name).tag($0.id) }
                    }
                    .help("Her hesabın çerezleri ayrı tutulur; bu hesabı kullanan projelerin tarayıcısına yazılır")
                }
                Button(sites.isEmpty ? "Siteleri listele" : "Listeyi yenile") { Task { await list() } }
                    .disabled(isBusy)
            } header: {
                Text("Çerezleri içe aktar")
            } footer: {
                Text("Aktardığın sitelerin çoğunda giriş yapmış olarak açılırsın; şifreler aktarılmaz. Aynı hesaptaki Claude sekmeleri proje tarayıcısından bu sitelere senin adınla erişebilir. Banka ve e-posta gibi siteleri dışarıda bırakmanı öneririz.")
            }
            if let failure {
                Section {
                    Text(failure.message).foregroundStyle(failure == .needsChromeAccess ? AnyShapeStyle(.primary) : AnyShapeStyle(.red)).textSelection(.enabled)
                    if failure == .needsChromeAccess {
                        // Klasörü açma penceresinde kullanıcı seçince macOS bu uygulamaya okuma izni verir.
                        Button("Chrome klasörünü seç…") { picksChromeFolder = true }
                            .fileImporter(isPresented: $picksChromeFolder, allowedContentTypes: [.folder]) { result in
                                if case .success = result { Task { await list() } }
                            }
                            .fileDialogDefaultDirectory(ChromeCookies.root)
                            .fileDialogMessage("Chrome klasörü hazır geldi; başka bir şey seçmeden İzin ver düğmesine bas.")
                            .fileDialogConfirmationLabel("İzin ver")
                    }
                    if failure == .needsFullDiskAccess, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        Button("Tam Disk Erişimi ayarını aç") { NSWorkspace.shared.open(url) }
                    }
                }
            }
            if !sites.isEmpty {
                Section {
                    TextField("Ara", text: $filter, prompt: Text("github.com"))
                    Toggle(sources: visible.map { site in binding(site.name) }, isOn: \.self) {
                        Text(filter.trimmingCharacters(in: .whitespaces).isEmpty ? "Tümünü seç" : "Bulunanların tümünü seç").fontWeight(.medium)
                    }
                    .toggleStyle(.checkbox)
                    .disabled(visible.isEmpty)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(visible) { site in
                                Toggle(isOn: binding(site.name)) {
                                    HStack {
                                        Text(site.name).lineLimit(1).truncationMode(.middle)
                                        Spacer()
                                        Text("\(site.count) çerez · \(size(site.bytes))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                }
                                .toggleStyle(.checkbox)
                            }
                            if visible.isEmpty { Text("Eşleşen site yok.").foregroundStyle(.secondary) }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(height: 190)
                    HStack {
                        Button(chosen.isEmpty ? "Site seç" : "\(chosen.count) siteyi aktar · \(size(chosenBytes))") { Task { await load() } }
                            .buttonStyle(.borderedProminent)
                            .disabled(chosen.isEmpty || isBusy)
                        if isBusy { ProgressView().controlSize(.small) }
                    }
                } header: {
                    let total = size(sites.reduce(0) { $0 + $1.bytes })
                    Text(source == .chrome ? "Chrome'da \(sites.count) site · toplam \(total)" : "Safari'de \(sites.count) site · toplam \(total)")
                } footer: {
                    if source == .chrome {
                        Text("Boyut, çerezin adı ve değerinin toplamıdır. Chrome değerleri şifreli tuttuğu için listede tahminidir (≈); aktarmadan önce çözülmez.\n\nAktarırken macOS, \"Chrome Safe Storage\" anahtarı için izin ve Mac parolanı sorar. **İzin Ver** yeterlidir; **Her Zaman İzin Ver**'i seçmene gerek yok.")
                    } else {
                        Text("Boyut, çerezin adı ve değerinin toplamıdır.")
                    }
                }
            }
            if let notice { Section { Text(notice).textSelection(.enabled) } }
            if !imported.isEmpty {
                Section {
                    LabeledContent("\(account.name): \(imported.count) site aktarıldı") {
                        Button("Aktarılanları sil…", role: .destructive) { confirmsRemoval = true }.disabled(isBusy)
                    }
                    .help(imported.sorted().joined(separator: "\n"))
                }
            }
        }
        .disabled(isBusy)
        .formStyle(.grouped)
        .frame(width: 604, height: 620)
        .task {
            // Erişim yoksa burada uyarılmaz; kullanıcı siteleri listelemek isteyince ne yapacağı söylenir.
            profiles = await Task.detached { (try? ChromeCookies.profiles()) ?? [] }.value
        }
        // Yalnızca kullanıcının seçimi izlenir: profiller listeyle birlikte gelince liste silinmesin.
        .onChange(of: "\(source)|\(profileID ?? "")") { clear() }
        .onChange(of: account.id, initial: true) {
            confirmsRemoval = false
            chosen = []
            imported = CookieStore.importedSites(for: account)
            notice = nil
        }
        .confirmationDialog("Aktarılan çerezler silinsin mi?", isPresented: $confirmsRemoval) {
            Button("Sil", role: .destructive) {
                let target = account
                Task { await remove(target) }
            }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            let legacy = CookieStore.legacySites(for: account).sorted()
            let warning = legacy.isEmpty ? "" : String(localized: "\nEski sürümde aktarılan şu sitelerin tüm çerezleri silinecek: ") + legacy.joined(separator: ", ")
            Text("\(account.name) hesabında aktarılan çerezler silinecek. Bazı sitelerden çıkış yapabilirsin. Chrome ve Safari etkilenmez.\(warning)")
        }
    }

    private var chosenBytes: Int { sites.reduce(0) { chosen.contains($1.name) ? $0 + $1.bytes : $0 } }

    /// Chrome'da değerler şifreli okunduğu için boyut tahminidir.
    private func size(_ bytes: Int) -> String {
        (source == .chrome ? "≈" : "") + Int64(bytes).formatted(.byteCount(style: .file))
    }

    private func binding(_ name: String) -> Binding<Bool> {
        Binding { chosen.contains(name) } set: { isOn in
            if isOn { chosen.insert(name) } else { chosen.remove(name) }
        }
    }

    private func clear() {
        sites = []
        chosen = []
        filter = ""
        failure = nil
        notice = nil
    }

    private var temporary: URL { RuntimeDirectory.make(beside: WorkspaceStore.defaultFileURL) }

    private func list() async {
        let source = source, profileID = profileID, temporary = temporary
        isBusy = true
        defer { isBusy = false }
        let result = await Task.detached { () -> Result<(profiles: [ChromeCookies.Profile]?, sites: [CookieSite]), CookieImportError> in
            do throws(CookieImportError) {
                switch source {
                case .chrome:
                    // Her seferinde yeniden okunur: ayarlar açıldıktan sonra verilen izin ya da eklenen profil de görülür.
                    let profiles = try ChromeCookies.profiles()
                    guard let profile = profiles.first(where: { $0.id == profileID }) ?? profiles.first else { throw .notFound("Chrome") }
                    return .success((profiles, try ChromeCookies.sites(in: profile.database, temporary: temporary)))
                case .safari: return .success((nil, CookieSite.group(try SafariCookies.read().map { ($0.host, $0.size) })))
                }
            } catch { return .failure(error) }
        }.value
        guard source == self.source, profileID == self.profileID else { return }
        notice = nil
        switch result {
        case .success((let profiles, let found)):
            if let profiles { self.profiles = profiles }
            failure = found.isEmpty ? .notFound(source.rawValue) : nil
            sites = found
            chosen.formIntersection(found.map(\.name))
        case .failure(let error):
            sites = []
            failure = error
        }
    }

    private func load() async {
        let source = source, profile = profile, temporary = temporary, chosen = chosen, account = account
        isBusy = true
        failure = nil
        notice = nil
        defer { isBusy = false }
        // Anahtar Zinciri penceresi yanıtlanana kadar bekler; arayüz donmasın diye arka planda okunur.
        let result = await Task.detached { () -> Result<[ImportedCookie], CookieImportError> in
            do throws(CookieImportError) {
                switch source {
                case .chrome:
                    guard let profile else { throw .notFound("Chrome") }
                    let key = ChromeCookies.key(from: try ChromeCookies.keychainPassword())
                    return .success(try ChromeCookies.cookies(of: chosen, in: profile.database, key: key, temporary: temporary))
                case .safari: return .success(try SafariCookies.read().filter { chosen.contains(CookieSite.name(of: $0.host)) })
                }
            } catch { return .failure(error) }
        }.value
        guard !Task.isCancelled, source == self.source, profile == self.profile, account.id == self.account.id else { return }
        switch result {
        case .success(let cookies):
            let written = await CookieStore.add(cookies, for: account)
            guard self.account.id == account.id else { return }
            self.chosen = []
            imported = CookieStore.importedSites(for: self.account)
            notice = written == 0
                ? String(localized: "Seçtiğin sitelerde aktarılabilecek geçerli çerez yok.")
                : String(localized: "\(written) çerez \(account.name) hesabına aktarıldı. Açık sayfaları yenile. Bazı siteler oturumu cihaza bağladığı için yine giriş isteyebilir.")
        case .failure(let error): failure = error
        }
    }

    private func remove(_ target: Account) async {
        guard target.id == account.id, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        await CookieStore.removeImported(for: target)
        guard target.id == account.id else { return }
        imported = CookieStore.importedSites(for: target)
        notice = imported.isEmpty ? String(localized: "Aktarılan çerezler silindi.") : String(localized: "Bazı çerezler silinemedi. Açık sayfaları kapatıp tekrar dene.")
    }
}
