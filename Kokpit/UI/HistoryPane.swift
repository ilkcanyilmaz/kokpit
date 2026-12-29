import SwiftUI

/// Git geçmişi: solda dallar ve etiketler, ortada commit grafiği, sağda seçili commit'in ayrıntısı. İşlemler sağ tık menülerindedir;
/// sonuçları `GitCenter` bildirir.
struct HistoryPane: View {
    let store: WorkspaceStore
    let project: Project
    let directory: String
    /// Alt çubuğun gördüğü dal ve dosya değişiklikleri; artınca liste yenilenir.
    let revision: Int
    @State private var model = HistoryModel(center: .shared)
    @State private var commitMessage = ""
    @State private var excluded: Set<String> = []
    @FocusState private var listFocused: Bool
    @State private var confirmsAbort = false
    @State private var dialog: Dialog?
    @State private var mergeFile: MergeFile?
    @State private var asksStash = false
    @State private var stashMessage = ""
    @State private var tagTarget: TagTarget?
    @State private var tagName = ""
    @State private var tagMessage = ""
    @State private var confirmation: Confirmation?

    /// Etiketin ekleneceği yer; `commit` yoksa HEAD.
    private struct TagTarget: Identifiable {
        var commit: GitCommit?
        var id: String { commit?.id ?? "HEAD" }
    }

    private var center: GitCenter { model.center }
    /// Bu çalışma kopyasında, hangi sekmede olursa olsun, bir Claude çalışıyor.
    private var isWorking: Bool { store.isClaudeWorking(in: directory) }
    /// Dosyaları değiştiren işlemler: Claude çalışırken, başka bir git işlemi sürerken ve conflict varken kapalıdır.
    private var isBlocked: Bool { isWorking || model.isBusy || model.conflict != nil }

    private enum Dialog: Identifiable {
        case newBranch(GitStart), rename(GitRef), diff(GitRef)

        var id: String {
            switch self {
            case .newBranch(let start): "yeni-\(start.revision)"
            case .rename(let ref): "ad-\(ref.full)"
            case .diff(let ref): "fark-\(ref.full)"
            }
        }
    }

    /// Onay isteyen stash, etiket ve çalışma kopyası işlemleri.
    private enum Confirmation: Identifiable {
        case dropStash(GitStash), deleteTag(GitRef), pushTag(GitRef), removeWorktree(GitWorktree)
        case rebase(onto: GitRef, head: String, count: Int)

        var id: String {
            switch self {
            case .dropStash(let stash): "stash-\(stash.id)"
            case .deleteTag(let ref): "sil-\(ref.full)"
            case .pushTag(let ref): "gonder-\(ref.full)"
            case .removeWorktree(let tree): "kopya-\(tree.path)"
            case .rebase(let ref, _, _): "rebase-\(ref.full)"
            }
        }

        var title: String {
            switch self {
            case .dropStash: String(localized: "Stash silinsin mi?")
            case .deleteTag(let ref): String(localized: "'\(ref.name)' silinsin mi?")
            case .pushTag(let ref): String(localized: "'\(ref.name)' remote'a push edilsin mi?")
            case .removeWorktree: String(localized: "Worktree kaldırılsın mı?")
            case .rebase(let ref, let head, _): String(localized: "'\(head)', '\(ref.name)' üzerine rebase edilsin mi?")
            }
        }

        var action: String {
            switch self {
            case .dropStash: String(localized: "Drop stash")
            case .deleteTag: String(localized: "Delete tag")
            case .pushTag: String(localized: "Push")
            case .removeWorktree: String(localized: "Remove worktree")
            case .rebase: String(localized: "Rebase")
            }
        }

        var message: String {
            switch self {
            case .dropStash(let stash): String(localized: "\(stash.title)\n\nStash'teki değişiklikler listeden kalkar. Sonuç iletisindeki komutla bir süre geri getirilebilir.")
            case .deleteTag(let ref): String(localized: "\(ref.name) tag'i yalnızca bu Mac'ten silinir; remote'taki tag'e dokunulmaz. Gösterdiği commit silinmez.")
            case .pushTag(let ref): String(localized: "\(ref.name) tag'i remote'a push edilir ve repoyu kullanan herkes görür. Push edilmiş tag'i geri almak zordur.")
            case .removeWorktree(let tree):
                tree.branch.map { String(localized: "\(tree.path) klasörü kaldırılır. \($0) branch'i silinmez. Klasörde commit edilmemiş değişiklik varsa git kaldırmayı reddeder.") }
                    ?? String(localized: "\(tree.path) klasörü kaldırılır. Commit'leri silinmez. Klasörde commit edilmemiş değişiklik varsa git kaldırmayı reddeder.")
            case .rebase(let ref, _, let count): String(localized: "\(count) commit \(ref.name) branch'inin ucuna yeniden yazılır, hash'leri değişir. Hiçbiri push edilmemiş. Conflict çıkarsa conflict bölümünde çözersin ya da abort edersin.")
            }
        }

        var isDestructive: Bool {
            switch self {
            case .pushTag, .rebase: false
            case .dropStash, .deleteTag, .removeWorktree: true
            }
        }
    }

    /// Çalışma kopyalarını birbirinden ayırmak için sırayla verilen renkler; ana klasör hep ilk renktir.
    private static let worktreeTints: [Color] = [.blue, .orange, .purple, .green, .pink, .teal, .yellow, .red]

    private func tint(of tree: GitWorktree) -> Color {
        Self.worktreeTints[(model.worktrees.firstIndex(of: tree) ?? 0) % Self.worktreeTints.count]
    }

    private struct MergeFile: Identifiable {
        var path: String
        var id: String { path }
    }
    /// Dal ağacında açık olan grupların ve klasörlerin anahtarları.
    @State private var expanded: Set<String> = []
    /// Açık klasörlerin hangi depo için yüklendiği; depo değişince yeniden yüklenir.
    @State private var expandedFor: String?
    @State private var refFilter = ""
    @AppStorage("historyRefWidth") private var refWidth = 200.0
    @AppStorage("historyDetailWidth") private var detailWidth = 310.0

    private enum CompactPane: String, CaseIterable {
        case branches, commits, detail

        var label: LocalizedStringKey {
            switch self {
            case .branches: "Branches"
            case .commits: "Commits"
            case .detail: "Commit"
            }
        }
    }

    @State private var compactPane = CompactPane.commits

    private static let rowHeight: CGFloat = 27
    private static let laneWidth: CGFloat = 10

    var body: some View {
        historyWithAlerts
            .confirmationDialog(confirmation?.title ?? "", isPresented: showsConfirmation, presenting: confirmation) { item in
                Button(item.action, role: item.isDestructive ? .destructive : nil) {
                    Task { await perform(item) }
                }
            } message: { item in
                Text(item.message)
            }
            .sheet(item: $dialog) { sheet(for: $0) }
    }

    @ViewBuilder
    private func sheet(for dialog: Dialog) -> some View {
        switch dialog {
        case .newBranch(let start):
            NewBranchSheet(start: start, existing: model.refs, canCheckout: !isBlocked) { name, checksOut in
                Task { await model.createBranch(name, from: start, checksOut: checksOut) }
            }
        case .rename(let ref):
            RenameBranchSheet(ref: ref, existing: model.refs) { name in Task { await model.rename(ref, to: name) } }
        case .diff(let ref):
            WorkingTreeDiffSheet(ref: ref, directory: directory, canSend: store.activeSession != nil) { store.requestInput($0) }
        }
    }

