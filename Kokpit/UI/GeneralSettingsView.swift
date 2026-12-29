import SwiftUI

struct GeneralSettingsView: View {
    @Bindable var store: WorkspaceStore
    let updater: Updater
    @State private var deletionFailed = false
    @State private var checksForUpdates = false
    @State private var language = AppLanguage.chosen

    var body: some View {
        Form {
            Section {
                Picker("Tema", selection: $store.preferences.appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Menü çubuğunda simge göster", isOn: $store.preferences.showsMenuBarIcon)
            } header: {
                Text(String(localized: "settings.appearance", defaultValue: "Görünüm"))
            } footer: {
                Text("Claude Code temasını ayrıca /theme komutuyla değiştirebilirsin.")
            }
            Section {
                Picker("Dil", selection: $language) {
                    ForEach(AppLanguage.allCases, id: \.self) { Text(verbatim: $0.label).tag($0) }
                }
                .onChange(of: language) { language.save() }
                if language.resolved() != AppLanguage.current {
                    LabeledContent("Yeni dil, Kokpit yeniden başlayınca geçerli olur.") {
                        Button("Kokpit'i yeniden başlat") { Relaunch.request() }
                    }
                }
            } footer: {
                Text("Sistem dili Türkçe değilse Kokpit İngilizce açılır. Terminaldeki programların ve Claude'un dili değişmez.")
            }
            Section {
                Stepper(value: $store.preferences.fontSize, in: 9...28, step: 1) {
                    LabeledContent("Yazı boyutu", value: "\(Int(store.preferences.fontSize)) pt")
                }
                HStack(spacing: 8) {
                    Text("❯").foregroundStyle(Surface.accent)
                    Text("git status").foregroundStyle(.primary)
                    Text("--short").foregroundStyle(.secondary)
                    Spacer()
                }
                .font(.system(size: store.preferences.fontSize, design: .monospaced))
                .padding(10)
                .background(Surface.terminal, in: .rect(cornerRadius: 7))
                .accessibilityLabel("Terminal yazı tipi önizlemesi")
                Picker("Dosya yollarını aç", selection: $store.preferences.opensFilesInPanel) {
                    Text("Dosyalar panelinde").tag(true)
                    Text("Dış editörde").tag(false)
                }
                .help("Terminalde bir dosya yoluna ⌘ basılıyken tıklayınca açılacağı yer. ⌥⌘ ile tıklamak her zaman dış editörde açar.")
                Picker("Dış editör", selection: $store.preferences.editor) {
                    ForEach(Editor.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .help("Dosyalar panelindeki \"Dış editörde aç\" ve ⌥⌘ ile tıklanan yollar bu editörde, biliniyorsa satırında açılır")
                Toggle("Terminal sekmelerinin çıktısını sakla", isOn: Binding { store.preferences.keepScrollback } set: { isOn in
                    store.preferences.keepScrollback = isOn
                    if !isOn { deletionFailed = !Scrollback.removeAll() }
                })
                if deletionFailed {
                    Text("Önceki terminal kayıtları silinemedi.").foregroundStyle(Surface.waiting)
                    Button("Silmeyi yeniden dene") { deletionFailed = !Scrollback.removeAll() }
                }
                Picker("Option tuşu", selection: $store.preferences.optionKey) {
                    ForEach(OptionKey.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .help("Karakter yazarken Option klavye düzeninin karakterini yazar (Türkçe Q'da Option+Q @, Option+3 #). Oklarda, Return'de ve Backspace'te Option yine Meta'dır. Kabuğun Option+B/F'si ya da Claude Code'un Option+P'si gibi harfli kısayollar için bir Option tuşunu Meta yap.")
                Toggle("Terminali ekran kartıyla çiz", isOn: $store.preferences.metalRenderer)
                    .help("Claude çalışırken terminal sürekli yenilenir. Ekran kartıyla (Metal) çizim işlemci kullanımını azaltır; yazı görünümü az da olsa değişebilir.")
            } header: {
                Text("Terminal")
            } footer: {
                Text("Son \(Scrollback.maxLines) satır, ekranda görünen parolalar dahil, bu Mac’te saklanır. Yeniden açılışta yalnızca çıktı geri gelir. Kapatınca kayıtlar silinir.")
            }
            Section {
                Picker("Varsayılan görünüm", selection: $store.preferences.claudeView) {
                    ForEach(SessionViewMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Tur bazında dosya değişikliklerini kaydet", isOn: $store.preferences.recordsClaudeTurns)
                    .help("Geri alma için dosya içerikleri projenin yerel Git nesne deposunda saklanabilir.")
                Toggle("Sonraki istemi öner", isOn: $store.preferences.promptSuggestions)
            } header: {
                Text("Claude sekmeleri")
            } footer: {
                Text("Sekme kendi görünümünü hatırlar. İstem önerileri yeni oturumlarda ikinci turdan itibaren görünür ve ek kullanım harcar. Giriş boşken Return öneriyi gönderir.")
            }
            Section {
                Toggle("Bir oturum izin ya da yanıt beklediğinde", isOn: $store.preferences.notifyWhenWaiting)
                Toggle("Bir oturum turunu bitirdiğinde", isOn: $store.preferences.notifyWhenDone)
            } header: {
                Text("Bildirimler")
            } footer: {
                Text("Yalnızca arka plandaki sekmeler için bildirim gönderilir. İzinleri Sistem Ayarları › Bildirimler › Kokpit’ten yönetebilirsin.")
            }
            Section {
                Toggle("Limit dolarken başka hesapla devam etmeyi öner", isOn: $store.preferences.suggestSwitch)
                Stepper(value: $store.preferences.switchThreshold, in: 50...100, step: 5) {
                    LabeledContent("Öneri eşiği", value: String(localized: "%\(store.preferences.switchThreshold) dolunca"))
                }
                .disabled(!store.preferences.suggestSwitch)
                Toggle("Geçince projenin yeni sekmeleri de o hesapla açılsın", isOn: $store.preferences.switchMovesProject)
                    .disabled(!store.preferences.suggestSwitch)
            } header: {
                Text("Limit uyarıları")
            } footer: {
                Text("Eşik aşılınca uygun bir hesap önerilir. Geçişi onaylarsan konuşma seçtiğin hesaba kopyalanır.")
            }
            Section {
                Toggle("Limit sıfırlanınca otomatik devam et", isOn: $store.preferences.resumeAfterLimit)
            } footer: {
                Text("Kokpit açıkken limit nedeniyle duran sekmelere “Kaldığın yerden devam et.” istemini gönderir. Bu işlem hesabının kullanımından düşer.")
            }
            if updater.isAvailable {
                Section {
                    Toggle("Güncellemeleri otomatik denetle", isOn: $checksForUpdates)
                        .onChange(of: checksForUpdates) { _, isOn in updater.automaticallyChecks = isOn }
                    Button("Şimdi denetle") { updater.checkForUpdates() }
                        .disabled(!updater.canCheck)
                } header: {
                    Text("Güncellemeler")
                } footer: {
                    Text("Kokpit günde bir kez GitHub’daki sürüm listesine bakar; yalnızca uygulamanın sürümü gönderilir. Yeni sürüm imzası doğrulandıktan sonra kurulur.")
                }
                .onAppear { checksForUpdates = updater.automaticallyChecks }
            }
            Section {
                Toggle("Hesap değişince açık Claude sekmelerini yeniden başlat", isOn: $store.preferences.switchRestartsSessions)
                Toggle("Yeniden başlatmadan önce sor", isOn: $store.preferences.confirmSwitchRestart)
                    .disabled(!store.preferences.switchRestartsSessions)
                Picker("Sormadan geçerken konuşma", selection: $store.preferences.switchStartsFresh) {
                    Text("Taşınsın").tag(false)
                    Text("Yeni konuşma başlasın").tag(true)
                }
                .disabled(!store.preferences.switchRestartsSessions || store.preferences.confirmSwitchRestart)
            } header: {
                Text("Hesap değiştirme")
            } footer: {
                Text("Hesap değişikliğini sen başlatırsın. Çalışan sekmeler tur bitince yeniden başlar. Konuşmayı taşımak onay gerektirebilir. Yeni konuşma önceki bağlamı içermez.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 604, height: 620)
    }
}
