import SwiftUI

/// Bir klasörün git durumu: kendisi depo mu, değilse altında hangi depolar var.
@MainActor
@Observable
final class RepoScan {
    private(set) var directory = ""
    /// `nil`: henüz bakılmadı.
    private(set) var isRepository: Bool?
    private(set) var repos: [GitRepo] = []
    /// Klasör bir deponun alt klasörüyse deponun kökü. Git yolları köke göre verir; işlemler oradan çalıştırılmazsa
    /// yanlış dosyaya gider.
    private(set) var root = ""

    func scan(_ directory: String) async {
        if directory != self.directory {
            self.directory = directory
            isRepository = nil
            repos = []
            root = directory
        }
        let inside = await GitService.run(["rev-parse", "--is-inside-work-tree"], in: directory).ok
        let top = inside ? await GitService.root(of: directory) : directory
        let found = inside ? [] : await Task.detached { RepoFinder.find(under: directory) }.value
        guard directory == self.directory, !Task.isCancelled else { return }
        root = top
        isRepository = inside
        repos = found
    }
}

enum RepoPalette {
    static let colors: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .yellow, .red, .indigo, .mint, .brown, .cyan]
    static func color(_ index: Int) -> Color { colors[index % colors.count] }
}

/// Git sekmesi. Klasör depoysa tek depo görünümü; değilse ve altında depolar varsa hepsini birlikte gösteren görünüm.
struct GitTab: View {
    let store: WorkspaceStore
    let project: Project
    let directory: String
    /// Alt çubuğun gördüğü dal ve dosya değişiklikleri; artınca geçmiş yenilenir.
    let revision: Int
    @State private var scan = RepoScan()
    /// Tek başına açılan alt depo; `nil`: bütün depolar birlikte.
    @State private var focused: GitRepo.ID?
    @State private var model = MultiRepoModel(center: .shared)

    private var center: GitCenter { model.center }

