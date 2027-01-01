import SwiftUI

/// Pencerenin altında hep görünen çubuk: solda Git, sağda etkin oturumun modeli, eforu, hesabı ve performans göstergesi.
struct BottomBar: View {
    let store: WorkspaceStore
    let usage: UsageMonitor
    let performance: PerformanceMonitor
    let watcher: BranchWatcher
    let project: Project
    let directory: String
    static let height: CGFloat = 38
    @State private var width: CGFloat = 1000
    private let extensions = Extensions.shared

    private var session: Session? { store.activeSession }
    private var center: GitCenter { watcher.center }
    private var isWorking: Bool { store.isClaudeWorking(in: directory) }
    private var isGitOpen: Bool { project.showsHistory == true }

    var body: some View {
        HStack(spacing: 10) {
            gitToggle
            if let head = watcher.head {
                BranchIndicator(watcher: watcher, head: head, directory: directory, isWorking: isWorking) {
                    if !isGitOpen { store.toggleHistory() }
                }
                if watcher.dirty > 0 {
                    Button { store.openSideTab(.changes, for: project.id) } label: {
                        Text(width < 820 ? "\(watcher.dirty) dosya" : "\(watcher.dirty) dosya commit edilmedi").foregroundStyle(Surface.waiting)
                    }
                    .buttonStyle(.plain)
                    .help("Commit edilmemiş dosyaları yan panelde göster")
                }
                if !head.isDetached {
                    rule
                    syncButtons(head)
                }
            }
            Spacer(minLength: 8)
            if extensions.active.contains(where: { $0.status != nil }) {
                ExtensionStatusItems(extensions: extensions, compact: width < 820)
                if session != nil || performance.status != nil { rule }
            }
            if let session { sessionInfo(session) }
            if performance.status != nil {
                if session != nil { rule }
                PerformanceGauge(monitor: performance, store: store)
            }
        }
        .monospacedDigit()
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .background(Surface.panel)
        .overlay(alignment: .top) { Divider() }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var rule: some View { Divider().frame(height: 14).accessibilityHidden(true) }

    private var gitToggle: some View {
        Button { store.toggleHistory() } label: {
            HStack(spacing: 6) {
                Image(systemName: isGitOpen ? "chevron.down" : "chevron.up").font(.system(size: 10, weight: .semibold)).foregroundStyle(Surface.accent)
                Text("Git").fontWeight(.semibold).foregroundStyle(.primary)
            }
            .padding(.horizontal, 10)
            .frame(height: 27)
            .background(isGitOpen ? AnyShapeStyle(Surface.raised) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Shortcuts.shared.titled(isGitOpen ? String(localized: "Git alanını kapat") : String(localized: "Git alanını aç: branch'ler, commit'ler ve commit etme"), .toggleGit))
        .accessibilityLabel("Git alanı")
        .accessibilityValue(isGitOpen ? "açık" : "kapalı")
    }

    @ViewBuilder private func syncButtons(_ head: HeadLabel) -> some View {
        if let activity = center.activity(in: directory) {
            ProgressView().controlSize(.small)
            Text(activity.title)
        } else {
            HStack(spacing: 4) {
                syncButton("arrow.down", String(localized: "Pull"), watcher.behind) { Task { await center.pull(head.name, in: directory) } }
                    .help("\(head.name) branch'ini remote'taki haliyle günceller")
                    .disabled(isWorking)
                syncButton("arrow.up", String(localized: "Push"), watcher.ahead) { center.requestPush(head.name, in: directory) }
                    .help("\(head.name) branch'inde gidecek commit'leri gösterir ve push eder")
            }
        }
    }

    private func syncButton(_ symbol: String, _ title: String, _ count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                if width >= 700 { Text(title) }
                if count > 0 { Text("\(count)") }
            }
            .foregroundStyle(count > 0 ? .primary : .secondary)
            .padding(.horizontal, 9)
            .frame(height: 27)
            .background(count > 0 ? AnyShapeStyle(Surface.raised) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count > 0 ? String(localized: "\(title), \(count) commit") : title)
    }

    // MARK: Oturum

    @ViewBuilder private func sessionInfo(_ session: Session) -> some View {
        let account = store.account(session.accountID)
        let stats = usage.sessions[session.id]
        let choice = store.choices[session.id], defaults = usage.defaults[account.id]
        if session.kind == .claude {
            // Öncelik: kullanıcının az önce seçtiği, sonra Claude'un son yanıtında kullanılan, sonra hesabın varsayılanı.
            let model = choice?.model ?? stats?.model ?? defaults?.model
            let effort = choice?.effort ?? stats?.effort ?? defaults?.effort
            let canChange = store.canSendCommand(to: session.id)
            if let stats, width >= 980 {
                Text("bağlam \(stats.context.compactTokens)")
                    .help("Son yanıtta modele giden token sayısı. Bu konuşmada işlenen toplam: \(stats.total.processed.compactTokens) token, \(stats.total.output.compactTokens) çıktı; önbellekten okunanlar sayılmaz.")
                rule
            }
            Menu {
                Picker("Model", selection: Binding { ModelName.selection(model, aliases: ClaudeOption.models, versions: ClaudeOption.versions) ?? "" } set: { store.setModel($0, for: session.id) }) {
                    ForEach(ModelName.families(aliases: ClaudeOption.models, versions: ClaudeOption.versions), id: \.alias) { family in
                        Section {
                            Text("\(ModelName.label(family.alias)) (en yeni)").tag(family.alias)
                            ForEach(family.versions, id: \.self) { Text(ModelName.label($0)).tag($0) }
                        }
                    }
                }
                .pickerStyle(.inline)
            } label: { Text(model.map(ClaudeOption.modelLabel) ?? String(localized: "Model")) }
                .modifier(BarMenu(canChange: canChange, help: String(localized: "Modeli değiştir: sekmeye /model komutunu gönderir")))
                .accessibilityLabel("Model")
            Menu {
                Picker("Efor", selection: Binding { effort ?? "" } set: { store.setEffort($0, for: session.id) }) {
                    ForEach(ClaudeOption.efforts, id: \.self) { Text(ClaudeOption.effortLabel($0).capitalized(with: AppLanguage.locale)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: { Text(effort.map { String(localized: "Efor: \(ClaudeOption.effortLabel($0))") } ?? String(localized: "Efor")) }
                .modifier(BarMenu(canChange: canChange, help: String(localized: "Eforu değiştir: sekmeye /effort komutunu gönderir")))
                .accessibilityLabel("Efor")
        }
        if width >= 860 {
            let identity = usage.identities[account.id]
            // Giriş yapılan hesap Claude Code'un kendi kaydından okunur; kayıt yoksa bunu söyler.
            Text(identity.flatMap(\.email).map { ([$0] + [identity?.plan].compactMap(\.self)).joined(separator: " · ") } ?? String(localized: "giriş yapılmamış"))
                .truncationMode(.middle)
                .layoutPriority(-1)
                .help(identity?.email == nil ? "Bu hesabın klasöründe Claude Code girişi bulunamadı. Sekmede /login çalıştır." : "\(account.name) hesabı\n\(directory.abbreviatingHome)")
        }
    }

    private struct BarMenu: ViewModifier {
        let canChange: Bool
        let help: String

        func body(content: Content) -> some View {
            content
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(!canChange)
                .help(canChange ? help : String(localized: "Claude bu sekmede giriş satırındayken değiştirilebilir: açılırken, çalışırken ya da yanıt beklerken değil."))
        }
    }
}
