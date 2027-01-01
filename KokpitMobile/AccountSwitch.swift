import SwiftUI

/// Onay bekleyen hesap değişikliği: projede başka hesapla açık Claude sekmesi varken sorulur.
struct AccountChange {
    let projectID: UUID
    let account: RemoteAccount
}

/// Hesap menüsünün satırları: seçili hesap işaretli, altında en dolu limiti.
struct AccountButtons: View {
    let client: RemoteClient
    let project: RemoteProject
    @Binding var change: AccountChange?

    var body: some View {
        Section("Projenin hesabı") {
            ForEach(client.snapshot.accounts) { account in
                Button { choose(account) } label: {
                    if account.id == project.accountID { Label(account.name, systemImage: "checkmark") } else { Text(account.name) }
                    if let percent = account.limits.map(\.percent).max() { Text("%\(percent) dolu") }
                }
            }
        }
    }

    /// Mac'teki gibi: başka hesapla açık sekme varsa önce sorulur, yoksa hesap hemen değişir. Seçili hesaba dokunmak da
    /// geride kalan sekmeleri geçirmeyi sunar.
    private func choose(_ account: RemoteAccount) {
        if project.sessionsToMove(to: account.id).isEmpty {
            client.send(.setAccount(project: project.id, account: account.id, tabs: .newTabsOnly))
        } else {
            change = AccountChange(projectID: project.id, account: account)
        }
    }
}

extension View {
    func accountChangeAlert(_ change: Binding<AccountChange?>, client: RemoteClient) -> some View {
        modifier(AccountChangeAlert(client: client, change: change))
    }
}

private struct AccountChangeAlert: ViewModifier {
    let client: RemoteClient
    @Binding var change: AccountChange?

    func body(content: Content) -> some View {
        content.alert("Açık sekmeler de \(change?.account.name ?? "") hesabına geçsin mi?",
                      isPresented: Binding { change != nil } set: { if !$0 { change = nil } }, presenting: change) { change in
            Button("Konuşmayı taşı") { send(change, .move) }
            Button("Yeni konuşma başlat") { send(change, .fresh) }
            Button("Yalnızca yeni sekmeler") { send(change, .newTabsOnly) }
            Button("Vazgeç", role: .cancel) {}
        } message: { change in
            Text(message(change))
        }
    }

    private func send(_ change: AccountChange, _ tabs: RemoteAccountMove) {
        if !client.send(.setAccount(project: change.projectID, account: change.account.id, tabs: tabs)) {
            client.notice = String(localized: "Mac'e bağlı değilsin; hesap değiştirilmedi.")
        }
    }

    private func message(_ change: AccountChange) -> String {
        let moving = client.snapshot.projects.first { $0.id == change.projectID }?.sessionsToMove(to: change.account.id) ?? []
        var parts = [String(localized: "Bu projede başka hesapla açık Claude sekmesi: \(moving.count). Geçen sekmede Claude yeniden başlatılır.")]
        if moving.contains(where: \.isBusy) { parts.append(String(localized: "Çalışan ya da yanıt bekleyen sekme, turu bitince geçer.")) }
        parts.append(String(localized: "Konuşmayı taşırsan Claude Code ilk açılışta onay ister: Terminal görünümünde \"Copy to … and continue\" seç."))
        parts.append(String(localized: "Yeni konuşma başlatırsan Claude öncekini bilmez; eski konuşma eski hesabın geçmişinde kalır."))
        return parts.joined(separator: "\n\n")
    }
}