    var body: some View {
        Group {
            if scan.directory == directory, scan.isRepository == false, !scan.repos.isEmpty {
                VStack(spacing: 0) {
                    bar
                    Divider()
                    if let repo = scan.repos.first(where: { $0.id == focused }) {
                        HistoryPane(store: store, project: project, directory: repo.path, revision: revision).id(repo.id)
                    } else {
                        MultiRepoPane(store: store, model: model, repos: scan.repos, isWorking: scan.repos.contains { store.isClaudeWorking(in: $0.path) }) { focused = $0.id }
                    }
                }
                .background(Surface.panel)
            } else if scan.directory == directory, scan.isRepository == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Surface.panel)
            } else {
                HistoryPane(store: store, project: project, directory: scan.directory == directory ? scan.root : directory, revision: revision)
            }
        }
        .task(id: directory) {
            await scan.scan(directory)
            focusRoute()
        }
        .onChange(of: center.route) { focusRoute() }
    }

    /// Bildirim alt repolardan birini gösterecekse önce o repo açılır.
    private func focusRoute() {
        guard let route = center.route, let repo = scan.repos.first(where: { center.isSameWorkTree($0.path, route.directory) }) else { return }
        focused = repo.id
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Picker("Repo", selection: $focused) {
                Text("Bütün repolar (\(scan.repos.count))").tag(GitRepo.ID?.none)
                Divider()
                ForEach(scan.repos) { Text($0.relative).tag(GitRepo.ID?.some($0.id)) }
            }
            .fixedSize()
            .help("Bu klasör bir Git reposu değil; altındaki repolar birlikte ya da tek tek gösterilir")
            if focused == nil {
                Spacer()
                if model.isLoading || model.isBusy { ProgressView().controlSize(.small) }
                Button("Fetch all", systemImage: "arrow.down.circle") { Task { await model.fetchAll() } }
                    .disabled(model.isBusy)
                    .help("Bütün repolarda git fetch çalıştırır; dosyalarına dokunmaz")
                Button { Task { await model.reload() } } label: { Glyph("refresh", 15) }
                    .accessibilityLabel("Yenile")
                    .help("Yenile")
            } else {
                Spacer()
                Button("Bütün repolar", systemImage: "square.stack.3d.up") { focused = nil }
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
}

/// Birkaç deponun dalları ve tarihe göre birleştirilmiş geçmişi: solda dallar (yanında bulunduğu depolar), ortada
/// depo rengine boyalı commit grafiği, sağda seçili commit'in ayrıntısı.
struct MultiRepoPane: View {
    let store: WorkspaceStore
    @Bindable var model: MultiRepoModel
    let repos: [GitRepo]
    let isWorking: Bool
    let open: (GitRepo) -> Void

    @AppStorage("historyRefWidth") private var refWidth = 200.0
    @AppStorage("historyDetailWidth") private var detailWidth = 310.0
    @State private var refFilter = ""
    @State private var expanded: Set<String> = ["local", "remote"]
    @State private var pendingSwitch: MergedRef?
    @State private var shownFile: ChangedFile?

    private static let rowHeight: CGFloat = 24
    private static let laneWidth: CGFloat = 10
    private static let locale = AppLanguage.locale

    var body: some View {
        GeometryReader { geometry in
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
        .task(id: "\(repos.map(\.id))|\(isWorking)") { await model.load(repos: repos) }
        .onChange(of: model.scope) { Task { await model.reload() } }
        .confirmationDialog("Bu branch'e geçilsin mi?", isPresented: Binding { pendingSwitch != nil } set: { if !$0 { pendingSwitch = nil } },
                            presenting: pendingSwitch) { ref in
            Button("Checkout (\(ref.repos.count) repo)") { Task { await model.switchEverywhere(to: ref) } }
            Button("Vazgeç", role: .cancel) {}
        } message: { ref in
            Text("\(names(of: ref)) repoları \(ref.name) branch'ine geçer. Zorlama yok: commit edilmemiş değişikliği ezilecek repoda git reddeder ve o repo olduğu gibi kalır.")
        }
        .sheet(item: $shownFile) { file in
            if let detail = model.detail, let item = model.selected {
                CommitDiffSheet(file: file, detail: detail, directory: repos[item.repo].path)
            }
        }
    }

    private func names(of ref: MergedRef) -> String {
        ref.repos.compactMap { repos.indices.contains($0) ? repos[$0].name : nil }.joined(separator: ", ")
    }

    // MARK: Dallar

    private var refList: some View {
        VStack(spacing: 0) {
            TextField("Branch ya da tag", text: $refFilter)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .padding(8)
            List(selection: Binding<HistoryModel.Scope?>(get: { model.scope }, set: { if let scope = $0 { model.scope = scope } })) {
                if refFilter.trimmingCharacters(in: .whitespaces).isEmpty {
                    Label("HEAD (each repo)", systemImage: "location").tag(HistoryModel.Scope.head)
                    Label("All branches", systemImage: "arrow.triangle.branch").tag(HistoryModel.Scope.all)
                }
                refGroup(String(localized: "Local"), .local, key: "local", symbol: "arrow.triangle.branch")
                refGroup(String(localized: "Remote"), .remote, key: "remote", symbol: "arrow.triangle.branch")
                refGroup(String(localized: "Tags"), .tag, key: "tags", symbol: "tag")
            }
            .listStyle(.sidebar)
            .environment(\.sidebarRowSize, .small)
            .scrollContentBackground(.hidden)
        }
    }

    private func isExpanded(_ key: String) -> Binding<Bool> {
        Binding { expanded.contains(key) || !refFilter.trimmingCharacters(in: .whitespaces).isEmpty } set: { isOpen in
            if isOpen { expanded.insert(key) } else { expanded.remove(key) }
        }
    }

    @ViewBuilder
    private func refGroup(_ title: String, _ kind: GitRef.Kind, key: String, symbol: String) -> some View {
        let merged = Dictionary(uniqueKeysWithValues: model.refs.filter { $0.kind == kind }.map { ($0.full, $0) })
        let refs = RefTree.filter(model.refs.filter { $0.kind == kind }.map { GitRef(full: $0.full, name: $0.name, kind: $0.kind) }, query: refFilter)
        if !refs.isEmpty {
            DisclosureGroup(isExpanded: isExpanded(key)) {
                ForEach(RefTree.build(refs, prefix: key)) { refNode($0, merged: merged, symbol: symbol) }
            } label: {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
    }

    private func refNode(_ node: RefNode, merged: [String: MergedRef], symbol: String) -> AnyView {
        if let ref = node.ref, let item = merged[ref.full] {
            return AnyView(refRow(item, title: node.name, symbol: symbol))
        }
        return AnyView(
            DisclosureGroup(isExpanded: isExpanded(node.id)) {
                ForEach(node.children) { refNode($0, merged: merged, symbol: symbol) }
            } label: {
                Label(node.name, systemImage: "folder").lineLimit(1)
            }
        )
    }

    private func refRow(_ ref: MergedRef, title: String, symbol: String) -> some View {
        let label = MultiRepo.repoLabel(of: ref, repos: repos)
        let isEverywhere = !ref.heads.isEmpty && ref.heads.count == ref.repos.count
        return HStack(spacing: 6) {
            Image(systemName: ref.heads.isEmpty ? symbol : (isEverywhere ? "star.fill" : "star.leadinghalf.filled"))
                .foregroundStyle(ref.heads.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.yellow))
                .accessibilityHidden(true)
            Text(title).lineLimit(1).layoutPriority(1)
            if !label.isEmpty {
                Text("(\(label))").foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .tag(HistoryModel.Scope.ref(ref.full))
        .help(headHelp(ref))
        .accessibilityLabel(ref.heads.isEmpty
            ? String(localized: "\(ref.name), \(ref.repos.count) repoda")
            : String(localized: "\(ref.name), \(ref.repos.count) repoda, \(ref.heads.count) repoda geçerli branch"))
        .contextMenu {
            if ref.kind != .tag {
                Button("Checkout (\(ref.repos.count) repo)…") { pendingSwitch = ref }
                    .disabled(isWorking || model.isBusy || isEverywhere)
                Divider()
            }
            Menu("Repoda aç") {
                ForEach(ref.repos, id: \.self) { index in
                    if repos.indices.contains(index) { Button(repos[index].relative) { open(repos[index]) } }
                }
            }
            Button("Adı kopyala") { copy(ref.name) }
        }
    }

    private func headHelp(_ ref: MergedRef) -> String {
        let all = String(localized: "Bulunduğu repolar: \(names(of: ref))")
        guard !ref.heads.isEmpty else { return "\(ref.name)\n\(all)" }
        let heads = ref.heads.compactMap { repos.indices.contains($0) ? repos[$0].name : nil }.joined(separator: ", ")
        return String(localized: "\(ref.name)\n\(all)\nGeçerli branch olduğu repolar: \(heads)")
    }

    // MARK: Commit listesi

    private var commitList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Glyph("search", 15).foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("İleti, yazar, hash ya da repo", text: $model.filter).textFieldStyle(.plain)
                Text("\(model.visible.count) commit").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            Divider()
            if model.commits.isEmpty {
                ContentUnavailableView(model.isLoading ? "Okunuyor…" : "Commit yok", systemImage: "clock.arrow.circlepath",
                                       description: Text(model.isLoading ? "\(repos.count) reponun geçmişi okunuyor." : "Seçili kapsamda hiçbir repoda commit yok."))
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.visible, id: \.item.id) { commitRow($0.item, $0.row) }
                    }
                }
            }
        }
    }

    private func commitRow(_ item: RepoCommit, _ row: GraphRow?) -> some View {
        let commit = item.commit, repo = repos.indices.contains(item.repo) ? repos[item.repo] : GitRepo(path: "", relative: "")
        let isSelected = item.id == model.selectedID
        let lanes = model.laneCount
        return HStack(spacing: 8) {
            // Soldaki şerit deponun rengidir; aynı renk depo adında da kullanılır.
            RepoPalette.color(item.repo).frame(width: 4)
            if let row {
                GraphCell(row: row, lanes: lanes, laneWidth: Self.laneWidth)
                    .frame(width: CGFloat(lanes) * Self.laneWidth + 8, height: Self.rowHeight)
                    .accessibilityHidden(true)
            }
            // İleti önceliklidir: yer daralınca önce dal rozetleri, sonra yazar sütunu kısalır.
            Text(commit.subject).lineLimit(1).foregroundStyle(commit.isMerge ? .secondary : .primary).layoutPriority(2)
            Spacer(minLength: 4)
            ForEach(commit.refs.prefix(2), id: \.self) { ref in
                Text(ref).font(.caption2).lineLimit(1).truncationMode(.middle).padding(.horizontal, 6).padding(.vertical, 1)
                    .background(.tint.opacity(0.25), in: Capsule()).frame(maxWidth: 110)
            }
            Text(repo.name).font(.caption).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(RepoPalette.color(item.repo))
                .frame(width: 120, alignment: .leading)
                .layoutPriority(1)
            Text(commit.author).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(minWidth: 0, maxWidth: 90, alignment: .leading)
            Text(HistoryPane.dateLabel(commit.date)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                .frame(width: 104, alignment: .leading)
                .layoutPriority(1)
        }
        .font(.callout)
        .padding(.trailing, 10)
        .frame(height: Self.rowHeight)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(0.3)) : AnyShapeStyle(.clear))
        .contentShape(.rect)
        .onTapGesture { Task { await model.select(item.id) } }
        .contextMenu {
            Button("Hash'i kopyala") { copy(commit.id) }
            Button("Claude'a gönder") { store.requestInput(String(localized: "\(repo.relative) reposundaki \(commit.shortID) commit'i (\(commit.subject)) hakkında: ")) }
                .disabled(store.activeSession == nil)
            Divider()
            Button("\(repo.name) reposunu aç") { open(repo) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(repo.name): \(commit.subject), \(commit.author)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Ayrıntı

    @ViewBuilder
    private var detailColumn: some View {
        if let detail = model.detail, let item = model.selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Label(repos[item.repo].relative, systemImage: "shippingbox")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(RepoPalette.color(item.repo))
                    Text(detail.message.isEmpty ? detail.commit.subject : detail.message)
                        .font(.callout)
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
                    Text("\(detail.files.count) dosya").font(.caption.weight(.semibold))
                    ForEach(detail.files) { file in
                        Button { shownFile = file } label: {
                            HStack(spacing: 6) {
                                Text(file.status).font(.caption.monospaced()).foregroundStyle(.secondary).frame(width: 14)
                                Text(file.path).lineLimit(1).truncationMode(.head)
                                Spacer(minLength: 4)
                                if let added = file.added { Text("+\(added)").foregroundStyle(.green) }
                                if let removed = file.removed { Text("−\(removed)").foregroundStyle(.red) }
                            }
                            .font(.caption.monospacedDigit())
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help("\(file.path) dosyasının bu commit'teki farkını göster")
                    }
                }
                .padding(12)
            }
        } else {
            ContentUnavailableView("Commit seç", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                   description: Text("Değişen dosyaları görmek için listeden bir commit seç."))
        }
    }
}

