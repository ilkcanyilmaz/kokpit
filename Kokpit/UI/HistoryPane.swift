import SwiftUI

/// Git geçmişi: solda dallar ve etiketler, ortada commit grafiği, sağda seçili commit'in ayrıntısı. Salt okunur.
struct HistoryPane: View {
    let store: WorkspaceStore
    let project: Project
    let directory: String
    let isWorking: Bool
    /// Alt çubuğun gördüğü dal ve dosya değişiklikleri; artınca liste yenilenir.
    let revision: Int
    @State private var model = HistoryModel()
    @State private var commitMessage = ""
    @State private var excluded: Set<String> = []
    @FocusState private var listFocused: Bool
    @State private var confirmsPush = false
    @State private var confirmsAbort = false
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

    /// Onay isteyen stash, etiket ve çalışma kopyası işlemleri.
    private enum Confirmation: Identifiable {
        case dropStash(GitStash), deleteTag(GitRef), pushTag(GitRef), removeWorktree(GitWorktree)
        case rebase(onto: GitRef, head: String)

        var id: String {
            switch self {
            case .dropStash(let stash): "stash-\(stash.id)"
            case .deleteTag(let ref): "sil-\(ref.full)"
            case .pushTag(let ref): "gonder-\(ref.full)"
            case .removeWorktree(let tree): "kopya-\(tree.path)"
            case .rebase(let ref, _): "rebase-\(ref.full)"
            }
        }

        var title: String {
            switch self {
            case .dropStash: String(localized: "Stash silinsin mi?")
            case .deleteTag: String(localized: "Etiket silinsin mi?")
            case .pushTag: String(localized: "Etiket uzak depoya gönderilsin mi?")
            case .removeWorktree: String(localized: "Çalışma kopyası kaldırılsın mı?")
            case .rebase(let ref, let head): String(localized: "\(head) dalı \(ref.name) üzerine taşınsın mı?")
            }
        }

        var action: String {
            switch self {
            case .dropStash: String(localized: "Stash'i sil")
            case .deleteTag: String(localized: "Etiketi sil")
            case .pushTag: String(localized: "git.push", defaultValue: "Gönder")
            case .removeWorktree: String(localized: "Kopyayı kaldır")
            case .rebase: String(localized: "Rebase yap")
            }
        }

