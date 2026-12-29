import Foundation

/// Bağlantı sorununun ekranda yazılışı: ne oldu ve ne yapılabilir.
extension ConnectionProblem {
    var title: String {
        switch self {
        case .kokpitClosed: String(localized: "Mac açık ama Kokpit telefonu kabul etmiyor")
        case .macOffline: String(localized: "Mac şu an ağda görünmüyor")
        case .noRoute: String(localized: "Mac'e ulaşılamıyor")
        case .noAnswer: String(localized: "Mac yanıt vermiyor")
        case .tailnetDown: String(localized: "Uygulamadaki Tailscale yanıt vermiyor")
        case .keyMismatch: String(localized: "Mac bu eşleştirmeyi tanımıyor")
        case .dropped: String(localized: "Bağlantı koptu")
        }
    }

    var advice: String {
        switch self {
        case .kokpitClosed: String(localized: "Mac'te Kokpit'in açık olduğuna, Kokpit › Ayarlar › Uzaktan erişim'de de erişimin açık ve durumun “Bağlantı bekleniyor” olduğuna bak.")
        case .macOffline: String(localized: "Mac uyuyor, kapalı ya da internetsiz olabilir. Uyandır ve Mac'te Tailscale'in bağlı olduğuna bak.")
        case .noRoute: String(localized: "Bu telefonda Tailscale'in bağlı olduğuna ve telefonun internete çıkabildiğine bak.")
        case .noAnswer: String(localized: "Mac uyuyor ya da ağ yavaş olabilir. Mac'i uyandır ve iki cihazda da Tailscale'in bağlı olduğuna bak.")
        case .tailnetDown: String(localized: "Kendiliğinden yeniden başlatılır. Sorun sürerse uygulamayı kapatıp yeniden aç.")
        case .keyMismatch: String(localized: "Mac'te eşleştirme sıfırlanmış olabilir. Eşleştirmeyi kaldırıp yeniden eşleş.")
        case .dropped: String(localized: "Mac uykuya geçmiş ya da ağ değişmiş olabilir.")
        }
    }

    var symbol: String {
        switch self {
        case .kokpitClosed: "macbook.slash"
        case .macOffline, .noAnswer: "moon.zzz"
        case .noRoute, .tailnetDown, .dropped: "wifi.exclamationmark"
        case .keyMismatch: "lock.slash"
        }
    }
}
