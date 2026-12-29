import Foundation
import Observation

/// Proje klasörünün altındaki bir git deposu. Proje kökü depo olmadığında (birkaç deponun durduğu üst klasör) kullanılır.
struct GitRepo: Identifiable, Hashable, Sendable {
    var path: String
    /// Proje köküne göre yol: `services/example-api`.
    var relative: String

    var id: String { path }
    var name: String { URL(filePath: path).lastPathComponent }
}

enum RepoFinder {
    /// İçine bakılmayan klasörler: bağımlılıklar ve derleme çıktıları.
    static let skipped: Set<String> = ["node_modules", "Pods", "build", "DerivedData", "vendor", "dist", "target"]

    /// Kökün altındaki depoları bulur. Bulunan deponun içine girilmez; gizli klasörler atlanır.
    /// Yalnızca `.git` klasörü olanlar sayılır: `.git` dosyası olan klasörler başka bir deponun çalışma kopyasıdır
    /// (`git worktree`) ve aynı commit'leri ikinci kez gösterirdi.
    static func find(under root: String, maxDepth: Int = 3, fileManager: FileManager = .default) -> [GitRepo] {
        var found: [GitRepo] = []
        func visit(_ directory: String, _ relative: String, _ depth: Int) {
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: directory + "/.git", isDirectory: &isDirectory) {
                if isDirectory.boolValue, !relative.isEmpty { found.append(GitRepo(path: directory, relative: relative)) }
                return
            }
            guard depth < maxDepth, let names = try? fileManager.contentsOfDirectory(atPath: directory) else { return }
            for name in names.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) where !name.hasPrefix(".") && !skipped.contains(name) {
                let child = directory + "/" + name
                var childIsDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: child, isDirectory: &childIsDirectory), childIsDirectory.boolValue else { continue }
                visit(child, relative.isEmpty ? name : relative + "/" + name, depth + 1)
            }
        }
        visit(root, "", 0)
        return found
    }
}

/// Birkaç depoda aynı adla bulunan dal ya da etiket.
struct MergedRef: Identifiable, Hashable, Sendable {
    var full: String
    var name: String
    var kind: GitRef.Kind
    /// Bu adı taşıyan depolar (depo listesindeki sıralarıyla).
    var repos: [Int]
    /// Çalışma kopyası bu dalın üzerinde olan depolar.
    var heads: [Int] = []

    var id: String { full }
}

/// Birleşik listedeki bir commit ve ait olduğu depo.
struct RepoCommit: Identifiable, Hashable, Sendable {
    var repo: Int
    var commit: GitCommit

    var id: String { Self.key(repo, commit.id) }
    static func key(_ repo: Int, _ hash: String) -> String { "\(repo):\(hash)" }
}

enum MultiRepo {
    static func mergeRefs(_ perRepo: [[GitRef]]) -> [MergedRef] {
        var merged: [String: MergedRef] = [:]
        var order: [String] = []
        for (index, refs) in perRepo.enumerated() {
            for ref in refs {
                if merged[ref.full] == nil {
                    merged[ref.full] = MergedRef(full: ref.full, name: ref.name, kind: ref.kind, repos: [])
                    order.append(ref.full)
                }
                merged[ref.full]?.repos.append(index)
                if ref.isHead { merged[ref.full]?.heads.append(index) }
            }
        }
        return order.compactMap { merged[$0] }
    }

    /// Depoların geçmişlerini tarihe göre tek listede birleştirir. Her deponun kendi sırası korunur (çocuk, ebeveyninden
    /// önce gelir); böylece grafik her depo için doğru çizilir.
    /// `truncated`: geçmişi sınırda kesilen depolar. Onların en eski commit'inden daha eski satırlar atılır; yoksa o
    /// tarihten sonrası için liste eksik depoları varmış gibi gösterirdi.
    static func mergeLogs(_ logs: [[GitCommit]], truncated: Set<Int> = []) -> [RepoCommit] {
        let cutoff = truncated.compactMap { logs.indices.contains($0) ? logs[$0].last?.date : nil }.max()
        var positions = Array(repeating: 0, count: logs.count)
        var result: [RepoCommit] = []
        while true {
            var best: Int?
            for index in logs.indices where positions[index] < logs[index].count {
                if let current = best {
                    if logs[index][positions[index]].date > logs[current][positions[current]].date { best = index }
                } else {
                    best = index
                }
            }
            guard let best else { break }
            let commit = logs[best][positions[best]]
            positions[best] += 1
            if let cutoff, commit.date < cutoff { continue }
            result.append(RepoCommit(repo: best, commit: commit))
        }
        return result
    }

