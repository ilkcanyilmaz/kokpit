import Intents
import UIKit

/// Paylaşım menüsünün öneri satırı: AirDrop'taki kişiler gibi, açık Claude sekmeleri doğrudan hedef olarak çıkar.
/// Her sekme bir "konuşma" olarak bildirilir; seçilince paylaşım eklentisi o sekmeye gönderir. iOS satırı kullanıma
/// göre sıralar: sekmeye görsel paylaşıldıkça ya da istem gönderildikçe yeniden bildirilir ve öne gelir.
@MainActor
enum ShareSuggestions {
    static func donate(host: String, macName: String, project: String, title: String, session: UUID) {
        let id = ShareBox.conversationID(host: host, session: session)
        let name = INSpeakableString(spokenPhrase: title.isEmpty ? project : "\(project) · \(title)")
        let intent = INSendMessageIntent(recipients: nil, outgoingMessageType: .outgoingMessageText, content: nil,
                                         speakableGroupName: name, conversationIdentifier: id, serviceName: macName,
                                         sender: nil, attachments: nil)
        if let image { intent.setImage(image, forParameterNamed: \.speakableGroupName) }
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .outgoing
        interaction.groupIdentifier = id
        interaction.donate(completion: nil)
    }

    static func remove(_ ids: Set<String>) {
        for id in ids { INInteraction.delete(with: id, completion: nil) }
    }

    /// Önerinin yuvarlak resmi: koyu zemin üzerinde terminal simgesi.
    private static let image: INImage? = {
        let size = CGSize(width: 180, height: 180)
        let symbol = UIImage(systemName: "apple.terminal.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 82, weight: .semibold))?
            .withTintColor(UIColor(red: 0.37, green: 0.85, blue: 0.78, alpha: 1), renderingMode: .alwaysOriginal)
        let rendered = UIGraphicsImageRenderer(size: size).image { _ in
            UIColor(red: 0.11, green: 0.15, blue: 0.20, alpha: 1).setFill()
            UIBezierPath(rect: CGRect(origin: .zero, size: size)).fill()
            if let symbol {
                let box = symbol.size
                symbol.draw(in: CGRect(x: (size.width - box.width) / 2, y: (size.height - box.height) / 2, width: box.width, height: box.height))
            }
        }
        return rendered.pngData().map { INImage(imageData: $0) }
    }()
}