        var message: String {
            switch self {
            case .dropStash(let stash): String(localized: "\(stash.title)\n\nStash'teki değişiklikler listeden kalkar. Sonuç iletisindeki komutla bir süre geri getirilebilir.")
            case .deleteTag(let ref): String(localized: "\(ref.name) etiketi yalnızca bu Mac'ten silinir; uzak depodaki etikete dokunulmaz. Gösterdiği commit silinmez.")
            case .pushTag(let ref): String(localized: "\(ref.name) etiketi uzak depoya gönderilir ve depoyu kullanan herkes görür. Gönderilmiş etiketi geri almak zordur.")
            case .removeWorktree(let tree):
                tree.branch.map { String(localized: "\(tree.path) klasörü kaldırılır. \($0) dalı silinmez. Klasörde kaydedilmemiş değişiklik varsa git kaldırmayı reddeder.") }
                    ?? String(localized: "\(tree.path) klasörü kaldırılır. Commit'leri silinmez. Klasörde kaydedilmemiş değişiklik varsa git kaldırmayı reddeder.")
            case .rebase(let ref, let head): String(localized: "\(head) dalının \(ref.name) dalında olmayan commit'leri \(ref.name) dalının ucuna yeniden yazılır; hash'leri değişir. Bu commit'ler henüz gönderilmemiş. Çakışma çıkarsa çakışma bölümünde çözersin ya da vazgeçersin.")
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
            case .branches: "Dallar"
            case .commits: "Commit’ler"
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
        case .rebase(let ref, _): await model.rebase(onto: ref)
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
                    Text("Bu klasörde bir Git deposu bulunamadı.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Surface.panel)
        // Claude bir turu bitirince yeni commit'ler görünsün diye çalışma durumu da anahtarın parçası.
        .task(id: "\(directory)|\(isWorking)|\(revision)") {
            await model.load(directory: directory)
            // Geliştirme argümanı `-firstcommit`: ilk commit'i seçer (ekran görüntüsü almak için).
            if CommandLine.arguments.contains("-firstcommit"), model.selectedID == nil { await model.select(model.commits.first?.id) }
            // Geliştirme argümanı `-mergeeditor`: çakışan ilk dosyayı birleştirme editöründe açar.
            if CommandLine.arguments.contains("-mergeeditor"), mergeFile == nil, let path = model.conflict?.files.last { mergeFile = MergeFile(path: path) }
        }
        .onChange(of: model.scope) { Task { await model.reload() } }
    }

    private var historyWithDeletionDialogs: some View {
        historyContent
            .confirmationDialog("Bu commit silinsin mi?", isPresented: Binding { model.pendingDrop != nil } set: { if !$0 { model.pendingDrop = nil } },
                                presenting: model.pendingDrop) { commit in
                Button("Commit'i sil", role: .destructive) { Task { await model.drop(commit) } }
                Button("Vazgeç", role: .cancel) {}
            } message: { commit in
                Text("\(commit.shortID) · \(commit.subject)\n\nCommit ve getirdiği değişiklikler \(model.headBranch?.name ?? String(localized: "bu")) dalının geçmişinden çıkarılır; sonraki commit'ler yeniden yazılır. Sonraki commit'ler buna dayanıyorsa işlem yapılmaz.")
            }
            .confirmationDialog(model.pendingBranchDeletion?.ref.kind == .remote ? "Dal uzak depodan silinsin mi?" : "Dal silinsin mi?",
                                isPresented: Binding { model.pendingBranchDeletion != nil } set: { if !$0 { model.pendingBranchDeletion = nil } },
                                presenting: model.pendingBranchDeletion) { deletion in
                let isRemote = deletion.ref.kind == .remote
                Button(deletion.unique > 0 ? "Yine de sil" : (isRemote ? "Uzak depodan sil" : "Dalı sil"), role: .destructive) { Task { await model.deleteBranch(deletion.ref) } }
                Button("Vazgeç", role: .cancel) {}
            } message: { deletion in
                Text(Self.deletionMessage(deletion))
            }
    }

    private var historyWithAlerts: some View {
        historyWithDeletionDialogs
            .alert("Değişiklikleri stash'le", isPresented: $asksStash) {
                TextField("İleti (isteğe bağlı)", text: $stashMessage)
                Button("Stash'le") { Task { await model.saveStash(message: stashMessage, includeUntracked: false) } }
                Button("Yeni dosyalarla birlikte stash'le") { Task { await model.saveStash(message: stashMessage, includeUntracked: true) } }
                Button("Vazgeç", role: .cancel) {}
            } message: {
                Text("Kaydedilmemiş değişiklikler bir kenara alınır ve çalışma kopyası temizlenir. Sonradan Stash'ler bölümünden geri uygularsın. Git'in izlemediği yeni dosyalar yalnızca ikinci seçenekle alınır.")
            }
            .alert(tagTarget?.commit.map { "\($0.shortID) commit'ine etiket ekle" } ?? "HEAD'e etiket ekle", isPresented: Binding { tagTarget != nil } set: { if !$0 { tagTarget = nil } },
                   presenting: tagTarget) { target in
                TextField("Etiket adı (ör. v1.2.0)", text: $tagName)
                TextField("Açıklama (isteğe bağlı)", text: $tagMessage)
                Button("Etiketi oluştur") { Task { await model.createTag(tagName, at: target.commit, message: tagMessage) } }
                    .disabled(tagName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Vazgeç", role: .cancel) {}
            } message: { target in
                Text("\(target.commit?.subject ?? String(localized: "Üzerinde olduğun commit")) etiketlenir. Açıklama yazarsan açıklamalı (annotated) etiket olur. Etiket yalnızca bu Mac'te oluşur; uzak depoya ayrıca gönderirsin.")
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
                TextField("Dal ara", text: $refFilter, prompt: Text("Dal ya da etiket"))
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
                    Button("Değişiklikleri stash'le…", systemImage: "tray.and.arrow.down") { stashMessage = ""; asksStash = true }
                    Button("HEAD'e etiket ekle…", systemImage: "tag") { tagName = ""; tagMessage = ""; tagTarget = TagTarget(commit: nil) }
                } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.trailing, 10)
                .disabled(isWorking || model.isSwitching)
                .help("Stash ya da etiket oluştur")
                .accessibilityLabel("Stash ya da etiket oluştur")
            }
            if model.worktrees.count > 1, let tree = model.currentWorktree { worktreeBanner(tree) }
            List(selection: Binding<HistoryModel.Scope?>(get: { model.scope }, set: { if let scope = $0 { model.scope = scope } })) {
                if !isFilteringRefs {
                    Label("HEAD (geçerli dal)", systemImage: "location").tag(HistoryModel.Scope.head)
                    Label("Bütün dallar", systemImage: "arrow.triangle.branch").tag(HistoryModel.Scope.all)
                }
                worktreeGroup
                refGroup(String(localized: "Yerel"), .local, key: "local", symbol: "arrow.triangle.branch")
                refGroup(String(localized: "Uzak"), .remote, key: "remote", symbol: "arrow.triangle.branch")
                refGroup(String(localized: "Etiketler"), .tag, key: "tags", symbol: "tag")
                stashGroup
                if isFilteringRefs, RefTree.filter(model.refs, query: refFilter).isEmpty, matching(model.stashes.map(\.title)).isEmpty {
                    Text("Eşleşen dal ya da etiket yok.").font(.caption).foregroundStyle(.secondary)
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
                Text(tree.isMain ? "Ana klasör" : "Çalışma kopyası").font(.caption2).foregroundStyle(.secondary)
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
            ? String(localized: "Şu an bakılan: ana klasör \(tree.name)")
            : String(localized: "Şu an bakılan: çalışma kopyası \(tree.name)"))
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
                Text("Çalışma kopyaları").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
    }

    private func worktreeRow(_ tree: GitWorktree) -> some View {
        let color = tint(of: tree)
        return HStack(spacing: 6) {
            Image(systemName: tree.isMain ? "house.fill" : "square.on.square.fill").foregroundStyle(color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(tree.name).lineLimit(1).truncationMode(.middle)
                Text(tree.isPrunable ? String(localized: "klasör yok") : (tree.branch ?? String(localized: "dalsız · \(tree.head.prefix(7))")))
                    .font(.caption2)
                    .foregroundStyle(tree.isPrunable ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if tree.isLocked { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary).accessibilityLabel("Kilitli") }
            if tree.isCurrent {
                Text("burada").font(.caption2.weight(.semibold)).padding(.horizontal, 5).padding(.vertical, 1)
                    .background(color.opacity(0.25), in: .capsule)
            }
        }
        .tag(HistoryModel.Scope.ref(tree.branch.map { "refs/heads/\($0)" } ?? tree.head))
        .help(tree.path)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([
            tree.isMain ? String(localized: "Ana klasör \(tree.name)") : String(localized: "Çalışma kopyası \(tree.name)"),
            tree.branch ?? String(localized: "dalsız"),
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
            Button("Çalışma kopyasını kaldır…", role: .destructive) { confirmation = .removeWorktree(tree) }
                .disabled(tree.isMain || tree.isCurrent || isWorking || model.isSwitching)
        }
    }

    /// Çalışma kopyasını yeni bir sekmede açar; proje klasörünün kendisiyse sıradan bir sekme olur.
    private func open(_ tree: GitWorktree, kind: Session.Kind) {
        let isProject = store.selectedProject?.path == tree.path
        store.addSession(kind, worktreePath: isProject ? nil : tree.path, branch: isProject ? nil : tree.branch)
    }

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
                Text("Stash'ler").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
    }

    private func stashRow(_ stash: GitStash) -> some View {
        let busy = isWorking || model.isSwitching
        return HStack(spacing: 6) {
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
            Button("Uygula ve listeden kaldır (pop)") { Task { await model.applyStash(stash, pop: true) } }.disabled(busy)
            Button("Uygula, listede kalsın (apply)") { Task { await model.applyStash(stash, pop: false) } }.disabled(busy)
            Divider()
            Button("Stash'i sil…", role: .destructive) { confirmation = .dropStash(stash) }.disabled(busy)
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
            Text(title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if !ref.track.isEmpty {
                Text(ref.track).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            if ref.kind == .local, let tree = model.otherWorktree(holding: ref.name) {
                Image(systemName: "square.on.square.fill")
                    .font(.caption2)
                    .foregroundStyle(tint(of: tree))
                    .help("\(tree.name) çalışma kopyasında açık")
                    .accessibilityLabel("\(tree.name) çalışma kopyasında açık")
            }
        }
        .tag(HistoryModel.Scope.ref(ref.full))
        .accessibilityLabel(ref.isHead ? String(localized: "\(ref.name), geçerli dal") : ref.name)
        .help(ref.name)
        .contextMenu {
            if ref.kind != .tag {
                Button(ref.kind == .remote ? "Yerel dal olarak al ve geç" : "Bu dala geç") { Task { await model.switchBranch(to: ref) } }
                    .disabled(ref.isHead || isWorking || model.isSwitching)
            }
            if !ref.isHead {
                let head = model.headBranch?.name ?? "HEAD"
                let blocked = isWorking || model.isSwitching || model.conflict != nil
                Divider()
                Button("\(ref.name) → \(head): birleştir (merge)") { Task { await model.merge(ref) } }
                    .disabled(blocked)
                if ref.kind != .tag {
                    Button("\(head) dalını \(ref.name) üzerine taşı (rebase)…") {
                        Task { if await model.canRebase(onto: ref) { confirmation = .rebase(onto: ref, head: head) } }
                    }
                    .disabled(blocked || model.headBranch == nil)
                }
                Divider()
            }
            if ref.kind == .local, let tree = model.otherWorktree(holding: ref.name) {
                Button("\(tree.name) kopyasını terminalde aç") { open(tree, kind: .shell) }
            } else if ref.kind != .tag, !ref.isHead {
                Button("Ayrı çalışma kopyasında aç") { openWorktree(for: ref) }
                    .disabled(isWorking || model.isSwitching)
            }
            Button("Adı kopyala") { copy(ref.name) }
            if ref.kind == .tag {
                Divider()
                Button("Etiketi uzak depoya gönder…") { confirmation = .pushTag(ref) }
                    .disabled(isWorking || model.isSwitching)
                Button("Etiketi sil…", role: .destructive) { confirmation = .deleteTag(ref) }
                    .disabled(isWorking || model.isSwitching)
            }
            if ref.kind != .tag {
                Divider()
                Button(ref.kind == .remote ? "Uzak depodan sil…" : "Dalı sil…", role: .destructive) { Task { await model.requestDeletion(of: ref) } }
                    .disabled(ref.isHead || isWorking || model.isSwitching)
            }
        }
    }

    // MARK: Commit listesi

    private var scopeLabel: String {
        switch model.scope {
        case .head: "HEAD"
        case .all: String(localized: "Bütün dallar")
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
                if model.scope != .head { Text(scopeLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                if let target = model.switchTarget {
                    Button("Bu dala geç") { Task { await model.switchBranch(to: target) } }
                        .controlSize(.small)
                        .disabled(isWorking || model.isSwitching)
                        .help(isWorking ? "Claude çalışırken dal değiştirilmez" : "Çalışma kopyasını \(target.name) dalına geçirir; kaydedilmemiş değişiklikler ezilecekse git reddeder")
                }
                if model.isLoading || model.isSwitching { ProgressView().controlSize(.small) }
                remoteMenu
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            if let notice = model.notice {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(notice).font(.caption).textSelection(.enabled).lineLimit(4)
                    Spacer(minLength: 0)
                    Button { model.notice = nil } label: { Glyph("close", 13) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("İletiyi kapat")
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
                .onAppear { AccessibilityNotification.Announcement(notice).post() }
            }
            if let conflict = model.conflict { conflictSection(conflict) }
            Divider()
            let visible = model.visible
            if visible.isEmpty, !model.showsWorkingCopy {
                ContentUnavailableView(model.commits.isEmpty ? "Commit yok" : "Eşleşen commit yok", systemImage: "clock")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            if model.showsWorkingCopy { workingCopyRow }
                            ForEach(visible, id: \.commit.id) { entry in
                                commitRow(entry.commit, entry.row)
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

    /// Uzak depo işlemleri ve yenileme. Claude çalışırken ve başka bir işlem sürerken uzak depo işlemleri kapalıdır.
    private var remoteMenu: some View {
        let head = model.headBranch
        let isBlocked = isWorking || model.isSwitching || model.conflict != nil
        return Menu {
            Button("Uzak depoya bak (fetch)") { Task { await model.perform(.fetch) } }.disabled(isBlocked)
            Section(head.map { String(localized: "\($0.name) dalı") } ?? String(localized: "Dal dalı")) {
                Button("Çek (git ayarındaki yöntemle)") { Task { await model.perform(.pull(.configured)) } }
                Button("Merge ile çek") { Task { await model.perform(.pull(.merge)) } }
                Button("Rebase ile çek") { Task { await model.perform(.pull(.rebase)) } }
                Button("Gönder…") { confirmsPush = true }
            }
            .disabled(isBlocked || head == nil)
            Divider()
            Button("Listeyi yenile") { Task { await model.reload() } }
        } label: {
            Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Fetch, çekme yöntemi, gönderme ve yenileme")
        .accessibilityLabel("Uzak depo işlemleri")
        .confirmationDialog("\(head?.name ?? "") dalı uzak depoya gönderilsin mi?", isPresented: $confirmsPush) {
            Button(String(localized: "git.push", defaultValue: "Gönder")) { Task { await model.perform(.push) } }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text(pushMessage(head))
        }
    }

    // MARK: Çakışma

    /// Yarım kalan işlem: önce Claude ile çözme önerilir; her dosya elle de çözülebilir.
    private func conflictSection(_ conflict: ConflictState) -> some View {
        let busy = isWorking || model.isSwitching
        let isRebase = conflict.operation == .rebase
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: conflict.files.isEmpty ? "checkmark.circle" : "exclamationmark.triangle.fill")
                    .foregroundStyle(conflict.files.isEmpty ? .green : .orange)
                    .accessibilityHidden(true)
                Text(conflict.files.isEmpty
                    ? "Yarım kalan \(conflict.operation.label): bütün çakışmalar çözüldü."
                    : "Yarım kalan \(conflict.operation.label): \(conflict.files.count) dosyada çakışma var.")
                    .font(.callout.weight(.semibold))
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                if !conflict.files.isEmpty {
                    Button("Claude ile çöz", systemImage: "sparkle") { askClaude(conflict) }
                        .buttonStyle(.borderedProminent)
                        .help("Çakışan dosyaları çözmesi için Claude'a bir istem yazar; tamamlama kararı sende kalır")
                }
                Button("Devam et") { Task { await model.continueConflict() } }
                    .disabled(!conflict.files.isEmpty)
                    .help(conflict.files.isEmpty ? "Yarım kalan \(conflict.operation.label) tamamlanır" : "Önce bütün çakışmaları çöz")
                Button("Vazgeç…", role: .destructive) { confirmsAbort = true }
                    .help("İşlemden vazgeçer; depo işlem başlamadan önceki haline döner")
            }
            .controlSize(.small)
            .disabled(busy)
            if !conflict.files.isEmpty {
                Text("Önerilen: Claude çakışmaları çözsün, sen sonucu Değişiklikler panelinde gözden geçirip Devam et'e bas. İstersen her dosyayı sağındaki menüden elle çöz; birleştirme editörü satır satır seçtirir.")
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
                                    Button("Birleştirme editöründe çöz…") { mergeFile = MergeFile(path: path) }
                                    Divider()
                                    Button("Editörde aç") {
                                        FileLink(path: directory + "/" + path, line: GitService.firstConflictLine(of: path, in: directory)).open(with: store.preferences.editor)
                                    }
                                    Button("Düzenledim: çözüldü olarak işaretle") { Task { await model.markResolved(path) } }
                                    Divider()
                                    Button(isRebase ? "Üzerine taşınan dalın halini al" : "Bu daldaki halini al") { Task { await model.resolve(path, taking: .ours) } }
                                    Button(isRebase ? "Kendi commit'imin halini al" : "Gelen halini al") { Task { await model.resolve(path, taking: .theirs) } }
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
            MergeEditor(path: file.path, directory: directory, isRebase: isRebase) { text in
                Task { await model.saveMerge(file.path, text: text) }
            }
        }
        .confirmationDialog(conflict.operation == .stash ? "Stash uygulamasından vazgeçilsin mi?" : "Yarım kalan \(conflict.operation.label) işleminden vazgeçilsin mi?", isPresented: $confirmsAbort) {
            Button("Vazgeç ve geri al", role: .destructive) { Task { await model.abortConflict() } }
            Button("Sürdür", role: .cancel) {}
        } message: {
            Text("Depo işlem başlamadan önceki haline döner. Bu işlem sırasında çakışmaları çözmek için yaptığın düzenlemeler kaybolur.")
        }
    }

    /// Etkin sekme Claude ise istem oraya yazılır (Return'e kullanıcı basar); değilse yeni bir Claude sekmesi istemle açılır.
    private func askClaude(_ conflict: ConflictState) {
        let prompt = GitService.conflictPrompt(conflict, directory: directory)
        if let session = store.activeSession, session.kind == .claude {
            store.requestInput(prompt)
            model.notice = String(localized: "İstem Claude sekmesine yazıldı; göndermek için Return'e bas.")
        } else {
            store.addSession(.claude, initialPrompt: prompt)
            model.notice = String(localized: "Çakışmaları çözmesi için yeni bir Claude sekmesi açıldı.")
        }
    }

    private func pushMessage(_ head: GitRef?) -> String {
        guard let head else { return "" }
        let ahead = head.track.split(separator: " ").first { $0.hasPrefix("↑") }.map { String($0.dropFirst()) }
        if let ahead { return BottomBar.pushMessage(ahead: Int(ahead) ?? 0) }
        if head.track.isEmpty, !model.refs.contains(where: { $0.kind == .remote && GitService.localName(ofRemote: $0.name) == head.name }) {
            return String(localized: "Bu dal uzak depoda yok; oluşturulacak.") + " " + BottomBar.pushMessage(ahead: 0)
        }
        return BottomBar.pushMessage(ahead: 0)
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
        // İlk commit'in üstünde commit edilmemiş dosyalar satırı vardır.
        if offset < 0, model.showsWorkingCopy, model.selectedID == nil || model.selectedID == model.visible.first?.commit.id {
            Task { await model.select(nil) }
            return .handled
        }
        guard let id = model.neighbor(offset) else { return .ignored }
        Task { await model.select(id) }
        proxy.scrollTo(id)
        return .handled
    }

    private func commitRow(_ commit: GitCommit, _ row: GraphRow?) -> some View {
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
        .contextMenu {
            Button("Hash'i kopyala") { copy(commit.id) }
            Button("Claude'a gönder") { store.requestInput(String(localized: "\(commit.shortID) commit'i (\(commit.subject)) hakkında: ")) }
                .disabled(store.activeSession == nil)
            Divider()
            Button("Bu commit'e etiket ekle…") { tagName = ""; tagMessage = ""; tagTarget = TagTarget(commit: commit) }
                .disabled(isWorking || model.isSwitching)
            Button("Cherry-pick: bu dala uygula") { Task { await model.cherryPick(commit) } }
                .disabled(isWorking || model.isSwitching || commit.isMerge)
            Button("Revert: geri alan commit oluştur") { Task { await model.revert(commit) } }
                .disabled(isWorking || model.isSwitching || commit.isMerge)
            Button("Commit'i sil…", role: .destructive) { Task { await model.requestDrop(commit) } }
                .disabled(isWorking || model.isSwitching)
        }
        .help(model.unpushed.contains(commit.id) ? "Bu commit henüz uzak depoya gönderilmedi" : "")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .id(commit.id)
    }

    private static let locale = AppLanguage.locale

    static func deletionMessage(_ deletion: HistoryModel.BranchDeletion) -> String {
        let name = deletion.ref.name
        if deletion.ref.kind == .remote {
            let shared = String(localized: "\(name) uzak depodan silinir; bu, depoyu kullanan herkesi etkiler. Yerel dalın varsa silinmez.")
            return shared + "\n\n" + (deletion.unique > 0
                ? String(localized: "Son fetch'e göre bu dalda bu Mac'teki başka hiçbir dalda olmayan \(deletion.unique) commit var; silinirse onlara yalnızca hash'leriyle ulaşılır.")
                : String(localized: "Son fetch'e göre bütün commit'leri bu Mac'te başka bir dalda da duruyor."))
        }
        return deletion.unique > 0
            ? String(localized: "\(name) dalında başka hiçbir dalda ya da uzak depoda olmayan \(deletion.unique) commit var. Dal silinirse bu commit'lere yalnızca hash'leriyle ulaşılır ve git bir süre sonra onları temizler.")
            : String(localized: "\(name) yerel dalı silinir. Bütün commit'leri başka bir dalda ya da uzak depoda duruyor; hiçbir commit kaybolmaz. Uzak depodaki dal silinmez.")
    }

    static func dateLabel(_ date: Date, now: Date = Date()) -> String {
        if now.timeIntervalSince(date) < 24 * 3600, now >= date {
            return date.formatted(Date.RelativeFormatStyle(presentation: .numeric, unitsStyle: .abbreviated, locale: locale))
        }
        return date.formatted(Date.FormatStyle(date: .numeric, time: .shortened, locale: locale))
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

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
                            Text("ilk ebeveyne göre").font(.caption).foregroundStyle(.secondary)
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
        } else if !model.uncommitted.isEmpty {
            CommitForm(store: store, model: model, project: project, message: $commitMessage, excluded: $excluded, isWorking: isWorking)
        } else {
            ContentUnavailableView("Commit seç", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                   description: Text("Commit edilmemiş dosya yok. Bir commit'in dosyalarını görmek için listeden seç."))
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
