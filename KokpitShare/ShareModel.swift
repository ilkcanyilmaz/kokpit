import Intents
import Observation
import UIKit
import UniformTypeIdentifiers

/// Paylaşım eklentisinin durumu: paylaşılan görüntüleri okur, hedefi (Mac ve sekme) seçtirir ve gönderir.
@MainActor
@Observable
final class ShareModel {
    enum State: Equatable {
        case loading
        case choosing
        case sending
        case finished(String, isSuccess: Bool)
    }

    struct Item: Sendable {
        var data: Data
        var name: String
        var type: UTType?
    }

    private(set) var state = State.loading
    private(set) var macs: [ShareBox.Mac] = []
    private(set) var items: [Item] = []
    @ObservationIgnored private weak var context: NSExtensionContext?
    @ObservationIgnored private var pairings: [RemotePairing] = []

    init(context: NSExtensionContext?) {
        self.context = context
    }

    func load() async {
        pairings = PairingStore.loadAll()
        let hosts = Set(pairings.map(\.host))
        macs = ShareBox.loadMacs().filter { hosts.contains($0.host) }
        items = await loadItems()
        guard !items.isEmpty else {
            state = .finished(String(localized: "Paylaşılan görüntü okunamadı."), isSuccess: false)
            return
        }
        // Öneri satırından (bir sekmeden) gelindiyse sormadan o sekmeye gönderilir.
        if let intent = context?.intent as? INSendMessageIntent, let id = intent.conversationIdentifier,
           let target = ShareBox.target(conversationID: id), hosts.contains(target.host) {
            await send(to: target.host, session: target.session)
        } else {
            state = .choosing
        }
    }

    func send(to host: String, session: UUID?) async {
        guard let pairing = pairings.first(where: { $0.host == host }) else {
            state = .finished(String(localized: "Bu Mac artık eşleşmiş değil. Kokpit uygulamasından yeniden eşleştir."), isSuccess: false)
            return
        }
        state = .sending
        var sent = 0, queued = 0
        var rejection: String?
        for item in items {
            guard let prepared = ShareImage.prepare(item.data, name: item.name, type: item.type) else {
                rejection = String(localized: "Görüntü gönderilebilecek boyuta küçültülemedi.")
                continue
            }
            // Mac'e bir kez ulaşılamadıysa kalanlar beklemeden sıraya girer.
            let outcome: AttachmentSender.Outcome = queued > 0 ? .unreachable
                : await AttachmentSender.send(prepared.data, name: prepared.name, session: session, to: pairing, device: UIDevice.current.name,
                                              tailnetName: MobileSettings.connectsByTailnetName ? ShareBox.tailnetName(host: host) : nil)
            switch outcome {
            case .sent:
                sent += 1
            case .rejected(let reason):
                rejection = reason
            case .unreachable:
                if ShareBox.enqueue(prepared.data, name: prepared.name, host: host, session: session) {
                    queued += 1
                } else {
                    rejection = String(localized: "Mac'e ulaşılamadı ve görsel sıraya alınamadı.")
                }
            }
        }
        if let rejection {
            state = .finished(rejection, isSuccess: false)
        } else if queued > 0 {
            state = .finished(queued == 1
                              ? String(localized: "Mac'e şu an ulaşılamadı. Görsel sıraya alındı; Kokpit uygulamasını açınca gönderilecek.")
                              : String(localized: "Mac'e şu an ulaşılamadı. \(queued) görsel sıraya alındı; Kokpit uygulamasını açınca gönderilecek."),
                              isSuccess: true)
        } else {
            // Paylaşılan sekme öneri satırında öne gelsin diye iOS'a bildirilir.
            if let session, let mac = macs.first(where: { $0.host == host }), let target = mac.targets.first(where: { $0.session == session }), target.isClaude {
                ShareSuggestions.donate(host: host, macName: mac.name, project: target.project, title: target.title, session: session)
            }
            state = .finished(sent == 1 ? String(localized: "Görsel eklendi.") : String(localized: "\(sent) görsel eklendi."), isSuccess: true)
            try? await Task.sleep(for: .milliseconds(700))
            close()
        }
    }

    func close() {
        context?.completeRequest(returningItems: nil)
    }

    func cancel() {
        context?.cancelRequest(withError: CocoaError(.userCancelled))
    }

    // MARK: Paylaşılan görüntüler

    private func loadItems() async -> [Item] {
        let providers = (context?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        var items: [Item] = []
        for provider in providers {
            // Kaynak biçim (PNG, JPEG, HEIC…) olduğu gibi alınır; yoksa genel görüntü olarak istenir.
            let identifier = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true }
                ?? (provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) ? UTType.image.identifier : nil)
            guard let identifier else { continue }
            let data: Data? = await withCheckedContinuation { continuation in
                _ = provider.loadDataRepresentation(forTypeIdentifier: identifier) { data, _ in continuation.resume(returning: data) }
            }
            guard let data else { continue }
            let type = UTType(identifier)
            let name = provider.suggestedName.map { suggested in
                (suggested as NSString).pathExtension.isEmpty ? suggested + "." + (type?.preferredFilenameExtension ?? "png") : suggested
            } ?? ShareImage.defaultName(type: type)
            items.append(Item(data: data, name: name, type: type))
        }
        return items
    }
}
