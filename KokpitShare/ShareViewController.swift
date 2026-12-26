import SwiftUI
import UIKit

/// Paylaşım menüsündeki Kokpit: paylaşılan görüntüleri seçilen Mac'teki sekmenin istem satırına ekler, terminale
/// sürükleyip bırakmış gibi. İstem gönderilmez.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareModel(context: extensionContext)
        let host = UIHostingController(rootView: ShareView(model: model)
            .tint(Surface.accent)
            .environment(\.locale, AppLanguage.locale))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        Task { await model.load() }
    }
}

struct ShareView: View {
    let model: ShareModel

    var body: some View {
        NavigationStack {
            content
                .scrollContentBackground(.hidden).background(Surface.panel)
                .navigationTitle(model.items.count > 1 ? "\(model.items.count) görseli gönder" : "Kokpit'e gönder")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        if case .finished = model.state {
                            Button("Tamam") { model.close() }
                        } else {
                            Button("Vazgeç") { model.cancel() }
                        }
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading, .sending:
            ProgressView(model.state == .sending ? "Gönderiliyor…" : "Hazırlanıyor…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .finished(let message, let isSuccess):
            ContentUnavailableView {
                Label(message, systemImage: isSuccess ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(isSuccess ? Surface.done : Surface.waiting)
            }
        case .choosing:
            if model.macs.isEmpty {
                ContentUnavailableView("Eşleşmiş Mac yok", systemImage: "desktopcomputer",
                                       description: Text("Kokpit uygulamasını açıp bir Mac ile eşleştir."))
            } else {
                List {
                    ForEach(model.macs) { mac in
                        Section {
                            target(mac, session: nil, title: String(localized: "Mac'te seçili sekme"), subtitle: nil, image: "scope")
                            ForEach(mac.targets.sorted { $0.isClaude && !$1.isClaude }) { item in
                                target(mac, session: item.session, title: item.title, subtitle: item.project,
                                       image: item.isClaude ? "sparkles" : "terminal")
                            }
                        } header: {
                            Label(mac.name, systemImage: "desktopcomputer").textCase(nil)
                        } footer: {
                            if mac.id == model.macs.last?.id {
                                Text("Görsel, sekmenin istem satırına dosya yolu olarak eklenir; istem gönderilmez. Mac'e ulaşılamazsa sıraya girer ve Kokpit uygulaması açılınca gönderilir.")
                            }
                        }
                        .listRowBackground(Surface.raised)
                    }
                }
            }
        }
    }

    private func target(_ mac: ShareBox.Mac, session: UUID?, title: String, subtitle: String?, image: String) -> some View {
        Button {
            Task { await model.send(to: mac.host, session: session) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: image).frame(width: 24).foregroundStyle(Surface.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.primary).lineLimit(2)
                    if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(Surface.muted) }
                }
            }
            .frame(minHeight: 44)
        }
    }
}
