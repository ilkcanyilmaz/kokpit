import Foundation
import Testing
@testable import Kokpit

/// Yardım metni elle yazılır; ayarlara yeni bir bölüm eklenince yardımda da geçtiğini bu testler denetler.
struct HelpTests {
    /// Ayarlar penceresindeki adı. `default` yok: yeni bölüm eklenince burası derlenmez, yardımı da güncellemek gerekir.
    private func title(of tab: SettingsTab) -> String {
        switch tab {
        case .general: String(localized: "Genel")
        case .side: String(localized: "Yan panel")
        case .accounts: String(localized: "Hesaplar")
        case .prompts: String(localized: "İstemler")
        case .browser: String(localized: "Tarayıcı")
        case .phone: String(localized: "Uzaktan erişim")
        case .shortcuts: String(localized: "Kısayollar")
        case .extensions: String(localized: "Eklentiler")
        }
    }

    @Test(arguments: SettingsTab.allCases)
    func ayarlarYardimiHerBolumuSayar(tab: SettingsTab) throws {
        let settings = try #require(HelpContent.topics.first { $0.id == "ayarlar" })
        #expect(settings.intro.contains(title(of: tab)))
    }

    @Test func eklentilerinKonusuVar() throws {
        let topic = try #require(HelpContent.topics.first { $0.id == "eklentiler" })
        #expect(topic.title == title(of: .extensions))
        #expect(topic.matches("extension.json"))
        #expect(Set(HelpContent.topics.map(\.id)).count == HelpContent.topics.count)
    }
}
