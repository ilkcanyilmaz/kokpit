import SwiftUI

/// Kokpit'in içindeki Tailscale: açma/kapama, giriş ve durum.
struct TailnetView: View {
    let fleet: MacFleet
    @Environment(\.openURL) private var openURL
    @State private var confirmsForget = false
    @State private var connectsByName = MobileSettings.connectsByTailnetName

    private var tailnet: Tailnet { fleet.tailnet }

    static func summary(_ tailnet: Tailnet) -> String {
        guard tailnet.isEnabled else { return String(localized: "Tailscale uygulaması") }
        switch tailnet.state {
        case .off, .starting: return String(localized: "Başlatılıyor…")
        case .needsLogin: return String(localized: "Giriş gerekiyor")
        case .needsApproval: return String(localized: "Onay bekliyor")
        case .running: return String(localized: "Kokpit'in içinde, bağlı")
        case .failed: return String(localized: "Çalışmıyor")
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { tailnet.isEnabled }, set: { fleet.setEmbeddedTailnet($0) })) {
                    Label("Kokpit içinde çalıştır", image: "kp-network")
                }
            } footer: {
                Text("Açtığında Kokpit ağa “kokpit-iphone” adıyla katılır. Kapalıyken iPhone’daki Tailscale uygulaması kullanılır. Her iki durumda da Mac’te Tailscale açık olmalı.")
            }
            if !tailnet.isEnabled {
                Section {
                    Toggle(isOn: $connectsByName) {
                        Label("Tailscale'i gerektiğinde aç", systemImage: "bolt.horizontal")
                    }
                    .onChange(of: connectsByName) { _, isOn in
                        MobileSettings.connectsByTailnetName = isOn
                    }
                } footer: {
                    Text("Kokpit ve paylaşım Mac’e Tailscale adıyla bağlanır; VPN kapalıysa iOS onu açar. Tailscale uygulamasında Ayarlar › VPN On Demand açık, kurallar “Do Nothing” ve MagicDNS eşleştirme açık olmalı. Ad bilinmiyor ya da çözülemiyorsa IP adresi denenir. VPN kendiliğinden kapanmaz.")
                }
            }
            if tailnet.isEnabled {
                Section("Durum") {
                    switch tailnet.state {
                    case .off, .starting:
                        Label("Başlatılıyor…", systemImage: "hourglass").foregroundStyle(Surface.muted)
                    case .needsLogin(let url):
                        Label("Tailscale hesabınla giriş yapman gerekiyor.", systemImage: "person.badge.key")
                        Button("Tailscale'e giriş yap") { openURL(url) }
                        Button("Giriş bağlantısını kopyala") { UIPasteboard.general.url = url }
                        Text("Tarayıcıda giriş yaptıktan sonra Kokpit’e dön. Bağlantı otomatik kurulur.")
                            .font(.footnote).foregroundStyle(Surface.muted)
                    case .needsApproval:
                        Label("Giriş yapıldı; ağın yöneticisi bu cihazı Tailscale yönetim panelinden onaylamalı.", systemImage: "checkmark.shield")
                            .foregroundStyle(Surface.waiting)
                    case .running(let address):
                        Label("Tailscale ağına bağlı", image: "kp-done").foregroundStyle(Surface.done)
                        LabeledContent("Bu cihazın adresi") { Text(address).font(.footnote.monospaced()).textSelection(.enabled) }
                    case .failed(let reason):
                        Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                        Button("Yeniden dene") { tailnet.startIfEnabled() }
                    }
                }
                Section {
                    Button("Bu telefonun Tailscale kimliğini sil…", role: .destructive) { confirmsForget = true }
                } footer: {
                    Text("Kimlik yalnızca bu telefonda durur ve yedeğe girmez. Sildikten sonra cihazı Tailscale yönetim panelinden de kaldır.")
                }
            }
        }
        .scrollContentBackground(.hidden).background(Surface.panel)
        .navigationTitle("Tailscale")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .confirmationDialog("Tailscale kimliği silinsin mi?", isPresented: $confirmsForget, titleVisibility: .visible) {
            Button("Sil", role: .destructive) { tailnet.forget() }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Kokpit'in içindeki Tailscale yeniden giriş ister. Cihaz, yönetim panelinden kaldırılana kadar ağda listelenmeye devam eder.")
        }
    }
}
