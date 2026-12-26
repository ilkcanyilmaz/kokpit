import SwiftUI

/// Araç çubuğundaki uyku kilidi göstergesi: durumu adıyla gösterir, tıklanınca açıklamalı anahtarı açar.
struct SleepLockButton: View {
    let lock: SleepLock
    var showsTitle = true
    @State private var isShowingDetails = false

    var body: some View {
        Button { isShowingDetails.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: lock.isOn == true ? "cup.and.saucer.fill" : "moon.zzz")
                    .foregroundStyle(lock.isOn == true ? Color.orange : Color.secondary)
                if showsTitle { Text(lock.isOn == true ? "Hep uyanık" : "Uyku normal").fixedSize() }
            }
        }
        .tip(lock.isOn == true ? String(localized: "Mac hiç uyumuyor") : String(localized: "Mac normal uyuyor"), shortcut: "⌃⌥⌘U",
             String(localized: "Uyku kilidi. Tıklayınca açıp kapatabilir, ne işe yaradığını görebilirsin."))
        .accessibilityLabel("Uyku kilidi")
        .accessibilityValue(lock.isOn == true ? "Açık, Mac hiç uyumuyor" : "Kapalı, Mac normal uyuyor")
        .popover(isPresented: $isShowingDetails, arrowEdge: .bottom) {
            SleepLockDetails(lock: lock)
        }
    }
}

/// Anahtar ve açıklaması. Araç çubuğunda ve menü çubuğu simgesinde aynı ayarı yönetir.
struct SleepLockDetails: View {
    let lock: SleepLock

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding { lock.isOn == true } set: { on in Task { await lock.set(on) } }) {
                Text("Mac'i hiç uyutma").font(.headline)
            }
            .toggleStyle(.switch)
            .disabled(lock.isChanging || lock.isOn == nil)

            HStack(spacing: 6) {
                if lock.isChanging {
                    ProgressView().controlSize(.small)
                    Text("Değiştiriliyor…")
                } else {
                    Image(systemName: lock.isOn == true ? "cup.and.saucer.fill" : "moon.zzz")
                        .foregroundStyle(lock.isOn == true ? Color.orange : Color.secondary)
                    Text(status)
                }
            }
            .font(.callout)

            if let failure = lock.failure {
                Text(failure).font(.callout).foregroundStyle(.red)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Açıkken Mac boşta kalınca da kapağı kapatınca da uyumaz; Claude oturumları, uzun işler ve telefondan bağlantı kesilmeden sürer. Ekran yine kararabilir.")
                Text("Pil hızlı biter. Kapağı kapalı Mac'i çantaya koymadan önce kapat; havasız yerde ısınır.")
                Text("Bu, Mac'in sistem ayarıdır: Kokpit kapansa da açık kalır. ⌃⌥⌘U kısayolu aynı ayarı değiştirir; Kokpit değişikliği birkaç saniye içinde görür.")
                Text("Değiştirmek yönetici yetkisi ister; parolasız izin tanımlı değilse macOS parolanı sorar.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 340)
        .task { await lock.refresh() }
    }

    private var status: String {
        switch lock.isOn {
        case true?: String(localized: "Şu an açık: Mac hiç uyumuyor.")
        case false?: String(localized: "Şu an kapalı: Mac normal şekilde uyuyor.")
        case nil: String(localized: "Durum okunamadı.")
        }
    }
}
