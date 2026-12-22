import SwiftUI

@main
struct KokpitMobileApp: App {
    @State private var fleet = MacFleet()
    @State private var requested: RemotePairing?
    @State private var pairingFailed = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if let client = fleet.selected {
                    SessionListView(fleet: fleet, client: client)
                } else {
                    PairingView(fleet: fleet)
                }
            }
            .tint(Surface.accent)
            .environment(\.locale, Locale(identifier: "tr"))
            .onOpenURL { url in
                guard let pairing = RemotePairing(link: url.absoluteString), !fleet.contains(pairing) else { return }
                requested = pairing
            }
            .alert("Bu Mac eklensin mi?", isPresented: Binding(
                get: { requested != nil },
                set: { if !$0 { requested = nil } }
            ), presenting: requested) { pairing in
                Button("Ekle") { pairingFailed = !fleet.pair(pairing) }
                Button("Vazgeç", role: .cancel) {}
            } message: { pairing in
                Text("Yalnızca kendi Mac’indeki Kokpit’ten aldığın bağlantıyı onayla. Adres \(pairing.host).")
            }
            .alert("Eşleştirme Anahtar Zinciri’ne kaydedilemedi.", isPresented: $pairingFailed) {
                Button("Tamam") {}
            }
            .task { fleet.restore() }
            .onChange(of: scenePhase) {
                // Arka plandan dönünce kopmuş bağlantılar yeniden kurulur, bekleyen paylaşımlar gönderilir.
                if scenePhase == .background { fleet.wentToBackground() }
                if scenePhase == .active { fleet.becameActive() }
            }
        }
    }
}