    private var showsConfirmation: Binding<Bool> {
        Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } })
    }

    private func perform(_ item: Confirmation) async {
        switch item {
        case .dropStash(let stash): await model.dropStash(stash)
        case .deleteTag(let ref): await model.deleteTag(ref)
        case .pushTag(let ref): await model.pushTag(ref)
        case .removeWorktree(let tree): await model.removeWorktree(tree)
        case .rebase(let ref, _, _): await model.rebase(onto: ref)
        }
    }

    private var historyContent: some View {
        Group {
            if model.isRepository {
                GeometryReader { geometry in
                    if geometry.size.width < 780 {
                        compactHistory
                    } else {
                        // Orta sütuna her zaman yer kalsın diye yan sütunlar pencereye göre kısılır.
                        let room = max(geometry.size.width - 300, 280)
                        let left = min(max(refWidth, 120), room * 0.5)
                        let right = min(max(detailWidth, 180), room - left)
                        HStack(spacing: 0) {
                            refList.frame(width: left)
                            WidthHandle(width: $refWidth, direction: 1, range: 120...600)
                            commitList.frame(maxWidth: .infinity, maxHeight: .infinity)
                            WidthHandle(width: $detailWidth, direction: -1, range: 180...900)
                            detailColumn.frame(width: right).frame(maxHeight: .infinity)
                        }
                    }
                }
            } else {
                ContentUnavailableView {
                    Label { Text("Git geçmişi yok") } icon: { Glyph("history", 28) }
                } description: {
                    Text("Bu klasörde bir Git reposu bulunamadı.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Surface.panel)
        // Claude bir turu bitirince yeni commit'ler görünsün diye çalışma durumu da anahtarın parçası.
        .task(id: "\(directory)|\(isWorking)|\(revision)|\(center.revision(in: directory))") {
            await model.load(directory: directory)
            openRoute()
            // Geliştirme argümanı `-firstcommit`: ilk commit'i seçer (ekran görüntüsü almak için).
            if CommandLine.arguments.contains("-firstcommit"), model.selectedID == nil { await model.select(model.commits.first?.id) }
            // Geliştirme argümanı `-mergeeditor`: çakışan ilk dosyayı birleştirme editöründe açar.
            if CommandLine.arguments.contains("-mergeeditor"), mergeFile == nil, let path = model.conflict?.files.last { mergeFile = MergeFile(path: path) }
        }
        .onChange(of: model.scope) { Task { await model.reload() } }
        // Checkout nereden yapılırsa yapılsın, eski branch'in geçmişi yerine geçilen branch gösterilir.
        .onChange(of: model.headBranch?.full) { old, new in
            if old != nil, new != nil, case .ref = model.scope { model.scope = .head }
        }
        .onChange(of: center.route) { if model.directory == directory { openRoute() } }
    }

    /// Bildirimdeki düğmenin istediği yeri açar: commit'ler, conflict'ler ya da abort onayı.
    private func openRoute() {
        guard let destination = center.takeRoute(for: directory) else { return }
        compactPane = .commits
        Task {
            switch destination {
            case .commits(let range):
                await model.show(range)
            case .conflicts, .abort:
                model.scope = .head
                await model.reload()
                if destination == .abort, model.conflict != nil { confirmsAbort = true }
            }
        }
    }

    private var historyWithDeletionDialogs: some View {
        historyContent
            .confirmationDialog("Bu commit silinsin mi?", isPresented: Binding { model.pendingDrop != nil } set: { if !$0 { model.pendingDrop = nil } },
                                presenting: model.pendingDrop) { commit in
                Button("Drop commit", role: .destructive) { Task { await model.drop(commit) } }
                Button("Vazgeç", role: .cancel) {}
            } message: { commit in
                Text("\(commit.shortID) · \(commit.subject)\n\nCommit ve getirdiği değişiklikler \(model.headBranch?.name ?? String(localized: "bu")) branch'inin geçmişinden çıkarılır; sonraki commit'ler yeniden yazılır. Sonraki commit'ler buna dayanıyorsa işlem yapılmaz.")
            }
            .confirmationDialog(model.pendingBranchDeletion.map(Self.deletionTitle) ?? "",
                                isPresented: Binding { model.pendingBranchDeletion != nil } set: { if !$0 { model.pendingBranchDeletion = nil } },
                                presenting: model.pendingBranchDeletion) { deletion in
                let isRemote = deletion.ref.kind == .remote
                Button(isRemote ? "Remote'tan sil" : (deletion.unique > 0 ? "Yine de sil" : "Delete branch"), role: .destructive) { Task { await model.deleteBranch(deletion.ref) } }
                Button("Vazgeç", role: .cancel) {}
            } message: { deletion in
                Text(Self.deletionMessage(deletion))
            }
    }

    private var historyWithAlerts: some View {
        historyWithDeletionDialogs
            .alert("Değişiklikleri stash'le", isPresented: $asksStash) {
                TextField("İleti (isteğe bağlı)", text: $stashMessage)
                Button("Stash") { Task { await model.saveStash(message: stashMessage, includeUntracked: false) } }
                Button("Stash with untracked files") { Task { await model.saveStash(message: stashMessage, includeUntracked: true) } }
                Button("Vazgeç", role: .cancel) {}
            } message: {
                Text("Commit edilmemiş değişiklikler bir kenara alınır ve working tree temizlenir. Sonradan Stashes bölümünden geri uygularsın. Git'in izlemediği (untracked) yeni dosyalar yalnızca ikinci seçenekle alınır.")
            }
            .alert(tagTarget?.commit.map { "\($0.shortID) commit'ine tag ekle" } ?? "HEAD'e tag ekle", isPresented: Binding { tagTarget != nil } set: { if !$0 { tagTarget = nil } },
                   presenting: tagTarget) { target in
                TextField("Tag adı (ör. v1.2.0)", text: $tagName)
                TextField("Açıklama (isteğe bağlı)", text: $tagMessage)
                Button("Create tag") { Task { await model.createTag(tagName, at: target.commit, message: tagMessage) } }
                    .disabled(tagName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Vazgeç", role: .cancel) {}
            } message: { target in
                Text("\(target.commit?.subject ?? String(localized: "Üzerinde olduğun commit")) tag'lenir. Açıklama yazarsan annotated tag olur. Tag yalnızca bu Mac'te oluşur; remote'a ayrıca push edersin.")
            }
    }

    /// Dar alanda sütunları sıkıştırmak yerine tek bir sütunu tam genişlikte göster.
    private var compactHistory: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Git geçmişi", selection: $compactPane) {
                    ForEach(CompactPane.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            Divider()
            switch compactPane {
            case .branches: refList
            case .commits: commitList
            case .detail: detailColumn.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: Dallar

    private var isFilteringRefs: Bool { !refFilter.trimmingCharacters(in: .whitespaces).isEmpty }

    private var refList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Glyph("search", 14).foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Branch ara", text: $refFilter, prompt: Text("Branch ya da tag"))
                    .textFieldStyle(.plain)
                if isFilteringRefs {
                    Button { refFilter = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Aramayı temizle")
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Surface.raised, in: .rect(cornerRadius: 6))
            .padding(.leading, 8)
            .padding(.trailing, 34)
            .padding(.vertical, 6)
            .overlay(alignment: .trailing) {
                Menu {
                    if let head = model.headBranch {
                        Button("New Branch from '\(head.name)'…", systemImage: "arrow.triangle.branch") { dialog = .newBranch(GitStart(head)) }
                    }
                    Button("Stash changes…", systemImage: "tray.and.arrow.down") { stashMessage = ""; asksStash = true }.disabled(isBlocked)
                    Button("New Tag on HEAD…", systemImage: "tag") { tagName = ""; tagMessage = ""; tagTarget = TagTarget(commit: nil) }
                } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.trailing, 10)
                .disabled(model.isBusy)
                .help("Branch, stash ya da tag oluştur")
                .accessibilityLabel("Branch, stash ya da tag oluştur")
            }
            if model.worktrees.count > 1, let tree = model.currentWorktree { worktreeBanner(tree) }
            List(selection: Binding<HistoryModel.Scope?>(get: { model.scope }, set: { if let scope = $0 { model.scope = scope } })) {
                if !isFilteringRefs {
                    Label("HEAD (current branch)", systemImage: "location").tag(HistoryModel.Scope.head)
                    Label("All branches", systemImage: "arrow.triangle.branch").tag(HistoryModel.Scope.all)
                }
                worktreeGroup
                refGroup(String(localized: "Local"), .local, key: "local", symbol: "arrow.triangle.branch")
                refGroup(String(localized: "Remote"), .remote, key: "remote", symbol: "arrow.triangle.branch")
                refGroup(String(localized: "Tags"), .tag, key: "tags", symbol: "tag")
                stashGroup
                if isFilteringRefs, RefTree.filter(model.refs, query: refFilter).isEmpty, matching(model.stashes.map(\.title)).isEmpty {
                    Text("Eşleşen branch ya da tag yok.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .listStyle(.sidebar)
            .environment(\.sidebarRowSize, .small)
            .scrollContentBackground(.hidden)
        }
        .onChange(of: model.refs, initial: true) { restoreExpanded() }
        .onChange(of: expanded) {
            if expandedFor == model.directory { RefTree.saveExpanded(expanded, for: model.directory) }
        }
    }

    /// Depo için saklanan açık klasörleri yükler; hiç saklanmadıysa varsayılanları kurar.
    private func matching(_ names: [String]) -> [String] {
        let query = refFilter.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? names : names.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    // MARK: Çalışma kopyaları

    /// Panelin hangi çalışma kopyasına baktığını her zaman gösteren şerit (depoda birden fazla kopya varsa).
    private func worktreeBanner(_ tree: GitWorktree) -> some View {
        let color = tint(of: tree)
        return HStack(spacing: 6) {
            Image(systemName: tree.isMain ? "house.fill" : "square.on.square.fill").foregroundStyle(color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(tree.isMain ? "Main worktree" : "Worktree").font(.caption2).foregroundStyle(.secondary)
                Text(tree.name).font(.caption.weight(.semibold)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.16), in: .rect(cornerRadius: 6))
        .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 3).padding(.vertical, 3) }
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
        .help(tree.path)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(tree.isMain
            ? String(localized: "Şu an bakılan: main worktree \(tree.name)")
            : String(localized: "Şu an bakılan: worktree \(tree.name)"))
    }

    @ViewBuilder
    private var worktreeGroup: some View {
        let trees = model.worktrees.filter { tree in
            !matching([tree.name, tree.branch ?? ""]).isEmpty
        }
        if model.worktrees.count > 1, !trees.isEmpty {
            DisclosureGroup(isExpanded: isExpanded("worktrees")) {
                ForEach(trees) { worktreeRow($0) }
            } label: {
                Text("Worktrees").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
    }

    private func worktreeRow(_ tree: GitWorktree) -> some View {
        let color = tint(of: tree)
        return HStack(spacing: 6) {
            Image(systemName: tree.isMain ? "house.fill" : "square.on.square.fill").foregroundStyle(color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(tree.name).lineLimit(1).truncationMode(.middle)
                Text(tree.isPrunable ? String(localized: "klasör yok") : (tree.branch ?? String(localized: "detached · \(tree.head.prefix(7))")))
                    .font(.caption2)
                    .foregroundStyle(tree.isPrunable ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if tree.isLocked { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary).accessibilityLabel("Kilitli") }
            if tree.isCurrent {
                Text("current").font(.caption2.weight(.semibold)).padding(.horizontal, 5).padding(.vertical, 1)
                    .background(color.opacity(0.25), in: .capsule)
            }
        }
        .tag(HistoryModel.Scope.ref(tree.branch.map { "refs/heads/\($0)" } ?? tree.head))
        .help(tree.path)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([
            tree.isMain ? String(localized: "Main worktree \(tree.name)") : String(localized: "Worktree \(tree.name)"),
            tree.branch ?? String(localized: "detached"),
            tree.isCurrent ? String(localized: "şu an burada") : nil,
        ].compactMap(\.self).joined(separator: ", "))
        .contextMenu {
            Button("Terminal sekmesinde aç", systemImage: "terminal") { open(tree, kind: .shell) }
                .disabled(tree.isPrunable)
            Button("Claude sekmesinde aç", systemImage: "sparkle") { open(tree, kind: .claude) }
                .disabled(tree.isPrunable)
            Button("Finder'da göster") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: tree.path) }
                .disabled(tree.isPrunable)
            Button("Yolu kopyala") { copy(tree.path) }
            Divider()
            Button("Remove worktree…", role: .destructive) { confirmation = .removeWorktree(tree) }
                .disabled(tree.isMain || tree.isCurrent || model.isBusy || store.isClaudeWorking(in: tree.path))
        }
    }

    /// Çalışma kopyasını yeni bir sekmede açar; proje klasörünün kendisiyse sıradan bir sekme olur.
    private func open(_ tree: GitWorktree, kind: Session.Kind) { store.openWorktree(tree, kind: kind) }

    private func openWorktree(for ref: GitRef) {
        Task {
            guard let tree = await model.addWorktree(for: ref) else { return }
            store.addSession(.shell, worktreePath: tree.path, branch: tree.branch)
        }
    }

    // MARK: Stash

    @ViewBuilder
    private var stashGroup: some View {
        let stashes = model.stashes.filter { !matching([$0.title]).isEmpty }
        if !stashes.isEmpty {
            DisclosureGroup(isExpanded: isExpanded("stashes")) {
                ForEach(stashes) { stashRow($0) }
            } label: {
                Text("Stashes").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
    }

    private func stashRow(_ stash: GitStash) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "tray.full").foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(stash.title).lineLimit(1).truncationMode(.tail)
                Text(Self.dateLabel(stash.date)).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .tag(HistoryModel.Scope.ref(stash.id))
        .help(stash.message)
        .accessibilityElement(children: .combine)
        .contextMenu {
            Button("Pop stash") { Task { await model.applyStash(stash, pop: true) } }.disabled(isBlocked)
            Button("Apply stash") { Task { await model.applyStash(stash, pop: false) } }.disabled(isBlocked)
            Divider()
            Button("Drop stash…", role: .destructive) { confirmation = .dropStash(stash) }.disabled(model.isBusy)
        }
    }

    private func restoreExpanded() {
        guard expandedFor != model.directory, !model.refs.isEmpty else { return }
        expanded = RefTree.loadExpanded(for: model.directory) ?? RefTree.defaultExpanded(model.refs)
        expandedFor = model.directory
    }

    /// Arama sırasında bütün klasörler açık görünür; kullanıcının açık/kapalı tercihi değişmez.
    /// Çalışma kopyaları ve stash'ler varsayılan olarak açıktır: bunlar için kapalı olma durumu saklanır.
    private static let openByDefault: Set<String> = ["worktrees", "stashes"]

    private func isExpanded(_ key: String) -> Binding<Bool> {
        let inverted = Self.openByDefault.contains(key)
        let stored = inverted ? key + ".closed" : key
        return Binding { isFilteringRefs || expanded.contains(stored) != inverted } set: { isOn in
            guard !isFilteringRefs else { return }
            if isOn != inverted { expanded.insert(stored) } else { expanded.remove(stored) }
        }
    }

    @ViewBuilder
    private func refGroup(_ title: String, _ kind: GitRef.Kind, key: String, symbol: String) -> some View {
        let refs = RefTree.filter(model.refs.filter { $0.kind == kind }, query: refFilter)
        if !refs.isEmpty {
            DisclosureGroup(isExpanded: isExpanded(key)) {
                ForEach(RefTree.build(refs, prefix: key)) { refNode($0, symbol: symbol) }
            } label: {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
    }

    /// Klasörler iç içe açılır; ağaç derinliği bilinmediği için tip silinir.
    private func refNode(_ node: RefNode, symbol: String) -> AnyView {
        if let ref = node.ref {
            return AnyView(refRow(ref, title: node.name, symbol: symbol))
        }
        return AnyView(
            DisclosureGroup(isExpanded: isExpanded(node.id)) {
                ForEach(node.children) { refNode($0, symbol: symbol) }
            } label: {
                Label(node.name, systemImage: "folder").lineLimit(1)
            }
        )
    }

    private func refRow(_ ref: GitRef, title: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: ref.isHead ? "star.fill" : symbol)
                .foregroundStyle(ref.isHead ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
            Text(title).fontWeight(ref.isHead ? .semibold : .regular).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            trackBadges(ref)
            if ref.kind == .local, let tree = model.otherWorktree(holding: ref.name) {
                Image(systemName: "square.on.square.fill")
                    .font(.caption2)
                    .foregroundStyle(tint(of: tree))
                    .help("\(tree.name) worktree'sinde açık")
                    .accessibilityLabel("\(tree.name) worktree'sinde açık")
            }
        }
        .tag(HistoryModel.Scope.ref(ref.full))
        .accessibilityLabel(Self.refLabel(ref))
        .help(Self.refHelp(ref))
        .contextMenu { refMenu(ref) }
    }

    /// Uzak dala göre durum: ↙ alınacak, ↗ gönderilecek commit sayısı (son fetch'e göre).
    @ViewBuilder
    private func trackBadges(_ ref: GitRef) -> some View {
        if ref.isGone {
            Image(systemName: "xmark.icloud").font(.caption).foregroundStyle(.secondary)
        } else if ref.behind > 0 || ref.ahead > 0 {
            HStack(spacing: 5) {
                if ref.behind > 0 { trackBadge("arrow.down.left", ref.behind, .blue) }
                if ref.ahead > 0 { trackBadge("arrow.up.right", ref.ahead, Surface.done) }
            }
            .fixedSize()
        }
    }

    private func trackBadge(_ symbol: String, _ count: Int, _ color: Color) -> some View {
        HStack(spacing: 1) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold))
            Text(verbatim: "\(count)").font(.caption.monospacedDigit())
        }
        .foregroundStyle(color)
    }

    private static func refLabel(_ ref: GitRef) -> String {
        [ref.name, ref.isHead ? String(localized: "geçerli branch") : nil,
         ref.behind > 0 ? String(localized: "\(ref.behind) commit pull edilecek") : nil,
         ref.ahead > 0 ? String(localized: "\(ref.ahead) commit push edilecek") : nil,
         ref.isGone ? String(localized: "remote'ta silinmiş") : nil].compactMap(\.self).joined(separator: ", ")
    }

    private static func refHelp(_ ref: GitRef) -> String {
        guard let upstream = ref.upstream else { return ref.name }
        return ref.isGone ? String(localized: "\(ref.name)\n\(upstream) remote'ta silinmiş") : "\(ref.name) → \(upstream)"
    }

    // MARK: Sağ tık menüleri

    /// Menünün başında, işlemlerin neden kapalı olduğunu yazar.
    @ViewBuilder
    private var menuNotice: some View {
        if let activity = center.activity(in: directory) {
            Text(activity.title)
            Divider()
        } else if isWorking {
            Text("Claude çalışıyor: dosyaları değiştiren işlemler tur bitince açılır.")
            Divider()
        } else if model.conflict != nil {
            Text("Önce yarım kalan işlemi tamamla ya da abort et.")
            Divider()
        }
    }

    @ViewBuilder
    private func refMenu(_ ref: GitRef) -> some View {
        menuNotice
        switch ref.kind {
        case .local: if ref.isHead { currentMenu(ref) } else { localMenu(ref) }
        case .remote: remoteMenu(ref)
        case .tag: tagMenu(ref)
        }
    }

    private var headName: String { model.headBranch?.name ?? "HEAD" }

    @ViewBuilder
    private func localMenu(_ ref: GitRef) -> some View {
        let head = headName
        Button("Checkout") { Task { await model.switchBranch(to: ref) } }.disabled(isBlocked)
        newBranchButton(ref)
        Button("Checkout and Rebase onto '\(head)'") { Task { await model.checkoutAndRebase(ref) } }.disabled(isBlocked || model.headBranch == nil)
        Divider()
        compareButtons(ref)
        Divider()
        rebaseButton(ref)
        mergeButton(ref)
        Divider()
        worktreeButton(ref)
        Divider()
        Button("Pull '\(ref.name)'") { Task { await center.pull(ref.name, in: directory) } }
            .badge(ref.behind)
            .disabled(model.isBusy || ref.upstream == nil || ref.isGone)
        pushButton(ref)
        Divider()
        Button("Rename '\(ref.name)'…") { dialog = .rename(ref) }.disabled(model.isBusy)
        Button("Adı kopyala") { copy(ref.name) }
        deleteButton(ref)
    }

    @ViewBuilder
    private func currentMenu(_ ref: GitRef) -> some View {
        pullButtons(ref)
        pushButton(ref)
        Divider()
        newBranchButton(ref)
        if let upstream = model.refs.first(where: { $0.kind == .remote && $0.name == ref.upstream }) {
            Button("Show Diff with '\(upstream.name)'") { dialog = .diff(upstream) }
        }
        Divider()
        Button("Rename '\(ref.name)'…") { dialog = .rename(ref) }.disabled(model.isBusy)
        Button("Adı kopyala") { copy(ref.name) }
        deleteButton(ref)
    }

    @ViewBuilder
    private func remoteMenu(_ ref: GitRef) -> some View {
        let head = headName
        Button("Checkout") { Task { await model.switchBranch(to: ref) } }.disabled(isBlocked)
        newBranchButton(ref)
        Divider()
        compareButtons(ref)
        Divider()
        rebaseButton(ref)
        mergeButton(ref)
        Divider()
        worktreeButton(ref)
        Divider()
        Button("Pull into '\(head)' Using Rebase") { Task { await center.pull(from: ref, strategy: .rebase, in: directory) } }.disabled(isBlocked || model.headBranch == nil)
        Button("Pull into '\(head)' Using Merge") { Task { await center.pull(from: ref, strategy: .merge, in: directory) } }.disabled(isBlocked || model.headBranch == nil)
        Divider()
        Button("Adı kopyala") { copy(ref.name) }
        deleteButton(ref)
    }

    @ViewBuilder
    private func tagMenu(_ ref: GitRef) -> some View {
        newBranchButton(ref)
        Divider()
        compareButtons(ref)
        Divider()
        mergeButton(ref)
        Divider()
        Button("Push '\(ref.name)'…") { confirmation = .pushTag(ref) }.disabled(model.isBusy)
        Button("Adı kopyala") { copy(ref.name) }
        Button("Delete '\(ref.name)'…", role: .destructive) { confirmation = .deleteTag(ref) }.disabled(model.isBusy)
    }

    private func newBranchButton(_ ref: GitRef) -> some View {
        Button("New Branch from '\(ref.name)'…") { dialog = .newBranch(GitStart(ref)) }.disabled(model.isBusy)
    }

    @ViewBuilder
    private func compareButtons(_ ref: GitRef) -> some View {
        Button("Compare with '\(headName)'") { compactPane = .commits; Task { await model.compare(ref) } }.disabled(model.headBranch == nil)
        Button("Show Diff with Working Tree") { dialog = .diff(ref) }
    }

    private func rebaseButton(_ ref: GitRef) -> some View {
        Button("Rebase '\(headName)' onto '\(ref.name)'…") {
            let head = headName
            Task {
                guard await model.canRebase(onto: ref) else { return }
                let count = await GitService.text(["rev-list", "--count", "\(ref.full)..HEAD", "--"], in: directory)
                confirmation = .rebase(onto: ref, head: head, count: Int(count) ?? 0)
            }
        }
        .disabled(isBlocked || model.headBranch == nil)
    }

    private func mergeButton(_ ref: GitRef) -> some View {
        Button("Merge '\(ref.name)' into '\(headName)'") { Task { await model.merge(ref) } }.disabled(isBlocked)
    }

    @ViewBuilder
    private func worktreeButton(_ ref: GitRef) -> some View {
        if ref.kind == .local, let tree = model.otherWorktree(holding: ref.name) {
            Button("\(tree.name) worktree'sini terminalde aç") { open(tree, kind: .shell) }
        } else {
            Button("New Worktree from '\(ref.name)'") { openWorktree(for: ref) }.disabled(model.isBusy)
        }
    }

    @ViewBuilder
    private func pullButtons(_ head: GitRef) -> some View {
        Group {
            Button("Pull") { Task { await center.pull(head.name, in: directory) } }.badge(head.behind)
            Button("Pull Using Rebase") { Task { await center.pull(head.name, strategy: .rebase, in: directory) } }
            Button("Pull Using Merge") { Task { await center.pull(head.name, strategy: .merge, in: directory) } }
        }
        .disabled(isBlocked)
    }

    /// Gidecek bir şeyi olmayan dal dışında push penceresini açar.
    private func pushButton(_ ref: GitRef) -> some View {
        let isEven = ref.ahead == 0 && !ref.isGone && ref.upstream.map { GitService.localName(ofRemote: $0) == ref.name } == true
        return Button(ref.isHead ? "Push…" : "Push '\(ref.name)'…") { center.requestPush(ref.name, in: directory) }
            .badge(ref.ahead)
            .disabled(model.isBusy || (isEven && !ref.isHead))
    }

    private func deleteButton(_ ref: GitRef) -> some View {
        Button("Delete '\(ref.name)'…", role: .destructive) { Task { await model.requestDeletion(of: ref) } }.disabled(ref.isHead || model.isBusy)
    }

    // MARK: Commit listesi

    private var scopeLabel: String {
        switch model.scope {
        case .head: "HEAD"
        case .all: String(localized: "All branches")
        case .range(let range): range.other
        case .ref(let full): model.refs.first { $0.full == full }?.name ?? model.stashes.first { $0.id == full }.map { String(localized: "stash · \($0.title)") } ?? String(full.prefix(8))
        }
    }

    private var commitList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Glyph("search", 14).foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Ara", text: $model.filter, prompt: Text("İleti, yazar ya da hash"))
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 8)
                .frame(minWidth: 90, maxWidth: .infinity)
                .frame(height: 28)
                .background(Surface.raised, in: .rect(cornerRadius: 6))
                if model.scope != .head, model.scope.range == nil { Text(scopeLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                if let target = model.switchTarget {
                    Button("Checkout") { Task { await model.switchBranch(to: target) } }
                        .controlSize(.small)
                        .disabled(isBlocked)
                        .help(isWorking ? "Claude çalışırken checkout yapılmaz" : "\(target.name) branch'ine geçer; commit edilmemiş değişiklikler ezilecekse git reddeder")
                }
                if model.isLoading || model.isBusy { ProgressView().controlSize(.small) }
                repositoryMenu
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            if let range = model.scope.range { rangeStrip(range) }
            if let conflict = model.conflict { conflictSection(conflict) }
            Divider()
            let visible = model.visible, arrivals = center.arrivals(in: directory)
            if visible.isEmpty, !model.showsWorkingCopy {
                ContentUnavailableView(model.commits.isEmpty ? "Commit yok" : "Eşleşen commit yok", systemImage: "clock")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            if model.showsWorkingCopy { workingCopyRow }
                            if let range = model.scope.range, model.showsGraph { rangeRow(range) }
                            ForEach(visible, id: \.commit.id) { entry in
                                commitRow(entry.commit, entry.row, isNew: model.scope.range == nil && arrivals.contains(entry.commit.id))
                            }
                            if model.hasMore, model.showsGraph {
                                Button("Daha eski commit'leri yükle") { Task { await model.loadMore() } }
                                    .buttonStyle(.link)
                                    .padding(8)
                            }
                        }
                    }
                    .focusable()
                    .focused($listFocused)
                    .focusEffectDisabled()
                    .onKeyPress(.downArrow) { move(1, proxy) }
                    .onKeyPress(.upArrow) { move(-1, proxy) }
                }
            }
        }
    }

    /// Listenin üstünde, neden bütün geçmiş yerine bir aralık gösterildiğini yazan şerit.
    private func rangeStrip(_ range: CommitRange) -> some View {
        HStack(spacing: 8) {
            Image(systemName: range.kind == .compare ? "arrow.left.arrow.right" : range.kind == .outgoing ? "arrow.up.right" : "arrow.down.left")
                .foregroundStyle(range.kind == .outgoing ? Surface.done : .blue)
                .accessibilityHidden(true)
            switch range.kind {
            case .incoming: Text("Pull ile gelenler · \(range.other) → \(range.branch) · \(range.count) commit")
            case .outgoing: Text("Push ile gidenler · \(range.branch) → \(range.other) · \(range.count) commit")
            case .compare:
                Text("Yalnızca \(range.other) branch'inde olan \(range.count) commit")
                    .help("\(range.other) branch'inde olup \(range.branch) branch'inde olmayan commit'ler")
            }
            Spacer(minLength: 4)
            if range.kind == .compare {
                Button("Ters yönü göster") { Task { await model.swapComparison() } }
                    .help("\(range.branch) branch'inde olup \(range.other) branch'inde olmayan commit'ler")
            }
            Button("Bütün geçmişe dön") { model.scope = .head }
        }
        .font(.callout)
        .lineLimit(1)
        .buttonStyle(.link)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Color.blue.opacity(0.13))
    }

    /// Aralığın ilk satırı: hiçbir commit seçili değilken sağda bütün dosyalar görünür.
    private func rangeRow(_ range: CommitRange) -> some View {
        let isSelected = model.selectedID == nil
        return HStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up").foregroundStyle(.secondary).frame(width: CGFloat(model.laneCount) * Self.laneWidth + 8).accessibilityHidden(true)
            Text("\(range.count) commit'in bütün dosyaları").fontWeight(.semibold)
            Spacer(minLength: 4)
            Text("\(range.fileCount) dosya").font(.caption).foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.trailing, 10)
        .frame(height: Self.rowHeight)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(listFocused ? 0.35 : 0.2)) : AnyShapeStyle(.clear))
        .contentShape(.rect)
        .onTapGesture {
            listFocused = true
            compactPane = .detail
            Task { await model.select(nil) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// Repo işlemleri ve yenileme.
    private var repositoryMenu: some View {
        let head = model.headBranch
        return Menu {
            menuNotice
            Button("Fetch") { Task { await center.fetch(in: directory) } }.disabled(model.isBusy)
            if let head {
                Section(head.name) {
                    pullButtons(head)
                    pushButton(head)
                }
            }
            Divider()
            Button("Listeyi yenile") { Task { await model.reload() } }
        } label: {
            Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Fetch, pull, push ve yenileme")
        .accessibilityLabel("Remote işlemleri")
    }

    // MARK: Çakışma

    /// Yarım kalan işlem: önce Claude ile çözme önerilir; her dosya elle de çözülebilir.
    private func conflictSection(_ conflict: ConflictState) -> some View {
        let busy = isWorking || model.isBusy
        let isRebase = conflict.operation == .rebase
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: conflict.files.isEmpty ? "checkmark.circle" : "exclamationmark.triangle.fill")
                    .foregroundStyle(conflict.files.isEmpty ? .green : .orange)
                    .accessibilityHidden(true)
                Text(conflict.files.isEmpty
                    ? "Yarım kalan \(conflict.operation.label): bütün conflict'ler çözüldü."
                    : "Yarım kalan \(conflict.operation.label): \(conflict.files.count) dosyada conflict var.")
                    .font(.callout.weight(.semibold))
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                if !conflict.files.isEmpty {
                    Button("Claude ile çöz", systemImage: "sparkle") { askClaude(conflict) }
                        .buttonStyle(.borderedProminent)
                        .help("Conflict olan dosyaları çözmesi için Claude'a bir istem yazar; tamamlama kararı sende kalır")
                }
                Button("Continue") { Task { await model.continueConflict() } }
                    .disabled(!conflict.files.isEmpty)
                    .help(conflict.files.isEmpty ? "Yarım kalan \(conflict.operation.label) tamamlanır" : "Önce bütün conflict'leri çöz")
                Button("Abort…", role: .destructive) { confirmsAbort = true }
                    .help("İşlemi abort eder; repo işlem başlamadan önceki haline döner")
            }
            .controlSize(.small)
            .disabled(busy)
            if !conflict.files.isEmpty {
                Text("Önerilen: Claude conflict'leri çözsün, sen sonucu Değişiklikler panelinde gözden geçirip Continue'ya bas. İstersen her dosyayı sağındaki menüden elle çöz; merge editörü satır satır seçtirir.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(conflict.files, id: \.self) { path in
                            HStack(spacing: 6) {
                                Image(systemName: "doc.badge.ellipsis").foregroundStyle(.orange).accessibilityHidden(true)
                                Text(path).font(.caption.monospaced()).lineLimit(1).truncationMode(.head)
                                Spacer(minLength: 4)
                                Menu("Elle çöz") {
                                    Button("Merge editöründe çöz…") { mergeFile = MergeFile(path: path) }
                                    Divider()
                                    Button("Editörde aç") {
                                        FileLink(path: directory + "/" + path, line: GitService.firstConflictLine(of: path, in: directory)).open(with: store.preferences.editor)
                                    }
                                    Button("Düzenledim: çözüldü olarak işaretle") { Task { await model.markResolved(path) } }
                                    Divider()
                                    Button(isRebase ? "Accept ours (üzerine rebase edilen branch)" : "Accept ours (bu branch)") { Task { await model.resolve(path, taking: .ours) } }
                                    Button(isRebase ? "Accept theirs (kendi commit'im)" : "Accept theirs (gelen)") { Task { await model.resolve(path, taking: .theirs) } }
                                }
                                .controlSize(.small)
                                .fixedSize()
                                .disabled(busy)
                            }
                            .frame(height: 24)
                        }
                    }
                }
                .frame(height: CGFloat(min(conflict.files.count, 4)) * 26)
            }
        }
        .padding(10)
        .background(.orange.opacity(0.12), in: .rect(cornerRadius: 8))
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .sheet(item: $mergeFile) { file in
            MergeEditor(path: file.path, directory: directory, isRebase: isRebase, isBlocked: busy) { text in
                Task { await model.saveMerge(file.path, text: text) }
            }
        }
        .confirmationDialog(conflict.operation == .stash ? "Stash apply abort edilsin mi?" : "Yarım kalan \(conflict.operation.label) işlemi abort edilsin mi?", isPresented: $confirmsAbort) {
            Button("Abort", role: .destructive) { Task { await model.abortConflict() } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Repo işlem başlamadan önceki haline döner. Bu işlem sırasında conflict'leri çözmek için yaptığın düzenlemeler kaybolur.")
        }
    }

    /// Etkin sekme Claude ise istem oraya yazılır (Return'e kullanıcı basar); değilse yeni bir Claude sekmesi istemle açılır.
    private func askClaude(_ conflict: ConflictState) {
        let prompt = GitService.conflictPrompt(conflict, directory: directory)
        if let session = store.activeSession, session.kind == .claude {
            store.requestInput(prompt)
            center.present(GitReport(.success, String(localized: "İstem Claude sekmesine yazıldı"), String(localized: "Return'e basınca Claude'a gönderilir.")), in: directory)
        } else {
            store.addSession(.claude, initialPrompt: prompt)
            center.present(GitReport(.success, String(localized: "Yeni bir Claude sekmesi açıldı"), String(localized: "Conflict'leri çözmesi istendi.")), in: directory)
        }
    }

    /// Listenin ilk satırı: commit edilmemiş dosyalar. Hiçbir commit seçili değilken bu satır seçilidir.
    private var workingCopyRow: some View {
        let isSelected = model.selectedID == nil
        return HStack(spacing: 8) {
            Circle().strokeBorder(Surface.waiting, style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 2]))
                .frame(width: 9, height: 9)
                .frame(width: CGFloat(model.laneCount) * Self.laneWidth + 8)
                .accessibilityHidden(true)
            Text("Commit edilmemiş \(model.uncommitted.count) dosya").fontWeight(.semibold)
            Spacer(minLength: 4)
            Text("şimdi").font(.caption).foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.trailing, 10)
        .frame(height: Self.rowHeight)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(listFocused ? 0.35 : 0.2)) : AnyShapeStyle(.clear))
        .contentShape(.rect)
        .onTapGesture {
            listFocused = true
            compactPane = .detail
            Task { await model.select(nil) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func move(_ offset: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        // İlk commit'in üstünde commit edilmemiş dosyalar ya da aralığın bütün dosyaları satırı vardır.
        if offset < 0, model.showsWorkingCopy || model.scope.range != nil, model.selectedID == nil || model.selectedID == model.visible.first?.commit.id {
            Task { await model.select(nil) }
            return .handled
        }
        guard let id = model.neighbor(offset) else { return .ignored }
        Task { await model.select(id) }
        proxy.scrollTo(id)
        return .handled
    }

    private func commitRow(_ commit: GitCommit, _ row: GraphRow?, isNew: Bool) -> some View {
        let isSelected = commit.id == model.selectedID
        return HStack(spacing: 8) {
            if let row {
                GraphCell(row: row, lanes: model.laneCount, laneWidth: Self.laneWidth, isHollow: model.unpushed.contains(commit.id))
                    .frame(width: CGFloat(model.laneCount) * Self.laneWidth + 8, height: Self.rowHeight)
                    .accessibilityHidden(true)
            }
            Text(commit.subject)
                .lineLimit(1)
                .foregroundStyle(commit.isMerge ? .secondary : .primary)
            if isNew {
                Text("yeni").font(.caption2.weight(.semibold)).foregroundStyle(.blue).padding(.horizontal, 6).padding(.vertical, 1)
                    .background(.blue.opacity(0.2), in: .capsule).fixedSize().help("Son pull ile geldi")
            }
            Spacer(minLength: 4)
            ForEach(commit.refs.prefix(3), id: \.self) { ref in
                Text(ref)
                    .font(.caption2)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.tint.opacity(0.25), in: Capsule())
                    .frame(maxWidth: 140)
                    .fixedSize()
            }
            Text(commit.author).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 100, alignment: .leading)
            Text(Self.dateLabel(commit.date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                .frame(maxWidth: 118, alignment: .leading)
        }
        .font(.callout)
        .padding(.leading, row == nil ? 10 : 0)
        .padding(.trailing, 10)
        .frame(height: Self.rowHeight)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(listFocused ? 0.35 : 0.2)) : AnyShapeStyle(.clear))
        .contentShape(.rect)
        .onTapGesture {
            listFocused = true
            compactPane = .detail
            Task { await model.select(commit.id) }
        }
        .contextMenu { commitMenu(commit) }
        .help(model.unpushed.contains(commit.id) ? "Bu commit henüz remote'a push edilmedi" : "")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .id(commit.id)
    }

    @ViewBuilder
    private func commitMenu(_ commit: GitCommit) -> some View {
        menuNotice
        Button("New Branch from '\(commit.shortID)'…") { dialog = .newBranch(GitStart(commit)) }.disabled(model.isBusy)
        Button("New Tag on '\(commit.shortID)'…") { tagName = ""; tagMessage = ""; tagTarget = TagTarget(commit: commit) }.disabled(model.isBusy)
        Divider()
        Button("Cherry-Pick onto '\(headName)'") { Task { await model.cherryPick(commit) } }.disabled(isBlocked || commit.isMerge || model.isOnHead(commit))
        Button("Revert Commit") { Task { await model.revert(commit) } }.disabled(isBlocked || commit.isMerge)
        Button("Drop Commit…", role: .destructive) { Task { await model.requestDrop(commit) } }.disabled(isBlocked)
        Divider()
        Button("Hash'i kopyala") { copy(commit.id) }
        Button("Claude'a gönder") { store.requestInput(String(localized: "\(commit.shortID) commit'i (\(commit.subject)) hakkında: ")) }
            .disabled(store.activeSession == nil)
    }

    private static let locale = AppLanguage.locale

    static func deletionTitle(_ deletion: HistoryModel.BranchDeletion) -> String {
        deletion.ref.kind == .remote ? String(localized: "'\(deletion.ref.name)' remote'tan silinsin mi?") : String(localized: "'\(deletion.ref.name)' silinsin mi?")
    }

    static func deletionMessage(_ deletion: HistoryModel.BranchDeletion) -> String {
        if deletion.ref.kind == .remote {
            let shared = String(localized: "Bu, repoyu kullanan herkesi etkiler. Local \(GitService.localName(ofRemote: deletion.ref.name)) branch'in silinmez.")
            return deletion.unique > 0 ? shared + " " + String(localized: "Bu Mac'te başka hiçbir branch'te olmayan \(deletion.unique) commit'i var; onlara yalnızca hash'leriyle ulaşılır.") : shared
        }
        return deletion.unique > 0
            ? String(localized: "Bu branch'te başka hiçbir yerde olmayan \(deletion.unique) commit var. Silersen bir süre yalnızca hash'iyle ulaşabilirsin.")
            : String(localized: "Bütün commit'leri başka bir branch'te ya da remote'ta duruyor; hiçbir commit kaybolmaz. Remote'taki branch silinmez.")
    }

    static func dateLabel(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 24 * 3600, now >= date {
            return date.formatted(Date.RelativeFormatStyle(presentation: .numeric, unitsStyle: .abbreviated, locale: locale))
        }
        return date.formatted(Date.FormatStyle(date: .numeric, time: .shortened, locale: locale))
    }

    private func copy(_ text: String) { GitCenter.copy(text) }

    // MARK: Ayrıntı

    @ViewBuilder
    private var detailColumn: some View {
        if let detail = model.detail {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(detail.message.isEmpty ? detail.commit.subject : detail.message)
                        .font(.callout.weight(.medium))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 6) {
                        Text(detail.commit.shortID).font(.caption.monospaced())
                        Button { copy(detail.commit.id) } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless)
                            .help("Hash'in tamamını kopyala")
                            .accessibilityLabel("Hash'i kopyala")
                    }
                    Text("\(detail.commit.author) · \(detail.commit.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Self.locale)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !detail.commit.refs.isEmpty {
                        Text(detail.commit.refs.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                    Divider()
                    HStack {
                        Text("\(detail.files.count) dosya").font(.caption.weight(.semibold))
                        if detail.commit.isMerge {
                            Text("ilk parent'a göre").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(detail.files) { file in
                        let isShown = store.commitFiles[project.id].map { $0.detail.commit.id == detail.commit.id && $0.file.path == file.path } ?? false
                        Button { store.showCommitFile(.init(file: file, detail: detail, directory: directory), for: project.id) } label: {
                            ChangedFileLabel(file: file)
                                .padding(.horizontal, 8)
                                .frame(height: 26)
                                .background(isShown ? AnyShapeStyle(Surface.raised) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, -8)
                        .accessibilityHint("Bu commit'teki farkını yan panelde gösterir")
                    }
                    Text("Dosyaya tıklayınca farkı yan panelde açılır.").font(.caption).foregroundStyle(.secondary)
                }
                .padding(14)
            }
        } else if let range = model.scope.range {
            rangeDetail(range)
        } else if !model.uncommitted.isEmpty {
            CommitForm(store: store, model: model, project: project, message: $commitMessage, excluded: $excluded, isWorking: isWorking)
        } else {
            ContentUnavailableView("Commit seç", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                   description: Text("Commit edilmemiş dosya yok. Bir commit'in dosyalarını görmek için listeden seç."))
        }
    }

    /// Aralıktaki bütün commit'lerin birlikte değiştirdiği dosyalar, klasör ağacında.
    private func rangeDetail(_ range: CommitRange) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("\(range.count) commit'te \(model.rangeFiles.count) dosya").fontWeight(.semibold)
                Spacer(minLength: 4)
                LineCounts(model.rangeFiles)
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .frame(height: 38)
            Divider()
            ScrollView {
                ChangedFileTree(files: model.rangeFiles, selected: store.commitFiles[project.id].flatMap { $0.detail.commit.id == range.to ? $0.file.path : nil }) { file in
                    let caption = "\(range.branch) … \(range.other)"
                    let detail = CommitDetail(commit: GitCommit(id: range.to, subject: caption), message: "", files: model.rangeFiles, base: range.base)
                    store.showCommitFile(.init(file: file, detail: detail, directory: directory, caption: caption), for: project.id)
                }
                .padding(.vertical, 6)
                Text("Dosyaya tıklayınca farkı yan panelde açılır.").font(.caption).foregroundStyle(.secondary).padding(14)
            }
        }
    }
}

