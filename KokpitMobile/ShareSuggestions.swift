import Intents

/// Paylaşım menüsünün öneri satırı: AirDrop'taki kişiler gibi, açık Claude sekmeleri doğrudan hedef olarak çıkar.
/// Her sekme bir "konuşma" olarak bildirilir; seçilince paylaşım eklentisi o sekmeye gönderir.
enum ShareSuggestions {
    static func donate(host: String, macName: String, project: String, session: RemoteSession) {
        let id = ShareBox.conversationID(host: host, session: session.id)
        let intent = INSendMessageIntent(recipients: nil, outgoingMessageType: .outgoingMessageText, content: nil,
                                         speakableGroupName: INSpeakableString(spokenPhrase: "\(project) · \(session.title)"),
                                         conversationIdentifier: id, serviceName: macName, sender: nil, attachments: nil)
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .outgoing
        interaction.groupIdentifier = id
        interaction.donate(completion: nil)
    }

    static func remove(_ ids: Set<String>) {
        for id in ids { INInteraction.delete(with: id, completion: nil) }
    }
}
