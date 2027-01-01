import SwiftUI

/// Değişen dosyalar tek tek gösterilir. Üstte hangi dalın hangi aralığına bakıldığı hep yazar.
struct ChangesPane: View {
    let store: WorkspaceStore
    let turns: TurnLog
    let project: Project
    let session: Session?
    var isExpanded = false
    /// Proje kökü depo olmadığında seçilen alt depo; verilirse oturumun klasörü yerine buna bakılır.
    var repository: String? = nil
    /// Dosyayı (tam yol, satır) Dosyalar panelinde açar.
    var openFile: ((String, Int?) -> Void)? = nil
    /// Her okumadan sonra commit edilmemiş dosya sayısı.
    var didLoad: ((Int) -> Void)? = nil

    private enum Confirmation: Identifiable {
        case merge, removeWorktree, undoTurn
        var id: Self { self }
    }

    private enum ScopeKind: Hashable { case uncommitted, branch, turn }

    /// İstenen kapsam. Ekrandakiler `model.scope`'a göre çizilir; yeni kapsam okunana kadar ikisi farklı olabilir.
    @State private var kind = ScopeKind.uncommitted
    @State private var turnID: Int?
    /// Geri almadan hemen önceki durum; "geri almayı geri al" için.
    @State private var undone: (tree: String, directory: String)?
    @State private var pullRequest: PullRequestStatus?
    @State private var isOpeningPullRequest = false
    @State private var pullRequestTitle = ""
    @State private var pullRequestBody = ""

    private var sessionTurns: [Turn] {
        guard store.preferences.recordsClaudeTurns else { return [] }
        // Başka bir worktree'de alınan görüntü burada gösterilmez; geri alınsa bu klasörün dosyalarını ezerdi.
        return session.map { turns.turns(of: $0.id, in: directory) } ?? []
    }
    private var requestedScope: ChangeScope {
        switch kind {
        case .uncommitted: return .uncommitted
        case .branch: return .branch
        case .turn:
            guard store.preferences.recordsClaudeTurns, let session, let turnID, sessionTurns.contains(where: { $0.id == turnID }), let range = turns.range(of: turnID, in: session.id) else { return .uncommitted }
            return .turn(id: turnID, from: range.from, to: range.to)
        }
    }
    /// Ekranda gösterilen tur.
    private var shownTurn: Turn? {
        guard case .turn(let id, _, _) = model.scope else { return nil }
        return sessionTurns.first { $0.id == id }
    }
    private var isWorking: Bool { session.map { store.status(of: $0.id) == .working } ?? false }

    @State private var model = ChangesModel()
    @State private var isCommitting = false
    @State private var message = ""
    @State private var confirmation: Confirmation?
    @State private var notice: String?
    @State private var isBusy = false
    /// Commit dışında bırakılan dosyalar; varsayılan olarak hepsi seçilidir.
    @State private var excluded: Set<String> = []
    @State private var width: CGFloat = 520
    @State private var height: CGFloat = 700
    /// Git alanı açıkken panel alçalır; açıklamalar gizlenir, dosya listesi kısalır.
    private var isShort: Bool { height < 560 }
    @AppStorage("changesSideBySide") private var isSideBySide = true
    private let marks = ReviewMarks.shared

    /// Dosya listesi bu genişlikten sonra farkın üstünde değil solunda durur ve yan yana görünüm açılır.
    private var isWide: Bool { width >= 860 }

    private var directory: String { repository ?? session.map { store.gitDirectory(of: $0, in: project) } ?? project.path }
    private var worktree: (path: String, branch: String)? {
        guard let path = session?.worktreePath, let branch = session?.branch, store.movedDirectories[session?.id ?? UUID()] == nil else { return nil }
        return (path, branch)
    }
    /// Klasör ya da oturum durumu değişince (örneğin Claude bir turu bitirince) liste yenilenir.
    private var refreshKey: String {
        "\(directory)|\(session.map { "\($0.id)\(store.status(of: $0.id))" } ?? "")|\(kind)|\(turnID ?? 0)|\(sessionTurns.last?.id ?? 0)"
    }

