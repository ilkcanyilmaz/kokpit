import Foundation

/// Arayüzün dili. Metinlerin kaynağı Türkçedir; İngilizceleri her uygulamanın `Localizable.xcstrings` dosyasındadır.
/// Sistem dili ikisi de değilse sistem uygulamanın geliştirme dilini, yani İngilizceyi açar.
enum AppLanguage: String, CaseIterable, Sendable {
    /// `system` yalnızca Mac'teki dil seçicisinin seçeneğidir.
    case system, turkish = "tr", english = "en"

    /// Uygulamanın bu açılışta kullandığı dil ("tr" ya da "en"). Açıkken değişmez: sistemin kendi menüleri ve
    /// pencereleri de dili yalnızca açılışta seçer.
    static let current = Bundle.main.preferredLocalizations.first ?? "en"

    /// Tarih, sayı ve büyük/küçük harf biçimleri. Sistemin bölgesi (saat düzeni, ondalık ayırıcı) İngilizcede korunur.
    static let locale = locale(language: current, region: Locale.current.region)

    static func locale(language: String, region: Locale.Region?) -> Locale {
        guard language != "tr" else { return Locale(identifier: "tr") }
        var components = Locale.Components(identifier: language)
        components.region = region
        return Locale(components: components)
    }
}