/// Değişiklikler paneli. Klasör depo değilse ve altında depolar varsa, değişikliği olan depolar listelenir ve seçilen gösterilir.
struct ChangesTab: View {
    let store: WorkspaceStore
    let turns: TurnLog
    let project: Project
    let session: Session?
    var isExpanded = false
    var openFile: ((String, Int?) -> Void)? = nil
    @State private var scan = RepoScan()
    @State private var focused: GitRepo.ID?
    @State private var counts: [GitRepo.ID: Int] = [:]

    private var directory: String { session.map { store.gitDirectory(of: $0, in: project) } ?? project.path }
    private var statusKey: String { "\(directory)|\(session.map { String(describing: store.status(of: $0.id)) } ?? "")" }

    var body: some View {
        Group {
            if scan.directory == directory, scan.isRepository == false, !scan.repos.isEmpty {
                VStack(spacing: 0) {
                    HStack {
                        Picker("Repo", selection: $focused) {
                            ForEach(scan.repos) { repo in
                                Text(counts[repo.id, default: 0] > 0 ? String(localized: "\(repo.relative) · \(counts[repo.id, default: 0]) dosya") : repo.relative).tag(GitRepo.ID?.some(repo.id))
                            }
                        }
                        .fixedSize()
                        .help("Bu klasör bir Git reposu değil; değişikliklerine bakılacak alt repoyu seç")
                        Spacer()
                        let dirty = counts.values.filter { $0 > 0 }.count
                        Text(dirty == 0 ? "Hiçbir repoda değişiklik yok" : "\(dirty) repoda değişiklik var").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    Divider()
                    if let repo = scan.repos.first(where: { $0.id == focused }) {
                        ChangesPane(store: store, turns: turns, project: project, session: session, isExpanded: isExpanded, repository: repo.path, openFile: openFile) {
                            counts[repo.id] = $0
                        }
                        .id(repo.id)
                    }
                }
                .background(Surface.panel)
            } else {
                ChangesPane(store: store, turns: turns, project: project, session: session, isExpanded: isExpanded,
                            repository: scan.directory == directory && scan.root != directory ? scan.root : nil, openFile: openFile)
            }
        }
        .task(id: statusKey) {
            await scan.scan(directory)
            let repos = scan.repos
            guard !repos.isEmpty else { return }
            let loaded = await withTaskGroup(of: (GitRepo.ID, Int).self) { group in
                for repo in repos { group.addTask { (repo.id, await GitService.changes(in: repo.path).files.count) } }
                var result: [GitRepo.ID: Int] = [:]
                for await (id, count) in group { result[id] = count }
                return result
            }
            counts = loaded
            // İlk açılışta değişikliği olan ilk depo seçilir.
            if focused == nil || !repos.contains(where: { $0.id == focused }) {
                focused = (repos.first { loaded[$0.id, default: 0] > 0 } ?? repos.first)?.id
            }
        }
    }
}