    private func reload() async {
        let wanted = requestedScope
        await model.refresh(directory: directory, scope: wanted)
        guard !Task.isCancelled, wanted == requestedScope else { return }
        // İstenen kapsam artık yoksa (tur listeden düştü, dalın karşılaştırma noktası bulunamadı) seçim de gösterilene döner.
        if model.scope == .uncommitted, kind != .uncommitted { kind = .uncommitted }
    }

    /// Panelin dışında yapılan git işlemlerinden (checkout, commit, pull, stash…) sonra da liste yenilenir. Panel kendi
    /// klasörünü izler: alt depolarda ve ayrı pencerede alt çubuğun baktığı klasör başkadır.
    private func follow() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            guard !isBusy, await model.isStale(), !isBusy else { continue }
            await reload()
        }
    }

    private func label(for turn: Turn) -> String {
        turn.id == sessionTurns.last?.id ? String(localized: "Son tur · \(time(of: turn))") : String(localized: "Tur \(turn.id) · \(time(of: turn))")
    }

    private func time(of turn: Turn) -> String { turn.date.formatted(date: .omitted, time: .shortened) }

    /// Genişletilmiş panelde solda kapsam ve dosyalar, sağda bütün farklar alt alta durur.
    private var isStacked: Bool { isExpanded && isWide }

    var body: some View {
        let files = model.changeSet.files
        VStack(spacing: 0) {
            if isStacked, model.changeSet.isRepository, !files.isEmpty {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        header
                        scopeBar
                        Divider()
                        fileList(files)
                    }
                    .frame(width: 380)
                    Divider()
                    stackedPages(files)
                }
            } else {
                header
                if model.changeSet.isRepository {
                    scopeBar
                    Divider()
                } else {
                    Divider()
                }
                if !model.changeSet.isRepository {
                    ContentUnavailableView {
                        Label { Text(model.isLoading ? "Okunuyor…" : "Git reposu bulunamadı") } icon: { Glyph("folder", 32) }
                    } description: {
                        Text(directory.abbreviatingHome).lineLimit(2).truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if files.isEmpty {
                    emptyState
                } else if isWide {
                    HStack(spacing: 0) {
                        fileList(files).frame(width: 320)
                        Divider()
                        filePage(files)
                    }
                } else {
                    VStack(spacing: 0) {
                        fileList(files).frame(height: min(CGFloat(files.count) * 28 + 44, max(100, min(212, height * 0.3))))
                        Divider()
                        filePage(files)
                    }
                }
            }
            if let text = model.errorMessage ?? notice {
                Divider()
                HStack(spacing: 8) {
                    Text(text)
                        .font(.caption)
                        .foregroundStyle(model.errorMessage == nil ? Color.secondary : Surface.removed)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if store.preferences.recordsClaudeTurns, let undone, undone.directory == directory, model.errorMessage == nil {
                        Button("Geri almayı geri al") { redo(undone.tree) }
                            .controlSize(.small)
                            .disabled(isBusy || isWorking)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            if model.changeSet.isRepository {
                Divider()
                footer(files)
            }
        }
        .background(Surface.panel)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { width = $0.width; height = $0.height }
        .task(id: refreshKey) { await reload() }
        .task(id: directory) { await follow() }
        .onChange(of: model.loadCount) { didLoad?(model.uncommitted.count) }
        .onChange(of: store.requestedChanges[project.id], initial: true) { _, path in
            guard path != nil, let path = store.takeRequestedChange(for: project.id) else { return }
            kind = .uncommitted
            model.selectedPath = path
        }
        .onChange(of: directory) { expireUndo() }
        .onChange(of: model.stamp?.head) { expireUndo() }
        .onChange(of: isWorking) { if isWorking { expireUndo() } }
        // PR durumu ağdan sorulur; yalnızca klasör ya da dal değişince ve Claude bir turu bitirince yenilenir.
        .task(id: "\(directory)|\(model.changeSet.branch ?? "")|\(isWorking)") {
            pullRequest = model.changeSet.branch == nil ? nil : await GitHubService.pullRequest(in: directory)
        }
        // Geliştirme yardımı: `-lastturn` yeni tur kaydedilince onu seçer.
        .onChange(of: sessionTurns.last?.id) { _, id in
            if ProcessInfo.processInfo.arguments.contains("-lastturn") { select(turn: id) }
        }
        .sheet(isPresented: $isCommitting) { commitSheet(files) }
        .sheet(isPresented: $isOpeningPullRequest) { pullRequestSheet }
        .confirmationDialog(confirmationTitle, isPresented: Binding { confirmation != nil } set: { if !$0 { confirmation = nil } }, presenting: confirmation) { kind in
            switch kind {
            case .merge: Button("Merge") { perform(kind) }
            case .removeWorktree: Button("Remove worktree", role: .destructive) { perform(kind) }
            case .undoTurn: Button("Geri al", role: .destructive) { perform(kind) }
            }
        } message: { kind in
            switch kind {
            case .undoTurn: Text("Dosyalar bu istemden önceki haline döner: o andan beri değişen dosyalar eski içeriğine gelir, sonradan eklenenler silinir. Bu arada elle yaptığın değişiklikler de geri alınır. Commit'lere ve branch'lere dokunulmaz; hemen ardından \"Geri almayı geri al\" ile vazgeçebilirsin.")
            case .merge: Text("\(worktree?.branch ?? "") branch'i \(project.path) klasöründeki branch'e merge edilir. Conflict çıkarsa merge geri alınır.")
            case .removeWorktree: Text("\(worktree?.path ?? "") klasörü kaldırılır ve sekme kapanır. \(worktree?.branch ?? "") branch'i ve commit'leri silinmez.")
            }
        }
    }

    // MARK: Başlık ve kapsam

    private var header: some View {
        HStack(spacing: 8) {
            Label("Değişiklikler", image: "kp-changes")
                .font(.headline).lineLimit(1).layoutPriority(1)
            if worktree != nil { chip("worktree", symbol: "square.on.square").lineLimit(1) }
            Spacer(minLength: 0)
            if isStacked { layoutPicker }
            Button {
                Task {
                    await reload()
                    pullRequest = await GitHubService.pullRequest(in: directory)
                }
            } label: { Glyph("refresh", 15) }
                .help("Değişiklikleri yeniden oku")
                .accessibilityLabel("Yenile")
        }
        .font(.callout)
        .padding(10)
    }

    private var layoutPicker: some View {
        Picker("Fark görünümü", selection: $isSideBySide) {
            Text("Yan yana").tag(true)
            Text("Tek sütun").tag(false)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    private var scopeBar: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 2) {
                scopeButton(.uncommitted, String(localized: "Commit edilmemiş"), count: model.uncommitted.count,
                            help: String(localized: "Son commit'ten beri değişen dosyalar"))
                scopeButton(.branch, model.base?.isUnpushed == true ? String(localized: "Push edilmemiş") : String(localized: "Bu branch'in tamamı"), count: model.base == nil ? nil : model.branchCount,
                            help: branchHelp)
                    .disabled(model.base == nil)
                scopeButton(.turn, String(localized: "Tek tur"), count: nil, help: turnHelp)
                    .disabled(sessionTurns.isEmpty)
            }
            .padding(2)
            .background(Surface.terminal, in: .rect(cornerRadius: 9))
            .frame(maxWidth: 600)
            HStack(alignment: .top, spacing: 8) {
                Glyph("branch", 15).foregroundStyle(Surface.accent).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    scopeSentence.fixedSize(horizontal: false, vertical: true)
                    if !isShort { Text(scopeNote).font(.caption).foregroundStyle(Surface.muted).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if kind == .turn {
                    Picker("Tur", selection: $turnID) {
                        ForEach(sessionTurns.reversed()) { turn in Text(label(for: turn)).tag(Int?.some(turn.id)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.bottom, 11)
    }

    private var branchHelp: String {
        guard let base = model.base else { return String(localized: "Karşılaştırılacak bir ana branch ya da remote bulunamadı") }
        return base.isUnpushed ? String(localized: "\(base.name) branch'ine henüz push edilmeyen her şey") : String(localized: "\(base.name) branch'inden ayrıldığından beri değişen her şey")
    }

    private var turnHelp: String {
        if !store.preferences.recordsClaudeTurns { return String(localized: "Tur kaydı kapalı. Ayarlar › Genel'den açabilirsin.") }
        return sessionTurns.isEmpty ? String(localized: "Bu sekmede henüz kaydedilmiş tur yok") : String(localized: "Yalnızca bir istemden sonra değişenler")
    }

    private func scopeButton(_ value: ScopeKind, _ title: String, count: Int?, help: String) -> some View {
        Button {
            if value == .turn { select(turn: turnID ?? sessionTurns.last?.id) } else { kind = value }
        } label: {
            HStack(spacing: 6) {
                Text(title).fontWeight(kind == value ? .semibold : .regular)
                if let count, width >= 400 { Text("\(count)").font(.caption).monospacedDigit().foregroundStyle(Surface.muted) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .foregroundStyle(kind == value ? Color.primary : Surface.muted)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 27)
            .background(kind == value ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(kind == value ? .isSelected : [])
    }

    private func select(turn id: Int?) {
        guard let turn = sessionTurns.first(where: { $0.id == id }) ?? sessionTurns.last else { return }
        turnID = turn.id
        kind = .turn
    }

    /// Hangi dalın hangi aralığına bakıldığını söyleyen cümle.
    private var scopeSentence: Text {
        let range = switch model.scope {
        case .uncommitted: String(localized: "son commit'ten beri değişenler.")
        case .branch where model.base?.isUnpushed == true: String(localized: "\(model.base?.name ?? "") branch'ine henüz push edilmeyen her şey.")
        case .branch: String(localized: "\(model.base?.name ?? "") branch'inden ayrıldığından beri değişen her şey.")
        case .turn: String(localized: "saat \(shownTurn.map(time) ?? "") isteminden sonra değişenler.")
        }
        guard let branch = model.changeSet.branch else { return Text("Seçili branch yok (detached HEAD); \(range)") }
        return Text("\(Text(branch).fontWeight(.semibold).foregroundStyle(Surface.accent)) branch'inde, \(range)")
    }

    private var scopeNote: String {
        switch model.scope {
        case .uncommitted: String(localized: "Bu branch'te commit edilmiş olanlar ve diğer branch'ler burada görünmez.")
        case .branch: String(localized: "Commit edilenler ve edilmeyenler birlikte. Diğer branch'ler burada görünmez.")
        case .turn: String(localized: "Öteki turlar ve diğer branch'ler burada görünmez.")
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        let isUnpushed = model.base?.isUnpushed == true
        ContentUnavailableView {
            Label {
                Text(model.scope == .uncommitted ? "Commit edilmemiş değişiklik yok" : model.scope == .branch ? (isUnpushed ? "Push edilmemiş değişiklik yok" : "Bu branch'te değişiklik yok") : "Bu turda hiçbir dosya değişmedi")
            } icon: { Glyph("done", 32).foregroundStyle(Surface.done) }
        } description: {
            if model.scope == .uncommitted {
                Text(model.branchCount == 0 ? "Dosyalar son commit ile aynı."
                    : isUnpushed ? "Dosyalar son commit ile aynı. Commit edilmiş ama henüz push edilmemiş \(model.branchCount) dosya var."
                    : "Dosyalar son commit ile aynı. Bu branch'te daha önce commit edilmiş \(model.branchCount) dosya var.")
            }
        } actions: {
            if model.scope == .uncommitted, model.branchCount > 0 {
                Button(isUnpushed ? "Push edilmemişleri göster" : "Bu branch'in tamamını göster") { kind = .branch }.buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Dosyalar

    private func markKey(_ file: ChangedFile) -> String {
        let scope = switch model.scope {
        case .uncommitted: "yeni"
        case .branch: "dal"
        case .turn(let id, _, _): "\(session?.id.uuidString ?? "")#\(id)"
        }
        return "\(directory)|\(model.changeSet.branch ?? "")|\(scope)|\(file.path)"
    }

    private func stamp(_ file: ChangedFile) -> String {
        // Bitmiş turun içeriği artık değişmez.
        if case .turn(_, _, .some) = model.scope { return "bitti" }
        return model.stamps[file.path] ?? ""
    }

    private func isSeen(_ file: ChangedFile) -> Bool { marks.contains(markKey(file), stamp: stamp(file)) }

    private func fileList(_ files: [ChangedFile]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("\(files.count) dosya · \(files.count(where: isSeen)) incelendi").foregroundStyle(Surface.muted)
                Spacer(minLength: 4)
                let added = files.compactMap(\.added).reduce(0, +), removed = files.compactMap(\.removed).reduce(0, +)
                if added > 0 { Text("+\(added)").foregroundStyle(Surface.done) }
                if removed > 0 { Text("−\(removed)").foregroundStyle(Surface.removed) }
            }
            .font(.caption)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 16)
            .padding(.top, 9)
            .padding(.bottom, 3)
            ScrollViewReader { reader in
                List(selection: Binding { model.selectedPath } set: { if let path = $0 { model.selectedPath = path } }) {
                    ForEach(files) { file in
                        fileRow(file).tag(file.path).id(file.path).listRowSeparator(.hidden)
                    }
                }
                .environment(\.defaultMinListRowHeight, 28)
                .scrollContentBackground(.hidden)
                .onChange(of: model.selectedPath) { _, path in
                    if let path { reader.scrollTo(path) }
                }
            }
        }
    }

    private func fileRow(_ file: ChangedFile) -> some View {
        HStack(spacing: 8) {
            if model.scope == .uncommitted {
                Toggle("\(file.name) dosyasını commit'e kat", isOn: Binding { !excluded.contains(file.path) } set: { isOn in
                    if isOn { excluded.remove(file.path) } else { excluded.insert(file.path) }
                })
                .toggleStyle(.checkbox)
                .labelsHidden()
                .help("Bu dosyayı commit'e kat")
            }
            Text(file.change.title)
                .font(.caption)
                .foregroundStyle(file.change.tint)
                .frame(width: 48, alignment: .leading)
            Text(file.name).font(.callout).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            Text(file.folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            Spacer(minLength: 0)
            if model.scope == .branch, width >= 440, !isWide {
                Text(model.uncommitted.contains { $0.path == file.path } ? "commit edilmedi" : "commit edildi")
                    .font(.caption).foregroundStyle(.secondary).fixedSize()
            }
            if isSeen(file) {
                Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(Surface.accent).accessibilityLabel("İncelendi")
            }
            HStack(spacing: 6) {
                if let added = file.added, added > 0 { Text("+\(added)").foregroundStyle(Surface.done) }
                if let removed = file.removed, removed > 0 { Text("−\(removed)").foregroundStyle(Surface.removed) }
            }
            .font(.caption)
            .monospacedDigit()
            .fixedSize()
        }
        .help(file.oldPath.map { "\($0) → \(file.path)" } ?? file.path)
        .contextMenu {
            if let openFile { Button("Dosyayı aç") { openFile(directory + "/" + file.path, nil) }.disabled(file.change == .deleted) }
        }
    }

    @ViewBuilder
    private func filePage(_ files: [ChangedFile]) -> some View {
        if let index = model.selectedIndex {
            let file = files[index]
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(file.name).font(.title3.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                        Text(summary(of: file)).font(.caption).foregroundStyle(Surface.muted).lineLimit(1).truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(file.path)
                    if let openFile, file.change != .deleted {
                        Button {
                            let first = model.page?.path == file.path ? model.page?.sections.first?.rows.first { $0.kind != .context }.flatMap(\.new) : nil
                            openFile(directory + "/" + file.path, first)
                        } label: { Glyph("files", 15).frame(width: 26, height: 24).contentShape(.rect) }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("Dosyayı Dosyalar panelinde ilk değişen satırında aç")
                            .accessibilityLabel("Dosyayı aç")
                    }
                    if isWide { layoutPicker }
                    HStack(spacing: 4) {
                        pageButton("chevron.left", String(localized: "Önceki dosya")) { model.selectedPath = files[(index + files.count - 1) % files.count].path }
                        Text("\(index + 1) / \(files.count)").font(.caption).monospacedDigit().fixedSize()
                        pageButton("chevron.right", String(localized: "Sonraki dosya")) { model.selectedPath = files[(index + 1) % files.count].path }
                    }
                    .disabled(files.count < 2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                Divider()
                DiffPageView(file: file, page: model.page, isSplit: isWide && isSideBySide, canSend: store.activeSession != nil) {
                    await model.content(of: file.path)
                } send: { text in
                    store.requestInput(String(localized: "`\(file.path)` dosyasındaki şu satır hakkında:\n\(text)\n"))
                }
                Divider()
                reviewBar(files, index: index)
            }
        } else {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func stackedPages(_ files: [ChangedFile]) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(files) { file in
                        StackedDiff(file: file, summary: summary(of: file), stamp: "\(model.loadCount)|\(stamp(file))", isSeen: Binding { isSeen(file) } set: { isOn in
                            marks.set(markKey(file), stamp: isOn ? stamp(file) : nil)
                        }, isSplit: isSideBySide, model: model, store: store)
                        .id(file.path)
                    }
                }
            }
            .background(Surface.terminal)
            .onChange(of: model.selectedPath) { _, path in
                if let path { reader.scrollTo(path, anchor: .top) }
            }
        }
    }

    private func pageButton(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 22, height: 22).contentShape(.rect) }
            .buttonStyle(.borderless)
            .accessibilityLabel(title)
            .help(title)
    }

    private func summary(of file: ChangedFile) -> String {
        var parts = [file.folder, file.oldPath.map { String(localized: "\($0) yolundan taşındı") } ?? file.change.title.lowercased(with: AppLanguage.locale)]
        if let added = file.added, added > 0 { parts.append(String(localized: "\(added) satır eklendi")) }
        if let removed = file.removed, removed > 0 { parts.append(String(localized: "\(removed) satır silindi")) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Dosyayı incelendi sayar ve sıradaki incelenmemiş dosyaya geçer.
    private func reviewBar(_ files: [ChangedFile], index: Int) -> some View {
        let file = files[index]
        let next = (files[(index + 1)...] + files[..<index]).first { !isSeen($0) }
        let seen = isSeen(file)
        return HStack {
            Spacer(minLength: 0)
            Button {
                if let next {
                    marks.set(markKey(file), stamp: stamp(file))
                    model.selectedPath = next.path
                } else {
                    marks.set(markKey(file), stamp: seen ? nil : stamp(file))
                }
            } label: {
                Label(next.map { seen ? "Sonraki: \($0.name)" : "İncelendi, sonraki: \($0.name)" } ?? (seen ? "İncelenmedi olarak işaretle" : "İncelendi olarak işaretle"),
                      systemImage: seen ? (next == nil ? "arrow.uturn.backward" : "arrow.right") : "checkmark")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Surface.terminal)
    }

    // MARK: Alt çubuk

    private func footer(_ files: [ChangedFile]) -> some View {
        HStack(spacing: 8) {
            if model.scope == .uncommitted {
                let chosen = files.count { !excluded.contains($0.path) }
                Button("Commit…") {
                    message = ""
                    isCommitting = true
                }
                .buttonStyle(.borderedProminent)
                .disabled(chosen == 0 || isBusy)
                if !files.isEmpty {
                    Text(chosen == files.count ? "bütün dosyalar" : "\(chosen) / \(files.count) dosya")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else if let turn = shownTurn {
                let isLast = turn.id == sessionTurns.last?.id
                Button(isLast ? "Bu turu geri al…" : "Bu tura kadar geri al…", role: .destructive) { confirmation = .undoTurn }
                    .disabled(files.isEmpty && isLast || isBusy || isWorking)
                    .help(isWorking ? "Claude çalışırken geri alınmaz" : "Dosyaları bu istemden önceki haline döndürür")
            }
            Spacer(minLength: 0)
            if worktree != nil, shownTurn == nil {
                let isClean = model.uncommitted.isEmpty
                Button("Merge into main branch…") { confirmation = .merge }
                    .disabled(!isClean || isBusy)
                    .help(isClean ? "Bu branch'i proje klasöründeki branch'e merge eder" : "Önce değişiklikleri commit et")
                Button("Remove worktree…", role: .destructive) { confirmation = .removeWorktree }
                    .disabled(!isClean || isBusy)
                    .help(isClean ? "Klasörü kaldırır; branch silinmez" : "Commit edilmemiş değişiklik varken kaldırılmaz")
            }
            pullRequestControl
        }
        .padding(10)
    }

    private var confirmationTitle: String {
        switch confirmation {
        case .merge: String(localized: "Branch merge edilsin mi?")
        case .removeWorktree: String(localized: "Worktree kaldırılsın mı?")
        case .undoTurn: String(localized: "Bu turdaki değişiklikler geri alınsın mı?")
        case nil: ""
        }
    }

    /// Dalın pull request'i varsa durumunu, yoksa açma düğmesini gösterir. Ana dalda gösterilmez.
    @ViewBuilder
    private var pullRequestControl: some View {
        if let branch = model.changeSet.branch, !["main", "master"].contains(branch) {
            if let pullRequest, let url = URL(string: pullRequest.url) {
                Link(destination: url) {
                    Label("PR #\(pullRequest.number) · \(pullRequest.checksLabel)",
                          systemImage: pullRequest.failed > 0 ? "xmark.circle.fill" : pullRequest.pending > 0 ? "clock" : "checkmark.circle.fill")
                }
                .foregroundStyle(pullRequest.failed > 0 ? Color.red : Color.accentColor)
                .help("Pull request'i tarayıcıda aç")
            } else {
                Button("Open PR…") {
                    pullRequestTitle = ""
                    pullRequestBody = ""
                    isOpeningPullRequest = true
                }
                .disabled(isBusy)
                .help("Branch'i origin'e push eder ve GitHub'da pull request açar (gh gerekir)")
            }
        }
    }

    private var pullRequestSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Open pull request").font(.headline)
            let branch = model.changeSet.branch ?? ""
            Text(model.uncommitted.isEmpty
                ? "\(branch) branch'i origin'e push edilir ve GitHub'da pull request açılır. Yalnızca commit edilmiş değişiklikler gider. GitHub'ın `gh` aracı ve onun girişi kullanılır."
                : "\(branch) branch'i origin'e push edilir ve GitHub'da pull request açılır. Yalnızca commit edilmiş değişiklikler gider; commit edilmemiş \(model.uncommitted.count) dosya gitmez. GitHub'ın `gh` aracı ve onun girişi kullanılır.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Başlık", text: $pullRequestTitle)
                .textFieldStyle(.roundedBorder)
            TextField("Açıklama (isteğe bağlı)", text: $pullRequestBody, axis: .vertical)
                .lineLimit(4...10)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) { isOpeningPullRequest = false }
                Button("Push and open PR") {
                    isOpeningPullRequest = false
                    let title = pullRequestTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    let body = pullRequestBody
                    let branch = model.changeSet.branch ?? ""
                    let directory = directory
                    run("Pull request", String(localized: "Pull request açılıyor…"), String(localized: "Pull request açıldı.")) { () async throws(GitFailure) in
                        try await GitService.requireBranch(branch, in: directory)
                        let url = try await GitHubService.createPullRequest(title: title, body: body, branch: branch, in: directory)
                        notice = String(localized: "Pull request açıldı: \(url)")
                        pullRequest = await GitHubService.pullRequest(in: directory)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(pullRequestTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    /// Geri alınan durumu yeniden kurar.
    private func redo(_ tree: String) {
        let directory = directory
        run("Redo", String(localized: "Geri getiriliyor…"), String(localized: "Geri alma iptal edildi; dosyalar önceki haline döndü.")) { () async throws(GitFailure) in
            guard let current = await GitService.snapshot(in: directory) else {
                throw GitFailure(message: String(localized: "Şu anki durum okunamadı; hiçbir şey değiştirilmedi."))
            }
            try await GitService.restore(to: tree, from: current, in: directory)
            undone = nil
        }
    }

    /// Geri almanın üstüne yeni iş geldi (yeni tur, commit, başka dal ya da klasör): artık "geri almayı geri al" o işi de silerdi.
    private func expireUndo() {
        undone = nil
    }

    private func chip(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption.monospaced())
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
    }

    private func commitSheet(_ files: [ChangedFile]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Commit").font(.headline)
            let chosen = files.filter { !excluded.contains($0.path) }
            let branch = model.changeSet.branch ?? String(localized: "geçerli")
            Text(chosen.count == files.count
                ? "\(files.count) dosyadaki bütün değişiklikler \(branch) branch'ine commit edilir."
                : "Seçili \(chosen.count) dosya \(branch) branch'ine commit edilir; diğer \(files.count - chosen.count) dosya olduğu gibi kalır.")
                .foregroundStyle(.secondary)
            TextField("Commit iletisi", text: $message, axis: .vertical)
                .lineLimit(3...8)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) { isCommitting = false }
                Button("Commit") {
                    isCommitting = false
                    let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
                    let chosen = files.filter { !excluded.contains($0.path) }.map(\.path)
                    let all = chosen.count == files.count
                    let branch = model.changeSet.branch
                    expireUndo()
                    run("Commit", String(localized: "Commit ediliyor…"), String(localized: "Commit edildi.")) { () async throws(GitFailure) in
                        try await GitService.requireBranch(branch, in: directory)
                        if all {
                            try await GitService.commitAll(message: text, in: directory)
                        } else {
                            try await GitService.commit(message: text, files: chosen, in: directory)
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func perform(_ kind: Confirmation) {
        if kind == .undoTurn {
            guard let session, case .turn(let turnID, let from, _) = model.scope, turns.range(of: turnID, in: session.id)?.from == from else { return }
            let directory = directory
            run("Undo", String(localized: "Geri alınıyor…"), String(localized: "Geri alındı.")) { () async throws(GitFailure) in
                // Önce şu anki durum kaydedilir: hem neyin değiştiğini bilmek hem de vazgeçebilmek için.
                guard let current = await GitService.snapshot(in: directory) else {
                    throw GitFailure(message: String(localized: "Şu anki durum kaydedilemedi; hiçbir şey değiştirilmedi."))
                }
                try await GitService.restore(to: from, from: current, in: directory)
                undone = (current, directory)
                turns.truncate(session.id, from: turnID)
                self.turnID = nil
                self.kind = .uncommitted
            }
            return
        }
        guard let worktree, let session else { return }
        switch kind {
        case .undoTurn: break
        case .merge:
            run("Merge", String(localized: "Merge ediliyor…"), String(localized: "\(worktree.branch) merge edildi.")) { () async throws(GitFailure) in try await GitService.merge(branch: worktree.branch, into: project.path) }
        case .removeWorktree:
            // Sekmenin süreci klasörün içinde çalışır; önce sekme kapanır.
            store.closeSession(session.id)
            Task {
                do throws(GitFailure) {
                    try await GitService.removeWorktree(at: worktree.path, repository: project.path)
                } catch {
                    store.errorMessage = String(localized: "Worktree kaldırılamadı: \(error.message)\nKlasör yerinde duruyor: \(worktree.path)")
                }
            }
        }
    }

    /// Git sekmesindeki işlemlerle aynı kilitten geçer: pull ya da rebase sürerken altında commit atılmaz. Sonuç bu panelde yazar.
    private func run(_ name: String, _ title: String, _ success: String, _ operation: @escaping () async throws(GitFailure) -> Void) {
        isBusy = true
        notice = nil
        model.errorMessage = nil
        Task {
            await GitCenter.shared.run(name, title, in: directory) { _ in
                do throws(GitFailure) {
                    try await operation()
                    // İşlem kendi iletisini yazdıysa o kalır.
                    if notice == nil { notice = success }
                } catch {
                    notice = nil
                    model.errorMessage = error.message
                }
                return nil
            }
            isBusy = false
            await reload()
        }
    }
}

/// Genişletilmiş paneldeki bir dosya: başlığı ve farkının tamamı.
private struct StackedDiff: View {
    let file: ChangedFile
    let summary: String
    /// Dosyanın içeriği ya da kapsam değişince yeniden okunur.
    let stamp: String
    @Binding var isSeen: Bool
    let isSplit: Bool
    let model: ChangesModel
    let store: WorkspaceStore
    @State private var page: DiffPage?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(file.name).font(.headline).lineLimit(1)
                Text(summary).font(.caption).foregroundStyle(Surface.muted).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Toggle("İncelendi", isOn: $isSeen).toggleStyle(.checkbox).font(.caption)
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(Surface.panel)
            .overlay(alignment: .bottom) { Divider() }
            .help(file.path)
            DiffPageView(file: file, page: page, isSplit: isSplit, canSend: store.activeSession != nil, scrolls: false) {
                await model.content(of: file.path)
            } send: { text in
                store.requestInput(String(localized: "`\(file.path)` dosyasındaki şu satır hakkında:\n\(text)\n"))
            }
            .frame(minHeight: 60)
            Divider()
        }
        .task(id: stamp) {
            let loaded = await model.page(for: file)
            if !Task.isCancelled { page = loaded }
        }
    }
}
