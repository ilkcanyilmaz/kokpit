import SwiftUI

/// Push penceresi: hangi commit'lerin ve dosyaların nereye gideceğini gösterir. Yalnızca burada görünen commit'ler gönderilir.
struct PushSheet: View {
    let center: GitCenter
    let request: PushRequest
    @State private var plan: PushPlan?
    @State private var problem: String?
    @State private var uncommitted = 0
    /// Uzak depo yoklanıyor; bitene kadar "geride" bilgisi eski olabilir.
    @State private var isChecking = false
    @State private var checkFailed = false
    @State private var selectedID: GitCommit.ID?
    @State private var commitFiles: [ChangedFile] = []
    @State private var pushesTags = false
    @State private var tags = PushTags.branch
    @State private var shownFile: ShownFile?
    @Environment(\.dismiss) private var dismiss

    private struct ShownFile: Identifiable {
        var file: ChangedFile
        var detail: CommitDetail
        var id: String { "\(detail.commit.id)|\(file.path)" }
    }

    private var directory: String { request.directory }
    private var canPush: Bool {
        guard let plan, !center.isBusy(in: directory) else { return false }
        return plan.total > 0 || plan.createsBranch || pushesTags
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let plan {
                HStack(spacing: 0) {
                    commitColumn(plan).frame(maxWidth: .infinity)
                    Divider()
                    fileColumn(plan).frame(maxWidth: .infinity)
                }
                .frame(maxHeight: .infinity)
                notes(plan)
            } else if let problem {
                ContentUnavailableView("Push edilemiyor", systemImage: "arrow.up.circle", description: Text(problem)).frame(maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footer
        }
        .frame(width: 960, height: 560)
        .background(Surface.panel)
        .task { await load() }
        .sheet(item: $shownFile) { CommitDiffSheet(file: $0.file, detail: $0.detail, directory: directory) }
    }

    private func load() async {
        await readPlan()
        guard let plan else { return }
        uncommitted = await GitService.changes(in: directory).files.count
        // Yalnızca "geride misin" bilgisini tazeler; gidecek commit'ler değişmez.
        isChecking = true
        defer { isChecking = false }
        guard !plan.createsBranch else { return }
        checkFailed = await !GitService.runRemote(["fetch", plan.remote], in: directory, timeout: .seconds(30)).ok
        if !Task.isCancelled, !checkFailed { await readPlan() }
    }

    private func readPlan() async {
        do {
            let loaded = try await GitService.pushPlan(for: request.branch, in: directory)
            guard !Task.isCancelled else { return }
            plan = loaded
        } catch {
            problem = error.message
        }
    }

    // MARK: Parçalar

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Commit'leri push et").font(.title3.weight(.semibold))
            HStack(spacing: 7) {
                Glyph("branch", 14).foregroundStyle(Surface.accent).accessibilityHidden(true)
                Text(request.branch).fontWeight(.semibold)
                if let plan {
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary).accessibilityLabel("hedef")
                    Text(verbatim: "\(plan.remote) :").foregroundStyle(.secondary)
                    Text(plan.target).fontWeight(.semibold).foregroundStyle(Surface.accent)
                    if plan.createsBranch {
                        Text("yeni branch").font(.caption).padding(.horizontal, 7).padding(.vertical, 2).background(Surface.accent.opacity(0.18), in: .capsule)
                    }
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 13)
    }

