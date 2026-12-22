import Foundation
import Observation
import Sparkle

/// İmzalı sürümün güncelleme ayarları: `SUFeedURL` ve Sparkle'ın açık EdDSA anahtarı `SUPublicEDKey`.
/// Kaynaktan derlemede ikisi de boştur; o zaman güncelleme denetimi hiç başlamaz.
struct UpdateConfiguration: Equatable {
    let feed: URL
    let publicKey: String

    init?(info: [String: Any]) {
        let raw = (info["SUFeedURL"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        let key = (info["SUPublicEDKey"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        // Yalnızca HTTPS kaynağı ve 32 baytlık Ed25519 anahtarı kabul edilir.
        guard let feed = URL(string: raw), feed.scheme == "https", feed.host() != nil,
              Data(base64Encoded: key)?.count == 32 else { return nil }
        self.feed = feed
        self.publicKey = key
    }
}

/// Sparkle'ın standart güncelleyicisi. Otomatik denetime ilk açılışlardan birinde Sparkle kullanıcıya sorar.
@MainActor @Observable
final class Updater {
    /// Bu derleme güncellenebilir mi (Developer ID ile imzalı sürüm).
    let isAvailable: Bool
    private(set) var canCheck = false
    @ObservationIgnored private let controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observation: NSKeyValueObservation?

    init(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        guard UpdateConfiguration(info: info) != nil else {
            controller = nil
            isAvailable = false
            return
        }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        isAvailable = true
        // Sparkle bu özelliği ana iş parçacığında değiştirir.
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            MainActor.assumeIsolated { self?.canCheck = updater.canCheckForUpdates }
        }
    }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    /// Sparkle bu tercihi kendi saklar; ayarlar penceresi her açılışta yeniden okur.
    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }
}
