import SwiftUI

/// Etkin sekmenin hesabı limitine yaklaşınca ya da Claude limit hatası verince terminalin üstünde çıkan şerit.
/// Hiçbir şeyi kendiliğinden yapmaz: geçiş kullanıcının düğmeye basmasıyla olur.
struct SwitchBanner: View {
    let store: WorkspaceStore
    let session: Session
    let suggestion: SwitchAdvice.Suggestion
    let now: Date
    var resumeDue: Date?
    let onSwitched: () -> Void
    let onDismiss: () -> Void

    /// Yarım kalan turun ardından yeni sekmenin giriş satırına yazılan taslak.
    static let resumeDraft = String(localized: "Kaldığın yerden devam et.")

    static func message(account: String, reason: SwitchAdvice.Reason, hasTargets: Bool, now: Date) -> String {
        var text: String
        switch reason {
        case .near(let percent, let label, let resetsAt):
            text = String(localized: "\(account) hesabının \(label) limiti %\(percent) dolu")
            if let resetsAt, resetsAt > now { text += " · " + UsageFormat.resets(in: resetsAt.timeIntervalSince(now)) }
        case .hit(let label, let resetsAt, let resetsText):
            text = String(localized: "\(account) hesabının \(label) limiti doldu")
            if let resetsAt, resetsAt > now {
                text += " · " + UsageFormat.resets(in: resetsAt.timeIntervalSince(now))
            } else if let resetsText {
                text += " · " + String(localized: "sıfırlanma: \(resetsText)")
            }
        }
        return text + "." + (hasTargets ? "" : " " + String(localized: "Geçilebilecek başka hesap yok."))
    }

    /// Hesap değişince açık sekmeleri yeniden başlatmadan önce gösterilen uyarı.
    static func restartWarning(target: String, count: Int, busy: Int) -> String {
        var text = count == 1
            ? String(localized: "Bu projede başka hesapla açık 1 Claude sekmesi var. Sekmedeki Claude kapatılıp \(target) hesabında yeniden başlatılır.")
            : String(localized: "Bu projede başka hesapla açık \(count) Claude sekmesi var. Hepsinde Claude kapatılıp \(target) hesabında yeniden başlatılır.")
        if busy > 0 {
            text += " " + (busy == count && count == 1
                ? String(localized: "Claude şu an çalışıyor: geçiş tur bitince yapılır, o zamana kadar harcama eski hesaptan düşer.")
                : String(localized: "\(busy) sekmede Claude çalışıyor: onlar turu bitince geçer, o zamana kadar harcamaları eski hesaptan düşer."))
        }
        return [
            text,
            String(localized: "Konuşmayı taşı: konuşma yeni hesapta sürer. Claude Code onu başka hesaba ait sayar ve ilk açılışta onay ister (\"Copy to … and continue\" seçilir); yeni hesapta ilk mesaj konuşmanın tamamını yeniden okur."),
            String(localized: "Yeni konuşma başlat: bu soru çıkmaz, ama Claude önceki konuşmayı bilmez. Eski konuşma eski hesabın geçmişinde kalır."),
            String(localized: "İki durumda da dosyalar korunur. Arka planda çalışan komutlar ve alt ajanlar durur, oturuma özel izinler sıfırlanır."),
        ].joined(separator: "\n\n")
    }

    /// Limit sıfırlanınca kendiliğinden devam edecek sekmede şeridin ikinci satırı.
    static func resumeNote(due: Date?, now: Date) -> String {
        guard let due else { return String(localized: "Sıfırlanma anı bilinmiyor; kendiliğinden devam edilemeyecek.") }
        if due <= now { return String(localized: "Limit açılmış olmalı; birazdan kendiliğinden devam edecek.") }
        let time = due.formatted(date: Calendar.current.isDate(due, inSameDayAs: now) ? .omitted : .abbreviated, time: .shortened)
        return String(localized: "\(time) sularında kendiliğinden devam edecek.")
    }

    private func continueHelp(target: Account, percent: Int) -> String {
        var parts = [String(localized: "Konuşmayı \(target.name) hesabına (%\(percent) dolu) kopyalar ve o hesapla yeni bir sekmede sürdürür. Bu sekme açık kalır.")]
        if store.preferences.switchMovesProject { parts.append(String(localized: "Bu projenin yeni sekmeleri de \(target.name) ile açılır.")) }
        if isLimitReached { parts.append(String(localized: "Yeni sekmenin giriş satırına \"\(Self.resumeDraft)\" yazılır; göndermek sana kalır.")) }
        return parts.joined(separator: " ")
    }

