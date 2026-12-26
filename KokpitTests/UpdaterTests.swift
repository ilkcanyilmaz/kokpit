import Foundation
import Testing
@testable import Kokpit

/// Kaynaktan derlenen uygulama güncelleme denetlememeli; yalnızca HTTPS kaynağı ve geçerli anahtarı olan sürüm denetler.
@MainActor
struct UpdaterTests {
    let feed = "https://github.com/ilkcanyilmaz/kokpit/releases/latest/download/appcast.xml"
    let key = Data(repeating: 7, count: 32).base64EncodedString()

    @Test func kaynaktanDerlemedeGuncellemeKapali() {
        #expect(UpdateConfiguration(info: [:]) == nil)
        #expect(UpdateConfiguration(info: ["SUFeedURL": "", "SUPublicEDKey": ""]) == nil)
        #expect(UpdateConfiguration(info: ["SUFeedURL": feed, "SUPublicEDKey": ""]) == nil)
        #expect(UpdateConfiguration(info: ["SUFeedURL": "", "SUPublicEDKey": key]) == nil)
        // Xcode değişkeni çözülmeden kalırsa da kapalı kalır.
        #expect(UpdateConfiguration(info: ["SUFeedURL": "$(KOKPIT_UPDATE_FEED)", "SUPublicEDKey": "$(KOKPIT_UPDATE_KEY)"]) == nil)
        #expect(!Updater(info: [:]).isAvailable)
    }

    @Test func guvensizKaynakVeBozukAnahtarReddedilir() {
        #expect(UpdateConfiguration(info: ["SUFeedURL": "http://example.com/appcast.xml", "SUPublicEDKey": key]) == nil)
        #expect(UpdateConfiguration(info: ["SUFeedURL": feed, "SUPublicEDKey": "kisa"]) == nil)
        #expect(UpdateConfiguration(info: ["SUFeedURL": feed, "SUPublicEDKey": Data(count: 16).base64EncodedString()]) == nil)
    }

    @Test func imzaliSurumAyarlariKabulEdilir() throws {
        let config = try #require(UpdateConfiguration(info: ["SUFeedURL": " \(feed) ", "SUPublicEDKey": key]))
        #expect(config.feed.absoluteString == feed)
        #expect(config.publicKey == key)
    }

    /// Sparkle'ın pencereleri Kokpit'in diliyle açılır: çerçeveler dilini ana paketten alır. Testler Türkçe çalışır.
    @Test func guncellemePencereleriTurkce() throws {
        #expect(Bundle.main.preferredLocalizations.first == "tr")
        let sparkle = try #require(Bundle(identifier: "org.sparkle-project.Sparkle"))
        #expect(sparkle.preferredLocalizations.first == "tr")
        #expect(sparkle.localizedString(forKey: "Cancel", value: nil, table: "Sparkle") == "Vazgeç")
        // İngilizcesi paketin temel dilidir; anahtarlar zaten İngilizce metinlerdir.
        #expect(sparkle.developmentLocalization == "en")
    }
}
