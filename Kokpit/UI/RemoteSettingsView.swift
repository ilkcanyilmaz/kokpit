import SwiftUI

/// Ayarlar › Uzaktan erişim. Üstte gelen bağlantılar: telefon ve başka Mac'ler bu Mac'e bağlanır, eşleştirme kodu
/// buradadır. Altta giden bağlantılar: bu Mac başka Mac'lerdeki Kokpit'e bağlanır (`RemoteMacsSection`).
struct RemoteSettingsView: View {
    @Bindable var store: WorkspaceStore
    let remote: RemoteAccess
    let macs: RemoteMacs
    @State private var confirmsReset = false
    @State private var copied = false
    @State private var revealed = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Form {
            Section {
                Toggle("Telefon ve Mac'lerden erişime izin ver", isOn: $store.preferences.remoteAccess)
                if store.preferences.remoteAccess {
                    LabeledContent("Durum") {
                        if remote.addresses.isEmpty {
                            Label("Dinlenemiyor", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        } else if remote.clientCount > 0 {
                            Label("\(remote.clientCount) cihaz bağlı", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Text("Bağlantı bekleniyor").foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Adres") {
                        Text(remote.tailscale.map { "\($0):\(String(remote.port))" } ?? "Tailscale bulunamadı")
                            .monospaced()
                            .foregroundStyle(remote.tailscale == nil ? .orange : .primary)
                            .textSelection(.enabled)
                    }
                }
                if let failure = remote.failure {
                    Text(failure).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Bu Mac'e erişim")
            } footer: {
                Text("Eşleşen telefon ya da Mac, bu Mac’teki sekmeleri görebilir ve terminalde komut çalıştırabilir. İki cihazda aynı Tailscale ağına bağlan. Erişimi kapattığında Kokpit uzak bağlantıları durdurur.")
            }
            if store.preferences.remoteAccess, let pairing = remote.pairing {
                Section {
                    Toggle("Cihazlar kodsuz eşleştirme isteyebilsin", isOn: $store.preferences.pairingRequests)
                    Button(revealed ? "Kodu gizle" : "Eşleştirme kodunu göster") { revealed.toggle() }
                    if revealed {
                        HStack(alignment: .top, spacing: 16) {
                            if let image = RemoteQR.image(for: pairing.link) {
                                Image(decorative: image, scale: 2)
                                    .interpolation(.none)
                                    .padding(8)
                                    .background(.white, in: .rect(cornerRadius: 8))
                                    .accessibilityLabel("Eşleştirme kodu")
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Telefondaki Kokpit'te **Eşleştir**'e dokunup bu kodu tara.")
                                Button(copied ? "Kopyalandı" : "Eşleştirme bağlantısını kopyala") {
                                    copy(pairing.link)
                                }
                                .help("Bağlantı 60 saniye sonra Mac panosundan kaldırılır.")
                            }
                        }
                    }
                } header: {
                    Text("Eşleştirme")
                } footer: {
                    Text("Kodu gören ve Tailscale ağına erişebilen biri Mac’i yönetebilir. Kodu paylaşma. Panoya kopyalarsan diğer uygulamalar da okuyabilir.\n\nKodsuz eşleştirme açıkken Tailscale ağındaki bir telefon ya da Mac bu Mac’i listeden seçip bağlanmak isteyebilir. Her istek burada sorulur ve sen izin verirsen eşleşir. Bu Mac, aynı Wi-Fi’deki telefonlar bulabilsin diye adını ve Tailscale adresini yerel ağda da duyurur.")
                }
            }
            Section {
                Button("Eşleştirmeyi sıfırla…", role: .destructive) { confirmsReset = true }
            } footer: {
                Text("Erişimi kapatmak anahtarı korur. Telefonunu kaybedersen eski kodu geçersiz kılmak için eşleştirmeyi sıfırla.")
            }
            RemoteMacsSection(store: store, macs: macs)
        }
        .formStyle(.grouped)
        .frame(width: 604, height: 620)
        .onChange(of: store.preferences.remoteAccess) { remote.apply() }
        .onChange(of: store.preferences.pairingRequests) { remote.applyPairingRequests() }
        .onChange(of: remote.pairing) { revealed = false; copied = false }
        .onChange(of: phase) { if phase != .active { revealed = false } }
        .onDisappear { revealed = false }
        .task(id: revealed) {
            guard revealed else { return }
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            revealed = false
        }
        .confirmationDialog("Eşleştirme sıfırlansın mı?", isPresented: $confirmsReset) {
            Button("Sıfırla", role: .destructive) {
                remote.resetPairing()
                copied = false
            }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Eşleşmiş bütün telefonların ve Mac'lerin bağlantısı kesilir. Yeniden eşleştirmek gerekir.")
        }
    }

    private func copy(_ link: String) {
        let board = NSPasteboard.general
        let item = NSPasteboardItem()
        item.setString(link, forType: .string)
        item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        board.clearContents()
        copied = board.writeObjects([item])
        guard copied else { return }
        let change = board.changeCount
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(60))
            if board.changeCount == change { board.clearContents() }
            copied = false
        }
    }
}