    private var isLimitReached: Bool { suggestion.reason.isHit }
    /// Tur sürerken taşınmaz; limit hatasıyla duran sekmede tur zaten bitmiştir.
    private var canSwitch: Bool { isLimitReached || store.canContinueElsewhere(session.id) }

    private func go(to target: Account.ID) {
        let new = store.continueSession(session.id, with: target, limitReached: isLimitReached,
                                        moveProject: store.preferences.switchMovesProject,
                                        draft: isLimitReached ? Self.resumeDraft : nil)
        if new != nil { onSwitched() }
    }

    var body: some View {
        let own = store.account(session.accountID)
        HStack(spacing: 10) {
            Image(systemName: isLimitReached ? "exclamationmark.octagon.fill" : "gauge.with.dots.needle.100percent")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            let resumes = isLimitReached && store.resumesAfterLimit(session.id)
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.message(account: own.name, reason: suggestion.reason, hasTargets: !suggestion.targets.isEmpty, now: now))
                    .lineLimit(2)
                if resumes { Text(Self.resumeNote(due: resumeDue, now: now)).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if isLimitReached, !store.preferences.resumeAfterLimit {
                Button(resumes ? "Kendiliğinden devamı iptal et" : "Sıfırlanınca devam et") {
                    store.setResumeAfterLimit(!resumes, for: session.id)
                }
                .help(resumes
                    ? "Limit sıfırlanınca bu sekmeye istem gönderilmez"
                    : "Limit sıfırlanınca bu sekmeye \"\(Self.resumeDraft)\" istemi kendiliğinden gönderilir; hesap değişmez. Kokpit açık kalmalı.")
            }
            if let best = suggestion.targets.first {
                let target = store.account(best.id)
                Button("\(target.name) ile devam et") { go(to: best.id) }
                    .disabled(!canSwitch)
                    .help(canSwitch
                        ? continueHelp(target: target, percent: best.percent)
                        : String(localized: "Claude çalışıyor. Tur bitince geçebilirsin; şimdi kopyalanan konuşma yarım kalırdı."))
            }
            Menu {
                if suggestion.targets.count > 1 {
                    Section("Başka hesapla devam et") {
                        ForEach(suggestion.targets.dropFirst(), id: \.id) { other in
                            Button("\(store.account(other.id).name) · %\(other.percent) dolu") { go(to: other.id) }
                                .disabled(!canSwitch)
                        }
                    }
                }
                SettingsLink { Text("Hesap değiştirme ayarları…") }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Diğer hesaplar ve ayarlar")
            .accessibilityLabel("Diğer hesaplar ve ayarlar")
            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Bu sekmede öneriyi kapat")
            .accessibilityLabel("Öneriyi kapat")
        }
        .font(.callout)
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .glassEffect(.regular.tint(.orange.opacity(0.25)), in: .capsule)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }
}

/// Claude çalışırken istenen hesap geçişi tur bitimini bekliyor: sekmenin üstünde durumu söyler, kesip geçmeyi ya da vazgeçmeyi sunar.
struct PendingSwitchBanner: View {
    let store: WorkspaceStore
    let session: Session
    let target: Account

    private var isFresh: Bool { store.freshSwitches.contains(session.id) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundStyle(target.tint.color)
                .accessibilityHidden(true)
            Text(isFresh
                 ? "Tur bitince bu sekme \(target.name) hesabında yeni bir konuşmayla başlayacak. O zamana kadar \(store.account(session.accountID).name) kullanılıyor."
                 : "Tur bitince bu sekme \(target.name) hesabıyla yeniden başlayacak. O zamana kadar \(store.account(session.accountID).name) kullanılıyor.")
                .lineLimit(2)
            Spacer(minLength: 0)
            Button("Şimdi geç") {
                store.moveSession(session.id, to: target.id, interrupt: true, draft: SwitchBanner.resumeDraft, fresh: isFresh)
            }
            .help(isFresh
                  ? "Süren turu keser ve hemen \(target.name) hesabında yeni bir konuşma başlatır. Yarım kalan adım kaybolur."
                  : "Süren turu keser ve hemen \(target.name) hesabına geçer. Yarım kalan adım kaybolur; giriş satırına \"\(SwitchBanner.resumeDraft)\" yazılır, göndermek sana kalır.")
            Button("Vazgeç") { store.cancelPendingSwitch(session.id) }
                .help("Bu sekme şimdiki hesabıyla sürer")
        }
        .font(.callout)
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 6)
        .glassEffect(.regular.tint(target.tint.color.opacity(0.2)), in: .capsule)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }
}