/// Bir commit satırının grafik hücresi: geçen şeritler, gelen ve giden çizgiler, commit noktası.
struct GraphCell: View {
    let row: GraphRow
    let lanes: Int
    let laneWidth: CGFloat
    /// Gönderilmemiş commit'in noktası içi boş çizilir.
    var isHollow = false

    private static let palette: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .yellow, .red, .indigo, .mint]

    private func color(_ lane: Int) -> Color { Self.palette[lane % Self.palette.count] }

    var body: some View {
        Canvas { context, size in
            func x(_ lane: Int) -> CGFloat { 8 + CGFloat(min(lane, lanes - 1)) * laneWidth }
            let middle = size.height / 2
            let node = CGPoint(x: x(row.column), y: middle)
            for lane in row.passing {
                var path = Path()
                path.move(to: CGPoint(x: x(lane), y: 0))
                path.addLine(to: CGPoint(x: x(lane), y: size.height))
                context.stroke(path, with: .color(color(lane)), lineWidth: 1.5)
            }
            for lane in row.incoming {
                var path = Path()
                path.move(to: CGPoint(x: x(lane), y: 0))
                path.addQuadCurve(to: node, control: CGPoint(x: x(lane), y: middle))
                context.stroke(path, with: .color(color(lane)), lineWidth: 1.5)
            }
            for lane in row.outgoing {
                var path = Path()
                path.move(to: node)
                path.addQuadCurve(to: CGPoint(x: x(lane), y: size.height), control: CGPoint(x: x(lane), y: middle))
                context.stroke(path, with: .color(color(lane)), lineWidth: 1.5)
            }
            let dot = CGRect(x: node.x - 4, y: node.y - 4, width: 8, height: 8)
            if isHollow {
                context.fill(Path(ellipseIn: dot), with: .color(Surface.panel))
                context.stroke(Path(ellipseIn: dot.insetBy(dx: 0.5, dy: 0.5)), with: .color(color(row.column)), lineWidth: 1.5)
            } else {
                context.fill(Path(ellipseIn: dot), with: .color(color(row.column)))
            }
        }
    }
}