    /// Grafik çizimi için kimlikler depoya göre ayrıştırılır: aynı hash iki depoda olsa bile karışmaz.
    static func graph(_ commits: [RepoCommit]) -> [GraphRow] {
        GitGraph.layout(commits.map { item in
            GitCommit(id: item.id, parents: item.commit.parents.map { RepoCommit.key(item.repo, $0) })
        })
    }

    /// Bir dalın yanında gösterilen depo adları; dal bütün depolardaysa boş.
    static func repoLabel(of ref: MergedRef, repos: [GitRepo]) -> String {
        ref.repos.count == repos.count ? "" : ref.repos.compactMap { repos.indices.contains($0) ? repos[$0].name : nil }.joined(separator: ", ")
    }

    static func switchSummary(branch: String, done: [String], already: [String], failed: [(repo: String, message: String)]) -> String {
        var parts: [String] = []
        if !done.isEmpty { parts.append(String(localized: "\(done.count) repoda \(branch) branch'ine geçildi.")) }
        if !already.isEmpty { parts.append(String(localized: "\(already.count) repo zaten bu branch'teydi.")) }
        if !failed.isEmpty {
            parts.append(String(localized: "\(failed.count) repoda checkout yapılamadı, hiçbir şey değişmedi: ") + failed.map { "\($0.repo) (\($0.message))" }.joined(separator: "; "))
        }
        return parts.joined(separator: " ")
    }
}

/// Çok depolu Git görünümünün durumu: bütün depoların dalları ve tarihe göre birleştirilmiş geçmişi.
@MainActor
@Observable
final class MultiRepoModel {
    static let pageSize = 200

    private(set) var repos: [GitRepo] = []
    private(set) var refsByRepo: [[GitRef]] = []
    private(set) var refs: [MergedRef] = []
    private(set) var commits: [RepoCommit] = []
    private(set) var rows: [GraphRow] = []
    private(set) var isLoading = false
    private(set) var detail: CommitDetail?
    private(set) var selectedID: RepoCommit.ID?
    var scope: HistoryModel.Scope = .head
    var filter = ""

    let center: GitCenter

    init(center: GitCenter = GitCenter()) { self.center = center }

    /// Repolardan birinde bir git işlemi sürüyor.
    var isBusy: Bool { repos.contains { center.isBusy(in: $0.path) } }

    private var trimmedFilter: String { filter.trimmingCharacters(in: .whitespaces) }
    var showsGraph: Bool { trimmedFilter.isEmpty }
    var laneCount: Int { min(rows.map(\.laneCount).max() ?? 1, 10) }

    var visible: [(item: RepoCommit, row: GraphRow?)] {
        let query = trimmedFilter
        if query.isEmpty { return zip(commits, rows).map { ($0, $1) } }
        return commits.filter {
            $0.commit.subject.localizedStandardContains(query) || $0.commit.author.localizedStandardContains(query)
                || $0.commit.id.hasPrefix(query.lowercased()) || (repos.indices.contains($0.repo) && repos[$0.repo].name.localizedStandardContains(query))
        }.map { ($0, nil) }
    }

    var selected: RepoCommit? { commits.first { $0.id == selectedID } }

    func load(repos: [GitRepo]) async {
        if repos != self.repos {
            self.repos = repos
            // Eski commit'ler eski depo sırasına bağlıdır; yenisiyle birlikte çizilmez.
            commits = []
            rows = []
            scope = .head
            selectedID = nil
            detail = nil
        }
        await reload()
    }

