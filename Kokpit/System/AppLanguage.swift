import Foundation

/// Arayüzün dili. Metinlerin kaynağı Türkçedir; İngilizceleri `Localizable.xcstrings` içindedir. Sistem dili ikisi de
/// değilse macOS uygulamanın geliştirme dilini, yani İngilizceyi açar.
enum AppLanguage: String, CaseIterable, Sendable {
    case system, turkish = "tr", english = "en"

    /// macOS'in uygulamaya özel dil tercihi. Sistem Ayarları › Dil ve Bölge › Uygulamalar da aynı anahtarı yazar;
    /// oradaki seçim ile Ayarlar › Genel'deki seçici bu yüzden hep aynı şeyi gösterir.
    static let key = "AppleLanguages"

    /// Uygulamanın bu açılışta kullandığı dil ("tr" ya da "en"). Açıkken değişmez: AppKit menüleri ve Sparkle da
    /// dili yalnızca açılışta seçer.
    static let current = Bundle.main.preferredLocalizations.first ?? "en"

    /// Tarih, sayı ve büyük/küçük harf biçimleri. Sistemin bölgesi (saat düzeni, ondalık ayırıcı) İngilizcede korunur.
    static let locale = locale(language: current, region: Locale.current.region)

    static func locale(language: String, region: Locale.Region?) -> Locale {
        guard language != "tr" else { return Locale(identifier: "tr") }
        var components = Locale.Components(identifier: language)
        components.region = region
        return Locale(components: components)
    }

    /// Dil adları kendi dillerinde yazılır: yanlış dilde açılan uygulamada da bulunabilsin.
    var label: String {
        switch self {
        case .system: String(localized: "Sistemle aynı")
        case .turkish: "Türkçe"
        case .english: "English"
        }
    }

    /// Kullanıcının uygulama için seçtiği dil; seçim yoksa `.system`. Sistem genelindeki dil listesi seçim sayılmaz.
    static func chosen(in domain: [String: Any]?) -> AppLanguage {
        guard let first = (domain?[key] as? [String])?.first else { return .system }
        return Locale.Language(identifier: first).languageCode == .turkish ? .turkish : .english
    }

    static var chosen: AppLanguage {
        chosen(in: Bundle.main.bundleIdentifier.flatMap(UserDefaults.standard.persistentDomain))
    }

    /// Bu seçimle açılınca hangi dilin geleceği ("tr" ya da "en"). `systemLanguages`: sistem genelindeki dil listesi.
    func resolved(systemLanguages: [String] = Self.systemLanguages) -> String {
        guard self == .system else { return rawValue }
        // İlk sıradaki dil, listede eşleşen yoksa macOS'in de seçeceği geliştirme dilidir.
        return Bundle.preferredLocalizations(from: ["en", "tr"], forPreferences: systemLanguages).first ?? "en"
    }

    static var systemLanguages: [String] {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[key] as? [String] ?? []
    }

    /// Seçimi saklar; uygulama yeniden başlatılınca geçerli olur.
    func save(to defaults: UserDefaults = .standard) {
        if self == .system { defaults.removeObject(forKey: Self.key) } else { defaults.set([rawValue], forKey: Self.key) }
    }
}

extension String {
    /// Metnin, arayüzün dilinden bağımsız olarak istenen dildeki hali. Metnin `locale`ini değiştirmek yetmez: açık
    /// uygulamada paketin arayüz diliyle yüklenmiş tablosu kullanılır; bu yüzden dilin kendi klasöründen okunur.
    init(_ text: LocalizedStringResource, in language: AppLanguage) {
        let folder = Bundle.main.url(forResource: language.rawValue, withExtension: "lproj").flatMap(Bundle.init(url:))
        self.init(localized: text.defaultValue, bundle: folder, locale: Locale(identifier: language.rawValue))
    }

    /// Telefona giden metin. iPhone uygulaması yalnızca Türkçedir; Mac İngilizceyken de onun diliyle uyuşsun.
    static func forPhone(_ text: LocalizedStringResource) -> String { .init(text, in: .turkish) }
}
