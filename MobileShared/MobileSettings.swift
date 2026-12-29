import Foundation

/// Uygulama ile paylaşım eklentisinin ortak ayarları (App Group); grup yoksa yalnızca uygulamanın ayarlarında durur.
enum MobileSettings {
    static let tailnetNameKey = "connectsByTailnetName"

    private static var defaults: UserDefaults {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "KokpitAppGroup") as? String, !group.isEmpty,
              let shared = UserDefaults(suiteName: group) else { return .standard }
        return shared
    }

    /// Mac'e önce Tailscale adıyla bağlanılsın mı. iOS'ta Tailscale'in "VPN On Demand" ayarı açıksa VPN, ada bağlanınca
    /// kendiliğinden açılır; IP adresine bağlanınca açılmaz. Varsayılan kapalı: Tailscale'de o ayar açık değilse ad
    /// çözülemez ve her bağlantı IP'ye düşmeden önce biraz bekler.
    static var connectsByTailnetName: Bool {
        get { defaults.bool(forKey: tailnetNameKey) }
        set { defaults.set(newValue, forKey: tailnetNameKey) }
    }
}