    private func commitColumn(_ plan: PushPlan) -> some View {
        VStack(spacing: 0) {
            Button { select(nil, plan) } label: {
                HStack(spacing: 9) {
                    Image(systemName: "arrow.up").foregroundStyle(Surface.done).accessibilityHidden(true)
                    Text(plan.total == 0 ? "Gidecek yeni commit yok" : "Gidecek \(plan.total) commit").fontWeight(.semibold)
                    Spacer(minLength: 4)
                    if plan.total > 0 { Text("bütün dosyalar").font(.caption).foregroundStyle(.secondary) }
                }
                .padding(.horizontal, 16)
                .frame(height: 36)
                .background(selectedID == nil && plan.total > 0 ? AnyShapeStyle(.tint.opacity(0.22)) : AnyShapeStyle(.clear))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selectedID == nil ? .isSelected : [])
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(plan.commits) { commitRow($0, plan) }
                    if plan.total > plan.commits.count {
                        Text("ve \(plan.total - plan.commits.count) commit daha").font(.caption).foregroundStyle(.secondary).padding(10)
                    }
                }
            }
        }
    }

    private func commitRow(_ commit: GitCommit, _ plan: PushPlan) -> some View {
        Button { select(commit, plan) } label: {
            HStack(spacing: 12) {
                Circle().strokeBorder(.blue, lineWidth: 1.5).frame(width: 9, height: 9).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(commit.subject).lineLimit(1)
                    Text("\(Text(commit.shortID).monospaced()) · \(commit.author) · \(HistoryPane.dateLabel(commit.date))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .frame(height: 46)
            .background(selectedID == commit.id ? AnyShapeStyle(.tint.opacity(0.22)) : AnyShapeStyle(.clear))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(commit.subject)
        .accessibilityAddTraits(selectedID == commit.id ? .isSelected : [])
    }

    private func select(_ commit: GitCommit?, _ plan: PushPlan) {
        selectedID = commit?.id
        commitFiles = []
        guard let commit else { return }
        Task {
            let files = await GitService.changes(from: commit.parents.first ?? GitService.emptyTree, to: commit.id, in: directory)
            if selectedID == commit.id { commitFiles = files }
        }
    }

    private func fileColumn(_ plan: PushPlan) -> some View {
        let files = selectedID == nil ? plan.files : commitFiles
        return VStack(spacing: 0) {
            HStack {
                Text("\(files.count) dosya").foregroundStyle(.secondary)
                Spacer()
                LineCounts(files)
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .frame(height: 36)
            ScrollView {
                ChangedFileTree(files: files) { file in
                    let commit = plan.commits.first { $0.id == selectedID }
                    shownFile = ShownFile(file: file, detail: CommitDetail(commit: commit ?? GitCommit(id: plan.tip, subject: "\(plan.branch) → \(plan.targetName)"), message: "", files: files,
                                                                           base: commit.map { $0.parents.first ?? GitService.emptyTree } ?? plan.base))
                }
            }
        }
    }

    @ViewBuilder
    private func notes(_ plan: PushPlan) -> some View {
        let lines = notes(for: plan)
        if !lines.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                ForEach(lines, id: \.text) { line in
                    Label(line.text, systemImage: "info.circle").foregroundStyle(line.isWarning ? Surface.waiting : Surface.muted)
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
        }
    }

    private func notes(for plan: PushPlan) -> [(text: String, isWarning: Bool)] {
        var lines: [(String, Bool)] = []
        if plan.behind > 0 {
            lines.append((String(localized: "\(plan.targetName) üzerinde sende olmayan \(plan.behind) commit var; önce onları alman gerekecek. Push reddedilirse bildirimden tek tıkla alıp yeniden gönderirsin."), true))
        }
        if checkFailed { lines.append((String(localized: "\(plan.remote) yanıt vermedi; liste son fetch'e göre."), true)) }
        if let other = plan.otherUpstream {
            lines.append((String(localized: "\(plan.branch) şu an \(other) branch'ini izliyor. Push ona değil, \(plan.targetName) branch'ine gider ve bundan sonra onu izler."), false))
        } else if plan.createsBranch {
            lines.append((String(localized: "\(plan.target) branch'i \(plan.remote) üzerinde yok; push onu oluşturur."), false))
        }
        if uncommitted > 0 { lines.append((String(localized: "Commit edilmemiş \(uncommitted) dosya bu push'a girmez."), true)) }
        return lines
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Toggle("Push tags", isOn: $pushesTags).toggleStyle(.checkbox)
            Picker("Hangi tag'ler", selection: $tags) {
                Text("Bu branch'in tag'leri").tag(PushTags.branch)
                Text("Bütün tag'ler").tag(PushTags.all)
            }
            .labelsHidden()
            .fixedSize()
            .disabled(!pushesTags)
            .help("Bu branch'in tag'leri: push edilen commit'lerdeki annotated tag'ler. Bütün tag'ler: repodaki her tag.")
            if isChecking {
                ProgressView().controlSize(.small)
                Text("remote yoklanıyor").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Vazgeç", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(String(localized: "Push")) {
                guard let plan else { return }
                let tags = pushesTags ? tags : nil, center = center, directory = directory
                dismiss()
                Task { await center.push(plan, tags: tags, in: directory) }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!canPush)
        }
        .controlSize(.large)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }
}