/// Bir dosyanın seçili commit'teki farkı.
struct CommitDiffSheet: View {
    let file: ChangedFile
    let detail: CommitDetail
    let directory: String
    @State private var lines: [DiffLine]?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.path).font(.headline).lineLimit(1).truncationMode(.head)
                    Text("\(detail.commit.shortID) · \(detail.commit.subject)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("Kapat") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            if let lines {
                if lines.isEmpty {
                    ContentUnavailableView("Gösterilecek fark yok", systemImage: "doc", description: Text("Dosya ikili olabilir ya da yalnızca kipi değişmiş olabilir."))
                } else {
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(lines) { DiffLineRow(line: $0) }
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 760, idealWidth: 900, minHeight: 480, idealHeight: 620)
        .task { lines = await GitService.diff(of: file.path, from: detail.base, to: detail.commit.id, in: directory) }
    }
}

/// Fark satırı. Ekleme ve silme yalnızca renkle değil baştaki + ve − işaretiyle de ayrışır.
struct DiffLineRow: View {
    let line: DiffLine

    var body: some View {
        let (sign, color): (String, Color) = switch line.kind {
        case .added: ("+", .green)
        case .removed: ("−", .red)
        case .hunk: ("", .blue)
        case .context, .header: (" ", .clear)
        }
        HStack(spacing: 0) {
            Text(sign).frame(width: 18)
            Text(line.text.isEmpty ? " " : line.text).fixedSize(horizontal: true, vertical: false)
        }
        .font(.caption.monospaced())
        .foregroundStyle(line.kind == .hunk || line.kind == .context ? .secondary : .primary)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(line.kind == .hunk ? 0 : 0.18))
    }
}

