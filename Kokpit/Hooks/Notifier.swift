import Foundation
import UserNotifications

/// Dikkat isteyen oturumlar için macOS bildirimi. İzin ilk bildirimde istenir.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onOpen: ((Session.ID) -> Void)?

    override init() {
        super.init()
        // Önceki açılıştan kalan bildirime tıklanınca da sekmesine gidilsin.
        UNUserNotificationCenter.current().delegate = self
    }

    func post(title: String, body: String, sessionID: Session.ID) {
        Task {
            let center = UNUserNotificationCenter.current()
            // İlk çağrıda sistem izin sorar; sonrakiler verilen yanıtı döner.
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.userInfo = ["session": sessionID.uuidString]
            try? await center.add(UNNotificationRequest(identifier: sessionID.uuidString, content: content, trigger: nil))
        }
    }

    /// Bir oturuma bağlı olmayan bildirim (eklentilerden gelenler gibi); tıklanınca yalnızca Kokpit öne gelir.
    func post(title: String, body: String, identifier: String) {
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
        }
    }

    func clear(_ sessionID: Session.ID) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [sessionID.uuidString])
    }

    /// Uygulama öndeyken macOS bildirimi göstermez. Buraya yalnızca ekranda olmayan sekmeler geldiği için gösterilir.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let raw = response.notification.request.content.userInfo["session"] as? String, let id = UUID(uuidString: raw) else { return }
        await MainActor.run { onOpen?(id) }
    }
}