    func reload() async {
        let repos = repos, scope = scope, limit = Self.pageSize
        isLoading = true
        defer { isLoading = false }
        let loaded = await withTaskGroup(of: (Int, [GitRef], [GitCommit]).self) { group in
            for (index, repo) in repos.enumerated() {
                group.addTask {
                    let refs = await GitService.refs(in: repo.path)
                    // Seçili dal bu depoda yoksa depo listeye hiç girmez.
                    if case .ref(let full) = scope, !refs.contains(where: { $0.full == full }) { return (index, refs, []) }
                    let log = await GitService.history(revision: scope.revision, limit: limit + 1, in: repo.path) ?? []
                    return (index, refs, log)
                }
            }
            var results = Array(repeating: ([GitRef](), [GitCommit]()), count: repos.count)
            for await (index, refs, log) in group { results[index] = (refs, log) }
            return results
        }
        guard repos == self.repos, scope == self.scope, !Task.isCancelled else { return }
        refsByRepo = loaded.map(\.0)
        refs = MultiRepo.mergeRefs(refsByRepo)
        let truncated = Set(loaded.indices.filter { loaded[$0].1.count > limit })
        commits = MultiRepo.mergeLogs(loaded.map { Array($0.1.prefix(limit)) }, truncated: truncated)
        rows = MultiRepo.graph(commits)
        if let selectedID, !commits.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
            detail = nil
        }
    }

    func select(_ id: RepoCommit.ID?) async {
        selectedID = id
        guard let item = selected, repos.indices.contains(item.repo) else {
            detail = nil
            return
        }
        let loaded = await GitService.detail(of: item.commit, in: repos[item.repo].path)
        if selectedID == id { detail = loaded }
    }

    /// Dalı taşıyan her depoda o dala geçer. Zorlama yok: git'in reddettiği depoda hiçbir şey değişmez ve nedeni bildirilir.
    func switchEverywhere(to ref: MergedRef) async {
        let repos = repos, refsByRepo = refsByRepo
        let involved = ref.repos.filter { repos.indices.contains($0) }
        guard ref.kind != .tag, let first = involved.first else { return }
        let branch = ref.kind == .remote ? GitService.localName(ofRemote: ref.name) : ref.name
        await center.run("Checkout", String(localized: "Checkout yapılıyor…"), detail: branch, in: repos[first].path, alsoIn: involved.dropFirst().map { repos[$0].path }, touchesFiles: true) { _ in
            var done: [String] = [], already: [String] = [], failed: [(repo: String, message: String)] = []
            for index in involved {
                let repo = repos[index], existing = refsByRepo[index]
                guard let target = existing.first(where: { $0.full == ref.full }) else { continue }
                if existing.contains(where: { $0.kind == .local && $0.name == branch && $0.isHead }) {
                    already.append(repo.name)
                    continue
                }
                do throws(GitFailure) {
                    try await GitService.switchBranch(to: target, existing: existing, in: repo.path)
                    done.append(repo.name)
                } catch {
                    failed.append((repo.name, error.message.split(separator: "\n").first.map(String.init) ?? error.message))
                }
            }
            return GitReport(failed.isEmpty ? .success : .info, failed.isEmpty ? String(localized: "Checkout tamamlandı") : String(localized: "Checkout bazı repolarda yapılamadı"),
                             MultiRepo.switchSummary(branch: branch, done: done, already: already, failed: failed))
        }
        await reload()
    }

    /// Bütün depolarda `git fetch`. Çalışma kopyalarına dokunmaz.
    func fetchAll() async {
        let repos = repos
        guard let first = repos.first else { return }
        await center.run("Fetch", String(localized: "Fetch ediliyor…"), detail: String(localized: "\(repos.count) repo"), in: first.path, alsoIn: repos.dropFirst().map(\.path), network: true,
                         retry: { [weak self] in Task { await self?.fetchAll() } }) { _ in
            let failed = await withTaskGroup(of: String?.self) { group in
                for repo in repos {
                    group.addTask {
                        do {
                            try await GitService.fetch(in: repo.path)
                            return nil
                        } catch {
                            return repo.name
                        }
                    }
                }
                var names: [String] = []
                for await name in group { if let name { names.append(name) } }
                return names.sorted()
            }
            return failed.isEmpty ? GitReport(.success, String(localized: "Fetch tamamlandı"), String(localized: "\(repos.count) repo güncellendi (fetch)."))
                : GitReport(.failure, String(localized: "Fetch bazı repolarda yapılamadı"), String(localized: "\(repos.count - failed.count) repo güncellendi; fetch edilemeyenler: \(failed.joined(separator: ", "))."))
        }
        await reload()
    }
}