/// İki sütun arasındaki ayırıcı; sürükleyince komşu sütunun genişliği değişir. `direction` 1: soldaki sütun, -1: sağdaki.
struct WidthHandle: View {
    @Binding var width: Double
    let direction: Double
    let range: ClosedRange<Double>
    @State private var start: Double?

    var body: some View {
        Divider()
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let base = start ?? width
                                start = base
                                width = min(max(base + direction * value.translation.width, range.lowerBound), range.upperBound)
                            }
                            .onEnded { _ in start = nil }
                    )
                    .onHover { isInside in
                        if isInside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
            }
            .accessibilityHidden(true)
    }
}

/// Alt panelin yüksekliğini sürükleyerek değiştiren tutamak.
struct HeightHandle: View {
    @Binding var height: Double
    @State private var start: Double?

    var body: some View {
        Rectangle().fill(.separator)
            .frame(height: 1)
            .overlay {
                Color.clear
                    .frame(height: 9)
                    .contentShape(Rectangle())
                    .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let base = start ?? height
                        start = base
                        height = min(max(base - value.translation.height, 160), 800)
                    }
                    .onEnded { _ in start = nil }
                    )
                    .onHover { isInside in
                        if isInside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
                    }
            }
            .zIndex(1)
            .accessibilityHidden(true)
    }
}
