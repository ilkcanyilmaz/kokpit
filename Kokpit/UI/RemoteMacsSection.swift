import SwiftUI

/// Ayarlar › Uzaktan erişim'in giden yarısı: bu Mac başka Mac'teki Kokpit'le eşleşir; oradaki projeler bu pencerede
/// açılabilir. Gelen bağlantılar (telefon ve başka Mac'ler bu Mac'e) aynı sekmenin üst bölümündedir.
struct RemoteMacsSection: View {
    @Bindable var store: WorkspaceStore
    let macs: RemoteMacs
    @State private var requesting: String?
    @State private var isAsking = false
    @State private var failure: String?
    @State private var confirmsRemoval: RemoteMacConnection?

    var body: some View {
        Group {
            Section {
                Toggle("Başka Mac'lerdeki Kokpit'e bağlan", isOn: $store.preferences.remoteMacs)
            } header: {
                Text("Başka Mac'lere bağlan")
            } footer: {
                Text("Başka bir Mac'te çalışan projeleri bu pencerede açarsın: sekmeler o Mac'te çalışır, terminal burada görünür ve klavye oraya gider. Dosyalar o Mac'te değişir.")
            }
            .onChange(of: store.preferences.remoteMacs) {
                macs.apply()
                Task { await macs.refreshNearby() }
            }
            .task { await macs.refreshNearby() }
            .confirmationDialog("\(confirmsRemoval?.name ?? "") eşleştirmesi kaldırılsın mı?",
                                isPresented: Binding { confirmsRemoval != nil } set: { if !$0 { confirmsRemoval = nil } },
                                presenting: confirmsRemoval) { connection in
                Button("Kaldır", role: .destructive) { macs.remove(host: connection.host) }
            } message: { _ in
                Text("Bu Mac'ten eklenen projeler kenar çubuğundan çıkar. O Mac'teki sekmeler çalışmayı sürdürür. Yeniden eklemek için tekrar eşleştir.")
            }
            if macs.isEnabled {
                Section {
                    Toggle("Syncthing eşitleme durumunu göster", isOn: $store.preferences.syncthingStatus)
                } footer: {
                    Text("Uzak projenin klasörü Syncthing ile bu Mac'e de eşitleniyorsa, bağlantı kopunca ve eve dönerken eşitlemenin bitip bitmediği gösterilir. Kokpit bu Mac'teki Syncthing'e yerel arayüzünden, Syncthing'in kendi ayar dosyasındaki anahtarla sorar.")
                }
                Section("Eşleşmiş Mac'ler") {
                    if macs.connections.isEmpty {
                        Text("Henüz eşleşmiş Mac yok.").foregroundStyle(.secondary)
                    }
                    ForEach(macs.connections, id: \.host) { connection in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(connection.name)
                                Text(connection.host).font(.caption).monospaced().foregroundStyle(.secondary)
                            }
                            Spacer()
                            status(connection)
                            Button("Kaldır…") { confirmsRemoval = connection }
                        }
                    }
                    if let failure = macs.failure {
                        Text(failure).font(.caption).foregroundStyle(.red)
                    }
                }
                Section {
                    if macs.nearby.isEmpty {
                        Text("Tailscale ağında eşleşmemiş Mac bulunamadı.").foregroundStyle(.secondary)
                    }
                    ForEach(macs.nearby, id: \.host) { peer in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(peer.name)
                                Text(peer.dnsName.isEmpty ? peer.host : "\(peer.dnsName) · \(peer.host)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if requesting == peer.host {
                                ProgressView().controlSize(.small)
                                Text(isAsking ? "O Mac'te onayla" : "Bağlanılıyor").font(.caption).foregroundStyle(.secondary)
                            } else {
                                Button("Eşleştir") { request(peer) }.disabled(requesting != nil)
                            }
                        }
                    }
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                    }
                } header: {
                    HStack {
                        Text("Ağdaki Mac'ler")
                        Spacer()
                        Button("Yenile") { Task { await macs.refreshNearby() } }.controlSize(.small)
                    }
                } footer: {
                    Text("Diğer Mac'te Kokpit › Ayarlar › Uzaktan erişim'de **Telefon ve Mac'lerden erişime izin ver** ve **Cihazlar kodsuz eşleştirme isteyebilsin** açık olmalı. Eşleştir'e basınca o Mac'te onay penceresi çıkar; İzin Ver'e basınca eşleşir. Onay o Mac'in başında verilir.")
                }
                Section {
                    Text("Eklemek için kenar çubuğundaki **+** menüsünden Mac'i ve projeyi seç. Yalnızca seçtiğin projeler listede durur; listeden kaldırmak o Mac'teki projeye dokunmaz.")
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Projeler")
                }
            }
        }
    }

    @ViewBuilder
    private func status(_ connection: RemoteMacConnection) -> some View {
        switch connection.phase {
        case .connected: Label("Bağlı", systemImage: "circle.fill").labelStyle(.titleAndIcon).foregroundStyle(.green).font(.caption)
        case .idle, .connecting: Text("Bağlanıyor…").font(.caption).foregroundStyle(.secondary)
        case .failed(let reason):
            HStack(spacing: 6) {
                Text(reason).font(.caption).foregroundStyle(.orange).lineLimit(1).help(reason)
                Button("Tekrar dene") { connection.retryNow() }.controlSize(.small)
            }
        case .denied(let reason):
            HStack(spacing: 6) {
                Text("Reddedildi").font(.caption).foregroundStyle(.red).help(reason)
                Button("Tekrar dene") { connection.retryNow() }.controlSize(.small)
            }
        }
    }

    private func request(_ peer: RemotePeer) {
        requesting = peer.host
        isAsking = false
        failure = nil
        Task {
            let outcome = await macs.requestPairing(with: peer) { isAsking = true }
            requesting = nil
            isAsking = false
            switch outcome {
            case .approved: break
            case .declined(let reason), .unreachable(let reason): failure = reason
            }
        }
    }
}
