import Foundation
import Observation

/// Bir dal, uzak dal ya da etiket.
struct GitRef: Identifiable, Hashable, Sendable {
    enum Kind: Sendable { case local, remote, tag }

    /// Tam ad: `refs/heads/main`.
    var full: String
    /// Kısa ad: `main`, `origin/main`, `v1.0`.
    var name: String
    var kind: Kind
    /// Çalışma kopyasının üzerinde olduğu dal.
    var isHead = false
    /// Uzak dala göre durum: `↑2 ↓4`; eşitse ya da uzak dal yoksa boş.
    var track = ""
    /// İzlenen uzak dal: `origin/main`. Uzak dal silinmişse de durur; o zaman `isGone` doğrudur.
    var upstream: String?
    var isGone = false
    /// Gösterdiği nesne.
    var tip = ""
    var id: String { full }

    /// Uzak dalda olmayan, gönderilecek commit sayısı.
    var ahead: Int { count(after: "↑") }
    /// Uzak dalda olup burada olmayan commit sayısı (son fetch'e göre).
    var behind: Int { count(after: "↓") }

    private func count(after arrow: Character) -> Int {
        track.split(separator: " ").first { $0.first == arrow }.flatMap { Int($0.dropFirst()) } ?? 0
    }
}

struct GitCommit: Identifiable, Hashable, Sendable {
    var id: String
    var parents: [String] = []
    var author = ""
    var date = Date(timeIntervalSince1970: 0)
    /// Bu commit'i gösteren dallar ve etiketler, kısa adlarıyla.
    var refs: [String] = []
    var subject = ""

    var shortID: String { String(id.prefix(8)) }
    var isMerge: Bool { parents.count > 1 }
}

/// Yarım kalmış bir birleştirme, rebase, cherry-pick ya da revert ve çakışan dosyaları.
struct ConflictState: Equatable, Sendable {
    enum Operation: Sendable {
        case merge, rebase, cherryPick, revert
        /// Uygulanan stash çakıştı: yarım bir git işlemi yoktur, yalnızca çözülmemiş dosyalar vardır.
        case stash

        var label: String {
            switch self {
            case .merge: "merge"
            case .rebase: "rebase"
            case .cherryPick: "cherry-pick"
            case .revert: "revert"
            case .stash: "stash apply"
            }
        }
    }

    var operation: Operation
    /// Hâlâ çözülmemiş dosyalar; boşsa işlem tamamlanmaya hazırdır.
    var files: [String]
}

/// Stash listesindeki bir kayıt.
struct GitStash: Identifiable, Hashable, Sendable {
    /// Listedeki sırası: `stash@{0}` en yenisidir ve her yeni stash'te kayar.
    var index: Int
    /// Stash commit'inin hash'i; sıra kaysa da değişmez.
    var id: String
    var date: Date
    /// `WIP on main: …` ya da `On main: <ileti>`.
    var message: String

    var reference: String { "stash@{\(index)}" }

    /// İletinin `On <dal>: ` önekinden sonrası; kullanıcı ileti yazmadıysa git'in ürettiği metin.
    var title: String {
        guard message.hasPrefix("On "), let colon = message.range(of: ": ") else { return message }
        return String(message[colon.upperBound...])
    }
}

/// Deponun çalışma kopyalarından biri (ana klasör ya da `git worktree` ile açılmış bir klasör).
struct GitWorktree: Identifiable, Hashable, Sendable {
    var path: String
    var head: String
    /// Üzerinde olunan dalın kısa adı; detached HEAD ise `nil`.
    var branch: String?
    /// Deponun asıl klasörü (listede ilk sırada).
    var isMain = false
    /// Panelin şu an baktığı klasör.
    var isCurrent = false
    var isLocked = false
    /// Klasörü silinmiş, kaydı kalmış.
    var isPrunable = false

    var id: String { path }
    var name: String { URL(filePath: path).lastPathComponent }
}

/// Bir commit satırının grafikteki çizimi. Şeritler soldan sağa 0'dan numaralanır.
struct GraphRow: Equatable, Sendable {
    /// Commit noktasının şeridi.
    var column: Int
    /// Üstten gelip bu commit'te biten şeritler.
    var incoming: [Int] = []
    /// Bu satırdan dokunmadan geçen şeritler.
    var passing: [Int] = []
    /// Commit'ten aşağı, ebeveynlerine giden şeritler.
    var outgoing: [Int] = []

    /// Bu satırı çizmek için gereken şerit sayısı.
    var laneCount: Int { (([column] + incoming + passing + outgoing).max() ?? 0) + 1 }
}

struct CommitDetail: Equatable, Sendable {
    var commit: GitCommit
    var message: String
    var files: [ChangedFile]
    /// Farkın alındığı taban: ilk ebeveyn, kök commit'te boş ağaç.
    var base: String
}

/// Dal listesindeki bir satır: klasör (`ref == nil`) ya da dal / etiket.
struct RefNode: Identifiable, Equatable, Sendable {
    /// Açık / kapalı durumunun anahtarı: `local/feature/x`.
    var id: String
    var name: String
    var ref: GitRef?
    var children: [RefNode] = []
}

enum RefTree {
    /// Adları `/` ile bölüp klasör ağacı kurar: `feature/x` → `feature` klasöründe `x`. Önce dallar, sonra klasörler; ikisi de ada göre.
    /// Uzak dallarda ilk klasör uzak deponun adıdır (`origin`).
    static func build(_ refs: [GitRef], prefix: String) -> [RefNode] {
        build(refs.map { ($0.name.split(separator: "/", omittingEmptySubsequences: true)[...], $0) }, prefix: prefix)
    }

    private static func build(_ items: [(parts: ArraySlice<Substring>, ref: GitRef)], prefix: String) -> [RefNode] {
        func ordered(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
        let leaves = items.filter { $0.parts.count <= 1 }
            .map { RefNode(id: "\(prefix)/\($0.ref.name)", name: $0.parts.first.map(String.init) ?? $0.ref.name, ref: $0.ref) }
            .sorted { ordered($0.name, $1.name) }
        let folders = Dictionary(grouping: items.filter { $0.parts.count > 1 }) { String($0.parts.first ?? "") }
            .map { name, members in
                RefNode(id: "\(prefix)/\(name)", name: name, children: build(members.map { ($0.parts.dropFirst(), $0.ref) }, prefix: "\(prefix)/\(name)"))
            }
            .sorted { ordered($0.name, $1.name) }
        return leaves + folders
    }

    /// Adında aranan metin geçen dallar ve etiketler; boş aramada hepsi.
    static func filter(_ refs: [GitRef], query: String) -> [GitRef] {
        let words = query.split(separator: " ")
        return words.isEmpty ? refs : refs.filter { ref in words.allSatisfy { ref.name.localizedStandardContains($0) } }
    }

    /// İlk açılışta açık gelen gruplar ve klasörler: Yerel, Uzak, uzak depoların kendi klasörü ve üzerinde olunan dalın klasörleri.
    static func defaultExpanded(_ refs: [GitRef]) -> Set<String> {
        var keys: Set<String> = ["local", "remote"]
        for ref in refs where ref.kind == .remote {
            if let remote = ref.name.split(separator: "/").first { keys.insert("remote/\(remote)") }
        }
        if let head = refs.first(where: { $0.kind == .local && $0.isHead }) { keys.formUnion(ancestors(of: head.name, prefix: "local")) }
        return keys
    }

    /// Açık klasörler depo başına saklanır.
    static func storageKey(for directory: String) -> String { "historyExpanded.\(directory)" }

    static func loadExpanded(for directory: String, defaults: UserDefaults = .standard) -> Set<String>? {
        defaults.stringArray(forKey: storageKey(for: directory)).map(Set.init)
    }

    static func saveExpanded(_ keys: Set<String>, for directory: String, defaults: UserDefaults = .standard) {
        defaults.set(keys.sorted(), forKey: storageKey(for: directory))
    }

    /// Bir dalı görünür kılmak için açık olması gereken klasörlerin anahtarları.
    static func ancestors(of name: String, prefix: String) -> [String] {
        let parts = name.split(separator: "/", omittingEmptySubsequences: true).dropLast()
        return parts.indices.map { index in "\(prefix)/" + parts[...index].joined(separator: "/") }
    }
}

enum GitGraph {
    /// Yeniden eskiye sıralı commit'ler için şerit yerleşimi. Bir şerit, beklediği commit gelene kadar yerinde kalır.
    static func layout(_ commits: [GitCommit]) -> [GraphRow] {
        var lanes: [String?] = []
        var rows: [GraphRow] = []
        rows.reserveCapacity(commits.count)
        for commit in commits {
            let incoming = lanes.indices.filter { lanes[$0] == commit.id }
            let column = incoming.first ?? lanes.firstIndex { $0 == nil } ?? lanes.count
            if column == lanes.count { lanes.append(nil) }
            let passing = lanes.indices.filter { lanes[$0] != nil && lanes[$0] != commit.id }
            for index in incoming { lanes[index] = nil }

            var outgoing: [Int] = []
            for (order, parent) in commit.parents.enumerated() {
                if let existing = lanes.firstIndex(of: parent) {
                    outgoing.append(existing)
                } else if order == 0 {
                    lanes[column] = parent
                    outgoing.append(column)
                } else if let free = lanes.firstIndex(where: { $0 == nil }) {
                    lanes[free] = parent
                    outgoing.append(free)
                } else {
                    lanes.append(parent)
                    outgoing.append(lanes.count - 1)
                }
            }
            while let last = lanes.last, last == nil { lanes.removeLast() }
            rows.append(GraphRow(column: column, incoming: incoming, passing: passing, outgoing: outgoing))
        }
        return rows
    }
}

extension GitService {
    /// Hiç dosyası olmayan ağaç; kök commit'in farkı buna göre alınır.
    static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

    static func refs(in directory: String) async -> [GitRef] {
        let output = await run(["for-each-ref", "--format=%(refname)%1f%(HEAD)%1f%(upstream:track)%1f%(upstream:short)%1f%(objectname)", "refs/heads", "refs/remotes", "refs/tags"], in: directory)
        return output.ok ? parseRefs(output.stdout) : []
    }

    static func parseRefs(_ text: String) -> [GitRef] {
        text.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard let full = fields.first else { return nil }
            let kind: GitRef.Kind
            let name: String
            if full.hasPrefix("refs/heads/") {
                (kind, name) = (.local, String(full.dropFirst("refs/heads/".count)))
            } else if full.hasPrefix("refs/remotes/") {
                (kind, name) = (.remote, String(full.dropFirst("refs/remotes/".count)))
                if name.hasSuffix("/HEAD") { return nil }
            } else if full.hasPrefix("refs/tags/") {
                (kind, name) = (.tag, String(full.dropFirst("refs/tags/".count)))
            } else {
                return nil
            }
            var ref = GitRef(full: full, name: name, kind: kind, isHead: fields.count > 1 && fields[1] == "*", track: fields.count > 2 ? trackLabel(fields[2]) : "")
            ref.isGone = fields.count > 2 && fields[2] == "[gone]"
            ref.upstream = fields.count > 3 && !fields[3].isEmpty ? fields[3] : nil
            ref.tip = fields.count > 4 ? fields[4] : ""
            return ref
        }
    }

    /// `[ahead 2, behind 4]` → `↑2 ↓4`.
    static func trackLabel(_ text: String) -> String {
        var parts: [String] = []
        for piece in text.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).split(separator: ",") {
            let words = piece.split(separator: " ")
            guard words.count == 2, let count = Int(words[1]) else { continue }
            if words[0] == "ahead" { parts.append("↑\(count)") }
            if words[0] == "behind" { parts.append("↓\(count)") }
        }
        return parts.joined(separator: " ")
    }

    /// `revision`: `HEAD`, tam bir ref adı ya da `nil` (bütün dallar). Yeniden eskiye.
    static func history(revision: String?, limit: Int, in directory: String) async -> [GitCommit]? {
        await history(revisions: revision.map { [$0] } ?? ["--all"], limit: limit, in: directory)
    }

    static func history(revisions: [String], limit: Int, in directory: String) async -> [GitCommit]? {
        let format = "--format=%H%x1f%P%x1f%an%x1f%at%x1f%D%x1f%s%x1e"
        let output = await run(["log", "--date-order", "-n", "\(limit)", format] + revisions + ["--"], in: directory)
        return output.ok ? parseLog(output.stdout) : nil
    }

    static func parseLog(_ text: String) -> [GitCommit] {
        text.split(separator: "\u{1e}").compactMap { record in
            let fields = record.drop { $0.isNewline }.split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 6, !fields[0].isEmpty else { return nil }
            let refs = fields[4].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .map { $0.hasPrefix("HEAD -> ") ? String($0.dropFirst(8)) : $0 }
                .map { $0.hasPrefix("tag: ") ? String($0.dropFirst(5)) : $0 }
                .filter { $0 != "HEAD" && !$0.hasSuffix("/HEAD") }
            return GitCommit(id: fields[0], parents: fields[1].split(separator: " ").map(String.init), author: fields[2],
                             date: Date(timeIntervalSince1970: Double(fields[3]) ?? 0), refs: refs, subject: fields[5])
        }
    }

    /// Uzak dalın yerel karşılığının adı: `origin/feature/x` → `feature/x`.
    static func localName(ofRemote name: String) -> String {
        name.split(separator: "/", maxSplits: 1).count == 2 ? String(name.split(separator: "/", maxSplits: 1)[1]) : name
    }

    /// Çalışma kopyasını verilen dala geçirir. Zorlama yok: kaydedilmemiş değişiklikler ezilecekse git reddeder ve hiçbir şey değişmez.
    /// Uzak dal için aynı adlı yerel dal varsa ona geçilir, yoksa uzak dalı izleyen yerel dal oluşturulur.
    static func switchBranch(to ref: GitRef, existing: [GitRef], in directory: String) async throws(GitFailure) {
        switch ref.kind {
        case .local:
            try await switchHead(to: ref.name, [ref.name], in: directory)
        case .remote:
            let local = localName(ofRemote: ref.name)
            let isLocal = existing.contains { $0.kind == .local && $0.name == local }
            try await switchHead(to: local, isLocal ? [local] : ["--track", ref.name], in: directory)
        case .tag:
            throw GitFailure(message: String(localized: "Tag'e checkout yapılmaz; tag'den bir branch aç."))
        }
    }

    /// `git switch`. post-checkout hook'u hata verirse git de hata döner ama dala geçilmiştir; sonuç HEAD'e bakılarak söylenir.
    static func switchHead(to branch: String, _ arguments: [String], in directory: String) async throws(GitFailure) {
        let before = await currentBranch(in: directory)
        let output = await run(["switch"] + arguments, in: directory)
        if !output.ok, before != branch, await currentBranch(in: directory) == branch { return }
        try check(output)
    }

    /// Üzerinde olunan dal; detached HEAD'de `nil`. `symbolic-ref --short` aynı adlı bir tag varken `heads/dev` yazar, bu yazmaz.
    static func currentBranch(in directory: String) async -> String? {
        let name = await text(["branch", "--show-current"], in: directory)
        return name.isEmpty ? nil : name
    }

    // MARK: Geçmişi değiştiren işlemler

    static let quiet = ["GIT_EDITOR": "true", "GIT_SEQUENCE_EDITOR": "true", "GIT_MERGE_AUTOEDIT": "no"]

    static func text(_ arguments: [String], in directory: String) async -> String {
        await run(arguments, in: directory).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// İzlenen dosyalarda kaydedilmemiş değişiklik var mı (izlenmeyen dosyalar sayılmaz).
    static func isDirty(in directory: String) async -> Bool {
        !(await text(["status", "--porcelain", "--untracked-files=no"], in: directory)).isEmpty
    }

    /// Commit'i üzerinde olunan dala yeni bir commit olarak uygular. Çakışırsa işlem geri alınır ve hiçbir şey değişmez.
    static func cherryPick(_ commit: GitCommit, keepConflict: Bool = false, in directory: String) async throws(GitFailure) {
        if commit.isMerge { throw GitFailure(message: String(localized: "Merge commit'i cherry-pick edilemez.")) }
        if await run(["merge-base", "--is-ancestor", commit.id, "HEAD"], in: directory).ok {
            throw GitFailure(message: String(localized: "Bu commit zaten üzerinde olduğun branch'te."))
        }
        try await requireNoOperation(in: directory)
        let output = await run(["cherry-pick", commit.id], in: directory, environment: quiet)
        guard output.ok else {
            // Yarım kalan cherry-pick bırakılmaz; başlamadıysa bu komut zararsızca hata verir.
            if keepConflict, await conflictState(in: directory)?.files.isEmpty == false { throw .conflict }
            _ = await run(["cherry-pick", "--abort"], in: directory)
            let detail = [output.stdout, output.stderr].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
            throw GitFailure(message: detail.localizedCaseInsensitiveContains("conflict")
                ? String(localized: "Conflict çıktı; işlem geri alındı ve hiçbir şey değişmedi.\n\(detail)") : detail,
                isGitOutput: !detail.localizedCaseInsensitiveContains("conflict"))
        }
    }

    /// Commit'in değişikliklerini tersine çeviren yeni bir commit oluşturur; geçmiş yeniden yazılmaz.
    /// Çakışırsa işlem geri alınır ve hiçbir şey değişmez.
    static func revert(_ commit: GitCommit, keepConflict: Bool = false, in directory: String) async throws(GitFailure) {
        if commit.isMerge { throw GitFailure(message: String(localized: "Merge commit'i buradan revert edilemez.")) }
        if !(await run(["merge-base", "--is-ancestor", commit.id, "HEAD"], in: directory).ok) {
            throw GitFailure(message: String(localized: "Bu commit üzerinde olduğun branch'te değil; önce o branch'e checkout yap."))
        }
        try await requireNoOperation(in: directory)
        let output = await run(["revert", "--no-edit", commit.id], in: directory, environment: quiet)
        guard output.ok else {
            if keepConflict, await conflictState(in: directory)?.files.isEmpty == false { throw .conflict }
            _ = await run(["revert", "--abort"], in: directory)
            let detail = [output.stdout, output.stderr].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
            throw GitFailure(message: detail.localizedCaseInsensitiveContains("conflict")
                ? String(localized: "Conflict çıktı; işlem geri alındı ve hiçbir şey değişmedi.\n\(detail)") : detail,
                isGitOutput: !detail.localizedCaseInsensitiveContains("conflict"))
        }
    }

    /// Dalda olup başka hiçbir dalda, uzak dalda ya da etikette olmayan commit sayısı: dal silinirse sahipsiz kalacak olanlar.
    static func uniqueCommitCount(of ref: GitRef, in directory: String) async -> Int {
        Int(await text(["rev-list", "--count", ref.full, "--not", "--exclude=\(ref.full)", "--all"], in: directory)) ?? 0
    }

    /// Yerel dalı siler; üzerinde olunan dal silinmez. Dalın ucundaki commit'i döner (geri getirmek için).
    @discardableResult
    static func deleteBranch(_ ref: GitRef, in directory: String) async throws(GitFailure) -> String {
        guard ref.kind == .local else { throw GitFailure(message: String(localized: "Yalnızca local branch'ler silinir.")) }
        if await currentBranch(in: directory) == ref.name {
            throw GitFailure(message: String(localized: "Üzerinde olduğun branch silinemez; önce başka bir branch'e checkout yap."))
        }
        let tip = await text(["rev-parse", "--verify", "-q", ref.full], in: directory)
        guard !tip.isEmpty else { throw GitFailure(message: String(localized: "Branch bulunamadı.")) }
        try check(await run(["branch", "-D", "--", ref.name], in: directory))
        return tip
    }

    /// Uzak dalın adını uzak depo ve dal olarak ayırır: `origin/feature/x` → (`origin`, `feature/x`). Uzak depo adında `/` olabilir.
    static func splitRemote(_ name: String, remotes: [String]) -> (remote: String, branch: String)? {
        guard let remote = remotes.filter({ name.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) else { return nil }
        let branch = String(name.dropFirst(remote.count + 1))
        return branch.isEmpty ? nil : (remote, branch)
    }

    /// Uzak dalın silinmesine engel olan şey; yoksa `nil`. Uzak deponun varsayılan dalı ve main / master buradan silinmez.
    static func remoteDeletionBlocker(of ref: GitRef, in directory: String) async -> String? {
        guard ref.kind == .remote else { return String(localized: "Bu bir remote branch değil.") }
        let remotes = await text(["remote"], in: directory).split(separator: "\n").map(String.init)
        guard let parts = splitRemote(ref.name, remotes: remotes) else { return String(localized: "Branch'in remote'u bulunamadı.") }
        if await text(["symbolic-ref", "-q", "refs/remotes/\(parts.remote)/HEAD"], in: directory) == ref.full {
            return String(localized: "Bu, remote'un varsayılan branch'i; buradan silinmez.")
        }
        if ["main", "master"].contains(parts.branch) { return String(localized: "\(parts.branch) branch'i buradan silinmez.") }
        return nil
    }

    enum RemoteDeletion: Equatable, Sendable {
        /// Uzak depodan silindi; dalın ucundaki commit (geri getirmek için).
        case deleted(tip: String)
        /// Uzak depoda zaten yoktu; yalnızca yerel kaydı kaldırıldı.
        case alreadyGone
    }

    /// Dalı uzak depodan siler. Herkesi etkiler; çağıran önce onay almalıdır. Son fetch'ten beri ilerlemiş dal silinmez:
    /// gelen commit'leri burada kimse görmedi.
    static func deleteRemoteBranch(_ ref: GitRef, in directory: String) async throws(GitFailure) -> RemoteDeletion {
        if let blocker = await remoteDeletionBlocker(of: ref, in: directory) { throw GitFailure(message: blocker) }
        let remotes = await text(["remote"], in: directory).split(separator: "\n").map(String.init)
        guard let parts = splitRemote(ref.name, remotes: remotes) else { throw GitFailure(message: String(localized: "Branch'in remote'u bulunamadı.")) }
        let tip = await text(["rev-parse", "--verify", "-q", ref.full], in: directory)
        // Tam ad verilir: dal uzakta silinmişse aynı adlı bir tag silinmesin.
        let target = "refs/heads/\(parts.branch)"
        let output = await runRemote(["push", "--porcelain", "--force-with-lease=\(target):\(tip)", parts.remote, ":\(target)"], in: directory)
        if !output.ok, (output.stdout + output.stderr).contains("stale info") {
            let now = await remoteTip(Upstream(remote: parts.remote, branch: parts.branch, ref: ref.full), in: directory)
            if now == "" {
                // Başkası silmiş; yalnızca bu Mac'teki eski kaydı kaldır.
                try check(await run(["branch", "-d", "-r", "--", ref.name], in: directory))
                return .alreadyGone
            }
            if now != nil { throw GitFailure(message: String(localized: "\(ref.name) son fetch'ten beri değişmiş; silinmedi. Fetch yapıp yeni commit'lere bak.")) }
        }
        try check(output)
        return .deleted(tip: tip)
    }

    /// Commit'in silinmesine engel olan şey; yoksa `nil`. Yalnızca üzerinde olunan dalın, henüz gönderilmemiş, düz commit'leri silinir.
    static func dropBlocker(of commit: GitCommit, in directory: String) async -> String? {
        if await currentBranch(in: directory) == nil { return String(localized: "Bir branch üzerinde değilsin (detached HEAD).") }
        if commit.isMerge { return String(localized: "Merge commit'i silinemez.") }
        if commit.parents.isEmpty { return String(localized: "Reponun ilk commit'i silinemez.") }
        if !(await run(["merge-base", "--is-ancestor", commit.id, "HEAD"], in: directory).ok) {
            return String(localized: "Bu commit üzerinde olduğun branch'te değil; önce o branch'e checkout yap.")
        }
        let remotes = await text(["branch", "-r", "--contains", commit.id], in: directory)
        if !remotes.isEmpty { return String(localized: "Bu commit remote'a push edilmiş. Silmek için geçmişi yeniden yazmak ve force push gerekir; Kokpit bunu yapmaz.") }
        if !(await text(["rev-list", "--merges", "\(commit.id)..HEAD"], in: directory)).isEmpty {
            return String(localized: "Bu commit'ten sonra merge commit'i var; silmek o merge'ü bozar.")
        }
        if await isDirty(in: directory) { return String(localized: "Commit edilmemiş değişiklikler var; önce commit et ya da stash'le.") }
        return nil
    }

    /// Commit'i geçmişten çıkarır; sonraki commit'ler yeniden yazılır. Çakışırsa işlem geri alınır ve hiçbir şey değişmez.
    /// Silmeden önceki HEAD'i döner (geri almak için).
    @discardableResult
    static func dropCommit(_ commit: GitCommit, in directory: String) async throws(GitFailure) -> String {
        if let blocker = await dropBlocker(of: commit, in: directory) { throw GitFailure(message: blocker) }
        let before = await text(["rev-parse", "HEAD"], in: directory)
        let output = await run(["rebase", "--onto", "\(commit.id)^", commit.id], in: directory, environment: quiet)
        guard output.ok else {
            _ = await run(["rebase", "--abort"], in: directory)
            let detail = [output.stdout, output.stderr].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
            throw GitFailure(message: String(localized: "Sonraki commit'ler bu commit'e dayanıyor (conflict); işlem geri alındı ve hiçbir şey değişmedi.\n\(detail)"))
        }
        return before
    }

    // MARK: Çakışma çözme

    /// Çakışma çözülmek üzere yerinde bırakıldığında atılan hatanın iletisi.
    static let conflictKept = String(localized: "Conflict çıktı; aşağıdan çözebilir ya da işlemi abort edebilirsin.")

    /// Yarım kalmış bir işlem varken yenisi başlatılmaz: başarısız olan yeni işlemin geri alınması, çözülmüş ama henüz
    /// commit edilmemiş eski işi de silerdi.
    static func requireNoOperation(in directory: String) async throws(GitFailure) {
        if await conflictState(in: directory) != nil { throw GitFailure(message: String(localized: "Önce yarım kalan işlemi bitir ya da abort et.")) }
    }

    /// Yarım kalmış işlemi ve çakışan dosyaları okur; yarım işlem yoksa `nil`.
    static func conflictState(in directory: String) async -> ConflictState? {
        let names = ["rebase-merge", "rebase-apply", "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD"]
        let output = await run(["rev-parse"] + names.flatMap { ["--git-path", $0] }, in: directory)
        guard output.ok else { return nil }
        let paths = output.stdout.split(separator: "\n").map(String.init)
        guard paths.count == names.count else { return nil }
        let present = zip(names, paths).filter { _, path in
            FileManager.default.fileExists(atPath: path.hasPrefix("/") ? path : directory + "/" + path)
        }.map(\.0)
        let operation: ConflictState.Operation
        if present.contains("rebase-merge") || present.contains("rebase-apply") {
            operation = .rebase
        } else if present.contains("MERGE_HEAD") {
            operation = .merge
        } else if present.contains("CHERRY_PICK_HEAD") {
            operation = .cherryPick
        } else if present.contains("REVERT_HEAD") {
            operation = .revert
        } else {
            operation = .stash
        }
        let files = await run(["diff", "--name-only", "--diff-filter=U", "-z"], in: directory).stdout
            .split(separator: "\0", omittingEmptySubsequences: true).map(String.init)
        // Yarım işlem yokken çözülmemiş dosya da yoksa çakışma yoktur.
        if operation == .stash, files.isEmpty { return nil }
        return ConflictState(operation: operation, files: files)
    }

    enum ConflictSide: Sendable { case ours, theirs }

    /// Dosyanın bir tarafını bütünüyle alır ve çözüldü olarak işaretler. O tarafta dosya silinmişse dosya silinir.
    static func resolve(_ path: String, taking side: ConflictSide, in directory: String) async throws(GitFailure) {
        let stages = await text(["ls-files", "-u", "--", path], in: directory).split(separator: "\n").compactMap { $0.split(separator: "\t").first?.split(separator: " ").last }
        guard !stages.isEmpty else { throw GitFailure(message: String(localized: "Bu dosyada conflict yok.")) }
        if stages.contains(side == .ours ? "2" : "3") {
            try check(await run(["checkout", side == .ours ? "--ours" : "--theirs", "--", path], in: directory))
            try check(await run(["add", "--", path], in: directory))
        } else {
            try check(await run(["rm", "-q", "--", path], in: directory))
        }
    }

    /// Dosyadaki ilk çakışma işaretinin satırı (1'den başlar); işaret yoksa ya da dosya okunamıyorsa `nil`.
    static func firstConflictLine(of path: String, in directory: String) -> Int? {
        guard let text = try? String(contentsOfFile: directory + "/" + path, encoding: .utf8) else { return nil }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.contains(where: { $0.hasPrefix(">>>>>>> ") }) else { return nil }
        return lines.firstIndex { $0.hasPrefix("<<<<<<< ") }.map { $0 + 1 }
    }

    /// Elle düzenlenen dosyayı çözüldü olarak işaretler. Çakışma işaretleri duruyorsa reddeder.
    static func markResolved(_ path: String, in directory: String) async throws(GitFailure) {
        if let line = firstConflictLine(of: path, in: directory) {
            throw GitFailure(message: String(localized: "\(path) dosyasında hâlâ conflict işaretleri var (satır \(String(line))). Önce onları düzenle."))
        }
        if FileManager.default.fileExists(atPath: directory + "/" + path) {
            try check(await run(["add", "--", path], in: directory))
        } else {
            try check(await run(["rm", "-q", "--", path], in: directory))
        }
    }

    /// Bütün çakışmalar çözüldükten sonra yarım kalan işlemi tamamlar.
    static func continueOperation(_ operation: ConflictState.Operation, in directory: String) async throws(GitFailure) {
        if let state = await conflictState(in: directory), !state.files.isEmpty {
            throw GitFailure(message: String(localized: "Önce bütün conflict'leri çöz: \(state.files.count) dosya kaldı."))
        }
        let arguments: [String] = switch operation {
        case .merge: ["commit", "--no-edit"]
        case .rebase: ["rebase", "--continue"]
        case .cherryPick: ["cherry-pick", "--continue"]
        case .revert: ["revert", "--continue"]
        case .stash: []
        }
        if arguments.isEmpty { return }
        let output = await run(arguments, in: directory, environment: quiet)
        guard output.ok else {
            if let state = await conflictState(in: directory), !state.files.isEmpty {
                throw GitFailure(message: String(localized: "Sıradaki commit'te yeni conflict çıktı: \(state.files.count) dosya."))
            }
            throw .git(output)
        }
    }

    /// Yarım kalan işlemden vazgeçer; depo işlem başlamadan önceki haline döner.
    static func abortOperation(_ operation: ConflictState.Operation, in directory: String) async throws(GitFailure) {
        let command = switch operation {
        case .merge: "merge"
        case .rebase: "rebase"
        case .cherryPick: "cherry-pick"
        case .revert: "revert"
        case .stash: ""
        }
        // Stash uygulaması `merge --abort`'un yaptığı gibi geri alınır; stash listede durur.
        try check(await run(command.isEmpty ? ["reset", "--merge"] : [command, "--abort"], in: directory))
    }

    /// Çakışmaları çözmesi için Claude'a yazılacak istem. Tamamlama ve vazgeçme kararı kullanıcıda kalır.
    static func conflictPrompt(_ state: ConflictState, directory: String) -> String {
        let files = state.files.map { "- \($0)" }.joined(separator: "\n")
        return String(localized: """
        \(directory) reposunda yarım kalmış bir \(state.operation.label) var ve şu dosyalarda conflict çıktı:
        \(files)
        Her dosyadaki conflict işaretlerini (<<<<<<<, =======, >>>>>>>) iki tarafın da amacını koruyarak çöz ve çözdüğün dosyaları git add ile işaretle. \
        İşlemi tamamlama (commit ya da --continue) ve vazgeçme (--abort) kararını bana bırak; bitince hangi dosyada neyi nasıl çözdüğünü özetle.
        """)
    }

    // MARK: Merge ve rebase

    enum MergeOutcome: Equatable, Sendable {
        case upToDate
        /// Birleştirmeden önceki HEAD (geri almak için).
        case fastForward(before: String)
        case merged(before: String)
    }

    /// Git, tam ref'le çağrılınca iletiye `refs/remotes/…` yazar; ileti adıyla çağrılmış gibi kurulur. Tag'in iletisi git'e bırakılır.
    private static func mergeMessage(_ ref: GitRef, in directory: String) async -> [String] {
        guard ref.kind != .tag else { return [] }
        let head = await currentBranch(in: directory) ?? ""
        let source = ref.kind == .remote ? "Merge remote-tracking branch '\(ref.name)'" : "Merge branch '\(ref.name)'"
        return ["-m", head.isEmpty || head == "main" || head == "master" ? source : source + " into \(head)"]
    }

    /// Dalı üzerinde olunan dala birleştirir. Çakışırsa birleştirme yarıda bırakılır ve `conflictKept` atılır.
    static func merge(_ ref: GitRef, in directory: String) async throws(GitFailure) -> MergeOutcome {
        if await conflictState(in: directory) != nil { throw GitFailure(message: String(localized: "Önce yarım kalan işlemi bitir ya da abort et.")) }
        let before = await text(["rev-parse", "HEAD"], in: directory)
        let output = await run(["merge", "--no-edit"] + (await mergeMessage(ref, in: directory)) + [ref.full], in: directory, environment: quiet)
        guard output.ok else {
            if await conflictState(in: directory)?.files.isEmpty == false { throw .conflict }
            // Çakışma yokken yarım kalan birleştirme bırakılmaz.
            _ = await run(["merge", "--abort"], in: directory)
            let detail = [output.stdout, output.stderr].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
            throw GitFailure(message: detail.contains("would be overwritten")
                ? String(localized: "Commit edilmemiş değişikliklerin merge ile çakışıyor; önce commit et ya da stash'le.\n\(detail)") : detail,
                isGitOutput: !detail.contains("would be overwritten"))
        }
        let after = await text(["rev-parse", "HEAD"], in: directory)
        if after == before { return .upToDate }
        let parents = await text(["rev-list", "--parents", "-n", "1", "HEAD"], in: directory).split(separator: " ").count - 1
        return parents > 1 ? .merged(before: before) : .fastForward(before: before)
    }

    /// Rebase'e engel olan şey; yoksa `nil`. Gönderilmiş commit'ler yeniden yazılmaz (zorla gönderme gerekir).
    /// `branch` verilmezse üzerinde olunan dala bakılır.
    static func rebaseBlocker(of branch: GitRef? = nil, onto ref: GitRef, in directory: String) async -> String? {
        if await conflictState(in: directory) != nil { return String(localized: "Önce yarım kalan işlemi bitir ya da abort et.") }
        if branch == nil, await currentBranch(in: directory) == nil { return String(localized: "Bir branch üzerinde değilsin (detached HEAD).") }
        if await isDirty(in: directory) { return String(localized: "Commit edilmemiş değişiklikler var; önce commit et ya da stash'le.") }
        let range = "\(ref.full)..\(branch?.full ?? "HEAD")"
        let total = Int(await text(["rev-list", "--count", range], in: directory)) ?? 0
        let unpushed = Int(await text(["rev-list", "--count", range, "--not", "--remotes"], in: directory)) ?? 0
        if total > unpushed {
            return String(localized: "Rebase edilecek \(total) commit'in \(total - unpushed) tanesi remote'a push edilmiş. Rebase onları yeniden yazar ve force push gerektirir; Kokpit bunu yapmaz. Bunun yerine merge kullan.")
        }
        if !(await text(["rev-list", "--merges", range], in: directory)).isEmpty {
            return String(localized: "Rebase edilecek commit'ler arasında merge commit'i var; rebase onu düzleştirir. Bunun yerine merge kullan.")
        }
        return nil
    }

    enum RebaseOutcome: Equatable, Sendable {
        case upToDate
        /// Rebase'den önceki HEAD (geri almak için).
        case rebased(before: String)
    }

    /// Üzerinde olunan dalın commit'lerini verilen dalın ucuna taşır. Çakışırsa rebase yarıda bırakılır ve `conflictKept` atılır.
    static func rebase(onto ref: GitRef, in directory: String) async throws(GitFailure) -> RebaseOutcome {
        if let blocker = await rebaseBlocker(onto: ref, in: directory) { throw GitFailure(message: blocker) }
        let before = await text(["rev-parse", "HEAD"], in: directory)
        let output = await run(["rebase", ref.full], in: directory, environment: quiet)
        guard output.ok else {
            if await conflictState(in: directory)?.operation == .rebase { throw .conflict }
            _ = await run(["rebase", "--abort"], in: directory)
            throw .git(output)
        }
        return await text(["rev-parse", "HEAD"], in: directory) == before ? .upToDate : .rebased(before: before)
    }

    // MARK: Stash

    static func parseStashes(_ text: String) -> [GitStash] {
        text.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 4, let open = fields[0].firstIndex(of: "{"), let close = fields[0].firstIndex(of: "}"),
                  let index = Int(fields[0][fields[0].index(after: open)..<close]), let seconds = TimeInterval(fields[2]) else { return nil }
            return GitStash(index: index, id: fields[1], date: Date(timeIntervalSince1970: seconds), message: fields[3].precomposedStringWithCanonicalMapping)
        }
    }

    static func stashes(in directory: String) async -> [GitStash] {
        parseStashes(await run(["stash", "list", "--format=%gd%x1f%H%x1f%at%x1f%gs"], in: directory).stdout)
    }

    /// Kaydedilmemiş değişiklikleri stash'e alır; çalışma kopyası temizlenir.
    static func stashSave(message: String, includeUntracked: Bool, in directory: String) async throws(GitFailure) {
        let status = await text(["status", "--porcelain"] + (includeUntracked ? [] : ["--untracked-files=no"]), in: directory)
        guard !status.isEmpty else { throw GitFailure(message: String(localized: "Stash'lenecek değişiklik yok.")) }
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        try check(await run(["stash", "push"] + (includeUntracked ? ["-u"] : []) + (message.isEmpty ? [] : ["-m", message]), in: directory))
    }

    /// Stash listesi sıra numarasıyla adreslenir; araya yeni stash girdiyse yanlış olana dokunmamak için kimlik doğrulanır.
    private static func verify(_ stash: GitStash, in directory: String) async throws(GitFailure) {
        guard await text(["rev-parse", "--verify", "-q", stash.reference], in: directory) == stash.id else {
            throw GitFailure(message: String(localized: "Stash listesi değişmiş; listeyi yenileyip yeniden dene."))
        }
    }

    /// Stash'i çalışma kopyasına uygular. `pop` ise ve çakışma çıkmazsa stash listeden kalkar.
    /// Çakışma çıkarsa `true` döner: stash listede kalır, çakışan dosyalar çözülmeyi bekler.
    static func stashApply(_ stash: GitStash, pop: Bool, in directory: String) async throws(GitFailure) -> Bool {
        try await verify(stash, in: directory)
        if await conflictState(in: directory) != nil { throw GitFailure(message: String(localized: "Önce yarım kalan işlemi bitir ya da abort et.")) }
        // Çakışırsa vazgeçmek `reset --merge` çalıştırır; o da hazırlanmış (staged) değişiklikleri silerdi.
        if !(await run(["diff", "--cached", "--quiet"], in: directory).ok) {
            throw GitFailure(message: String(localized: "Staged değişikliklerin var; önce onları commit et ya da stash'le."))
        }
        let output = await run(["stash", pop ? "pop" : "apply", stash.reference], in: directory)
        if output.ok { return false }
        if await conflictState(in: directory)?.files.isEmpty == false { return true }
        try check(output)
        return false
    }

    /// Stash'i siler. Kimliği döner: `git stash store <kimlik>` ile geri getirilebilir.
    @discardableResult
    static func stashDrop(_ stash: GitStash, in directory: String) async throws(GitFailure) -> String {
        try await verify(stash, in: directory)
        try check(await run(["stash", "drop", stash.reference], in: directory))
        return stash.id
    }

    // MARK: Etiket

    /// Etiket oluşturur; `commit` verilmezse HEAD'e. İleti verilirse açıklamalı (annotated) etiket olur.
    static func createTag(_ name: String, at commit: String? = nil, message: String = "", in directory: String) async throws(GitFailure) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("-"), await run(["check-ref-format", "refs/tags/\(name)"], in: directory).ok else {
            throw GitFailure(message: String(localized: "Geçersiz tag adı. Boşluk, `..`, `~`, `^`, `:` içeremez ve `-` ile başlayamaz."))
        }
        if await run(["rev-parse", "--verify", "-q", "refs/tags/\(name)"], in: directory).ok {
            throw GitFailure(message: String(localized: "\(name) adında bir tag zaten var."))
        }
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        try check(await run(["tag"] + (message.isEmpty ? [] : ["-a", "-m", message]) + [name] + (commit.map { [$0] } ?? []), in: directory))
    }

    /// Yerel etiketi siler; uzak depodaki etikete dokunmaz. Etiketin gösterdiği nesneyi döner (geri getirmek için).
    @discardableResult
    static func deleteTag(_ ref: GitRef, in directory: String) async throws(GitFailure) -> String {
        guard ref.kind == .tag else { throw GitFailure(message: String(localized: "Bu bir tag değil.")) }
        let tip = await text(["rev-parse", "--verify", "-q", ref.full], in: directory)
        try check(await run(["tag", "-d", "--", ref.name], in: directory))
        return tip
    }

    /// Etiketi uzak depoya gönderir (`origin`, yoksa ilk uzak depo). Gönderilen uzak deponun adını döner.
    @discardableResult
    static func pushTag(_ ref: GitRef, in directory: String) async throws(GitFailure) -> String {
        guard ref.kind == .tag else { throw GitFailure(message: String(localized: "Bu bir tag değil.")) }
        let remotes = await text(["remote"], in: directory).split(separator: "\n").map(String.init)
        guard let remote = remotes.contains("origin") ? "origin" : remotes.first else { throw GitFailure(message: String(localized: "Bu repoda tanımlı bir remote yok.")) }
        try check(await runRemote(["push", remote, ref.full], in: directory))
        return remote
    }

    // MARK: Çalışma kopyaları

    static func parseWorktrees(_ text: String, current: String) -> [GitWorktree] {
        var trees: [GitWorktree] = []
        for block in text.components(separatedBy: "\n\n") {
            var tree = GitWorktree(path: "", head: "", isMain: trees.isEmpty)
            for line in block.split(separator: "\n") {
                if line.hasPrefix("worktree ") {
                    tree.path = String(line.dropFirst(9)).precomposedStringWithCanonicalMapping
                } else if line.hasPrefix("HEAD ") {
                    tree.head = String(line.dropFirst(5))
                } else if line.hasPrefix("branch refs/heads/") {
                    tree.branch = String(line.dropFirst(18))
                } else if line.hasPrefix("locked") {
                    tree.isLocked = true
                } else if line.hasPrefix("prunable") {
                    tree.isPrunable = true
                }
            }
            guard !tree.path.isEmpty else { continue }
            tree.isCurrent = tree.path == current.precomposedStringWithCanonicalMapping
            trees.append(tree)
        }
        return trees
    }

    /// Deponun bütün çalışma kopyaları; ilki ana klasördür.
    static func worktrees(in directory: String) async -> [GitWorktree] {
        async let current = text(["rev-parse", "--show-toplevel"], in: directory)
        async let list = run(["worktree", "list", "--porcelain"], in: directory)
        return parseWorktrees(await list.stdout, current: await current)
    }

    /// Var olan bir dal için `<ana klasör>-worktrees/<dal>` altında çalışma kopyası açar. Uzak dal için izleyen yerel dal oluşturulur.
    static func addWorktree(for ref: GitRef, existing: [GitRef], in directory: String) async throws(GitFailure) -> (path: String, branch: String) {
        guard ref.kind != .tag else { throw GitFailure(message: String(localized: "Tag için worktree açılmaz; önce tag'den bir branch aç.")) }
        let trees = await worktrees(in: directory)
        guard let main = trees.first else { throw GitFailure(message: String(localized: "Reponun ana klasörü bulunamadı.")) }
        let branch = ref.kind == .remote ? localName(ofRemote: ref.name) : ref.name
        if let open = trees.first(where: { $0.branch == branch }) {
            throw GitFailure(message: String(localized: "\(branch) branch'i zaten \(open.name) worktree'sinde açık."))
        }
        let slug = AccountProvisioner.slug(branch)
        guard !slug.isEmpty else { throw GitFailure(message: String(localized: "Branch adından klasör adı üretilemedi.")) }
        let mainURL = URL(filePath: main.path)
        let path = mainURL.deletingLastPathComponent().appending(path: "\(mainURL.lastPathComponent)-worktrees").appending(path: slug).path(percentEncoded: false)
        if FileManager.default.fileExists(atPath: path) { throw GitFailure(message: String(localized: "\(path) klasörü zaten var.")) }
        let hasLocal = ref.kind == .local || existing.contains { $0.kind == .local && $0.name == branch }
        try check(await run(hasLocal ? ["worktree", "add", path, branch] : ["worktree", "add", "--track", "-b", branch, path, ref.name], in: directory))
        return (path, branch)
    }

    // MARK: Uzak depo

    enum PullStrategy: Sendable {
        /// Kullanıcının git ayarı (`pull.rebase`) neyse o.
        case configured
        case merge
        case rebase
    }

    static let networkTimeout: Duration = .seconds(600)

    /// Ağ işlemi: parola soramaz (sorarsa git hata verir), editör açmaz ve süre dolunca sonlandırılır.
    static func runRemote(_ arguments: [String], in directory: String, timeout: Duration = networkTimeout) async -> Output {
        await withTaskGroup(of: Output?.self) { group in
            group.addTask { await run(arguments, in: directory, environment: ["GIT_EDITOR": "true", "GIT_MERGE_AUTOEDIT": "no"]) }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            if let first { return first }
            _ = await group.next()
            return Output(status: -1, stdout: "", stderr: String(localized: "İşlem 10 dakikada bitmedi ve durduruldu; remote yanıt vermiyor olabilir."))
        }
    }

    /// Bütün uzak depolardaki yenilikleri indirir; çalışma kopyasına ve yerel dallara dokunmaz.
    static func fetch(in directory: String) async throws(GitFailure) {
        try check(await runRemote(["fetch", "--all"], in: directory))
    }

    static func detail(of commit: GitCommit, in directory: String) async -> CommitDetail {
        let base = commit.parents.first ?? emptyTree
        async let message = run(["show", "-s", "--format=%B", commit.id, "--"], in: directory)
        async let files = changes(from: base, to: commit.id, in: directory)
        return await CommitDetail(commit: commit, message: message.stdout.trimmingCharacters(in: .whitespacesAndNewlines), files: files, base: base)
    }
}

/// Git geçmişi panelinin durumu: dallar, commit listesi, grafik ve seçili commit'in ayrıntısı.
@MainActor
@Observable
final class HistoryModel {
    enum Scope: Hashable, Sendable {
        case head
        case all
        case ref(String)
        /// Pull ile gelenler, push ile gidenler ya da iki dalın karşılaştırması.
        case range(CommitRange)

        var revision: String? {
            switch self {
            case .head: "HEAD"
            case .all: nil
            case .ref(let full): full
            case .range(let range): range.revision
            }
        }

        var range: CommitRange? { if case .range(let range) = self { range } else { nil } }
    }

    static let pageSize = 300

    /// İşlemlerin geçtiği ortak yer; sonuçlar orada bildirim olur.
    let center: GitCenter

    init(center: GitCenter = GitCenter()) { self.center = center }

    private(set) var isRepository = true
    private(set) var isLoading = false
    private(set) var refs: [GitRef] = []
    private(set) var commits: [GitCommit] = []
    private(set) var rows: [GraphRow] = []
    private(set) var hasMore = false
    private(set) var detail: CommitDetail?
    /// Gösterilen aralıkta değişen dosyalar.
    private(set) var rangeFiles: [ChangedFile] = []
    private(set) var stashes: [GitStash] = []
    private(set) var worktrees: [GitWorktree] = []
    /// Commit edilmemiş dosyalar; listenin ilk satırı ve commit formu bunları gösterir.
    private(set) var uncommitted: [ChangedFile] = []
    /// Üzerinde olunan dalın commit'leri; başka bir kapsam gösterilirken doludur.
    private var headCommits: Set<GitCommit.ID> = []
    /// Hiçbir uzak dalda olmayan commit'ler. Uzak depo yoksa boştur.
    private(set) var unpushed: Set<GitCommit.ID> = []
    /// Yarım kalmış işlem ve çakışan dosyalar.
    private(set) var conflict: ConflictState?
    var scope: Scope = .head
    var filter = ""
    private(set) var selectedID: GitCommit.ID?
    private var limit = HistoryModel.pageSize
    private(set) var directory = ""

    /// Repoda bir git işlemi sürüyor; nereden başlatıldığı fark etmez.
    var isBusy: Bool { center.isBusy(in: directory) }

    private var trimmedFilter: String { filter.trimmingCharacters(in: .whitespaces) }

    /// Arama varken grafik gizlenir: süzülen listede çizgiler anlamını yitirir.
    var showsGraph: Bool { trimmedFilter.isEmpty }

    var visible: [(commit: GitCommit, row: GraphRow?)] {
        let query = trimmedFilter
        if query.isEmpty { return zip(commits, rows).map { ($0, $1) } }
        return commits.filter {
            $0.subject.localizedStandardContains(query) || $0.author.localizedStandardContains(query) || $0.id.hasPrefix(query.lowercased())
        }.map { ($0, nil) }
    }

    var laneCount: Int { min(rows.map(\.laneCount).max() ?? 1, 8) }

    func load(directory: String) async {
        if directory != self.directory {
            self.directory = directory
            limit = Self.pageSize
            scope = .head
            selectedID = nil
            detail = nil
            uncommitted = []
        }
        await reload()
    }

    /// Commit edilmemiş dosyalar satırı yalnızca üzerinde olunan dalın geçmişinde ve arama yokken görünür.
    var showsWorkingCopy: Bool {
        guard !uncommitted.isEmpty, trimmedFilter.isEmpty else { return false }
        switch scope {
        case .head, .all: return true
        case .ref(let full): return refs.first { $0.full == full }?.isHead == true
        case .range: return false
        }
    }

    private static func readUncommitted(in directory: String) async -> [ChangedFile] {
        await GitService.countingUntracked(GitService.changes(in: directory).files, in: directory)
    }

    func refreshUncommitted() async {
        let directory = directory
        let files = await Self.readUncommitted(in: directory)
        if directory == self.directory, !Task.isCancelled, files != uncommitted { uncommitted = files }
    }

    /// Seçili dosyaları commit eder. Commit oluştuysa `true` döner.
    func commit(_ paths: [String], message: String) async -> Bool {
        let shown = Set(uncommitted.map(\.path)), directory = directory
        await refreshUncommitted()
        // Kullanıcının görmediği bir dosya commit'e girmesin.
        guard Set(uncommitted.map(\.path)) == shown else {
            center.present(GitReport(.info, String(localized: "Commit yapılmadı"), String(localized: "Dosyalar bu arada değişti; listeye bakıp yeniden dene.")), in: directory)
            return false
        }
        let done = await center.run("Commit", String(localized: "Commit ediliyor…"), in: directory) { _ in
            if paths.count == shown.count {
                try await GitService.commitAll(message: message, in: directory)
            } else {
                try await GitService.commit(message: message, files: paths, in: directory)
            }
            let id = await GitService.text(["rev-parse", "--short=8", "HEAD"], in: directory)
            return GitReport(.success, String(localized: "Commit edildi"), String(localized: "\(id) · \(paths.count) dosya"))
        }
        await reload()
        return done
    }

    func reload() async {
        let directory = directory, scope = scope, limit = limit
        isLoading = true
        defer { isLoading = false }
        let inside = await GitService.run(["rev-parse", "--is-inside-work-tree"], in: directory)
        async let refs = GitService.refs(in: directory)
        async let log = GitService.history(revision: scope.revision, limit: limit + 1, in: directory)
        async let conflicts = GitService.conflictState(in: directory)
        async let stashList = GitService.stashes(in: directory)
        async let trees = GitService.worktrees(in: directory)
        async let files = Self.readUncommitted(in: directory)
        async let ahead = GitService.run(["rev-list", "--max-count=\(limit)", "HEAD", "--not", "--remotes"], in: directory)
        let (loadedRefs, loaded, loadedConflict, loadedStashes, loadedTrees) = await (refs, log, conflicts, stashList, trees)
        let (loadedFiles, loadedAhead) = await (files, ahead)
        let loadedRange: [ChangedFile] = if let range = scope.range { await GitService.changes(from: range.base, to: range.to, in: directory) } else { [] }
        let mine = scope == .head ? "" : await GitService.text(["rev-list", "--max-count=5000", "HEAD", "--"], in: directory)
        // İptal edilen yenilemenin git süreçleri yarıda kesilir; boş sonucu "depo değil" diye gösterilmez.
        guard directory == self.directory, scope == self.scope, !Task.isCancelled else { return }
        isRepository = inside.ok
        conflict = loadedConflict
        if loadedConflict == nil { center.conflictEnded(in: directory) }
        rangeFiles = loadedRange
        headCommits = Set(mine.split(separator: "\n").map(String.init))
        stashes = loadedStashes
        worktrees = loadedTrees
        uncommitted = loadedFiles
        unpushed = loadedAhead.ok && loadedRefs.contains { $0.kind == .remote } ? Set(loadedAhead.stdout.split(whereSeparator: \.isNewline).map(String.init)) : []
        self.refs = loadedRefs
        let all = loaded ?? []
        hasMore = all.count > limit
        commits = Array(all.prefix(limit))
        rows = GitGraph.layout(commits)
        if let selectedID, !commits.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
            detail = nil
        }
    }

    /// Commit zaten üzerinde olunan dalda mı; öyleyse cherry-pick edilecek bir şey yoktur.
    func isOnHead(_ commit: GitCommit) -> Bool { scope == .head || headCommits.contains(commit.id) }

    /// Seçili kapsam, geçilebilecek bir dalsa onu verir (üzerinde olunan dal ve etiketler hariç).
    var switchTarget: GitRef? {
        guard case .ref(let full) = scope, let ref = refs.first(where: { $0.full == full }), ref.kind != .tag, !ref.isHead else { return nil }
        return ref
    }

    func switchBranch(to ref: GitRef) async { await switchTo(.branch(ref)) }

    func switchTo(_ target: CheckoutTarget) async {
        if await center.checkout(target, in: directory) { scope = .head }
        await reload()
    }

    func createBranch(_ name: String, from start: GitStart, checksOut: Bool) async {
        if await center.createBranch(name, from: start, checksOut: checksOut, in: directory), checksOut { scope = .head }
        await reload()
    }

    func rename(_ ref: GitRef, to name: String) async {
        if await center.rename(ref, to: name, in: directory), scope == .ref(ref.full) { scope = .ref("refs/heads/" + name) }
        await reload()
    }

    /// Üzerinde olunan dalı değiştiren bir işlem çalıştırır; başarılıysa ya da conflict bıraktıysa listede o dal gösterilir.
    private func headStep(_ work: (GitCenter, String) async -> Bool) async {
        let isDone = await work(center, directory)
        let hasConflict = await GitService.conflictState(in: directory) != nil
        if isDone || hasConflict { scope = .head }
        await reload()
    }

    /// Silme onayı bekleyen commit; denetimlerden geçtiyse dolar.
    var pendingDrop: GitCommit?

    func cherryPick(_ commit: GitCommit) async {
        await headStep { center, directory in
            await center.run("Cherry-Pick", String(localized: "Cherry-pick yapılıyor…"), detail: commit.shortID, in: directory, touchesFiles: true) { _ in
                try await GitService.cherryPick(commit, keepConflict: true, in: directory)
                return GitReport(.success, String(localized: "\(commit.shortID) cherry-pick edildi"), commit.subject)
            }
        }
    }

    struct BranchDeletion: Equatable, Sendable {
        var ref: GitRef
        /// Silinince sahipsiz kalacak commit sayısı.
        var unique: Int
    }

    /// Silme onayı bekleyen dal.
    var pendingBranchDeletion: BranchDeletion?

    func revert(_ commit: GitCommit) async {
        let directory = directory
        await center.run("Revert", String(localized: "Revert ediliyor…"), detail: commit.shortID, in: directory, touchesFiles: true) { _ in
            try await GitService.revert(commit, keepConflict: true, in: directory)
            return GitReport(.success, String(localized: "\(commit.shortID) revert edildi"), String(localized: "Değişiklikleri tersine çeviren yeni bir commit oluşturuldu."))
        }
        await reload()
    }

    func requestDeletion(of ref: GitRef) async {
        switch ref.kind {
        case .local:
            guard !ref.isHead else { return }
        case .remote:
            if let blocker = await GitService.remoteDeletionBlocker(of: ref, in: directory) {
                center.present(GitReport(.info, String(localized: "\(ref.name) silinmedi"), blocker), in: directory)
                return
            }
        case .tag:
            return
        }
        pendingBranchDeletion = BranchDeletion(ref: ref, unique: await GitService.uniqueCommitCount(of: ref, in: directory))
    }

    func deleteBranch(_ ref: GitRef) async {
        if await center.delete(ref, in: directory), scope == .ref(ref.full) { scope = .head }
        await reload()
    }

    /// Silmeden önce engelleri denetler; engel yoksa onay ister.
    func requestDrop(_ commit: GitCommit) async {
        if let blocker = await GitService.dropBlocker(of: commit, in: directory) {
            center.present(GitReport(.info, String(localized: "\(commit.shortID) silinmedi"), blocker), in: directory)
        } else {
            pendingDrop = commit
        }
    }

    func drop(_ commit: GitCommit) async {
        let directory = directory
        await center.run("Drop", String(localized: "Commit siliniyor…"), detail: commit.shortID, failure: String(localized: "\(commit.shortID) silinemedi"), in: directory, touchesFiles: true) { _ in
            let before = try await GitService.dropCommit(commit, in: directory)
            return GitReport(.success, String(localized: "\(commit.shortID) silindi"), String(localized: "Geri getirmek için terminalde: git reset --keep \(before.prefix(8))"), lifetime: .seconds(10))
        }
        await reload()
    }

    // MARK: Merge ve rebase

    func merge(_ ref: GitRef) async { await headStep { await $0.merge(ref, in: $1) } }

    /// Rebase'in engeli varsa nedenini bildirir ve `false` döner; yoksa onay istenebilir.
    func canRebase(onto ref: GitRef) async -> Bool { await !center.rebaseIsRefused(onto: ref, in: directory) }

    func rebase(onto ref: GitRef) async { await headStep { await $0.rebase(onto: ref, in: $1) } }

    func checkoutAndRebase(_ ref: GitRef) async {
        guard let head = headBranch else { return }
        await headStep { await $0.checkoutAndRebase(ref, onto: head, in: $1) }
    }

    // MARK: Karşılaştırma

    /// `ref`'te olup üzerinde olunan dalda olmayan commit'leri listeler; `reversed` ters yönü gösterir.
    func compare(_ ref: GitRef, reversed: Bool = false) async {
        guard let head = headBranch else { return }
        let sides = reversed ? (ref, head) : (head, ref)
        let range = await GitService.range(.compare, branch: sides.0.name, other: sides.1.name, from: sides.0.full, to: sides.1.full, in: directory)
        await show(range)
    }

    /// Karşılaştırmanın öteki yönü.
    func swapComparison() async {
        guard let range = scope.range, range.kind == .compare else { return }
        await show(await GitService.range(.compare, branch: range.other, other: range.branch, from: range.to, to: range.from, in: directory))
    }

    func show(_ range: CommitRange) async {
        filter = ""
        await select(nil)
        scope = .range(range)
    }

    // MARK: Stash, etiket, çalışma kopyası

    /// Panelin baktığı çalışma kopyası.
    var currentWorktree: GitWorktree? { worktrees.first { $0.isCurrent } }

    /// Dal başka bir çalışma kopyasında açıksa o kopya.
    func otherWorktree(holding branch: String) -> GitWorktree? {
        worktrees.first { !$0.isCurrent && $0.branch == branch }
    }

    func saveStash(message: String, includeUntracked: Bool) async {
        let directory = directory
        await center.run("Stash", String(localized: "Stash'leniyor…"), in: directory, touchesFiles: true) { _ in
            try await GitService.stashSave(message: message, includeUntracked: includeUntracked, in: directory)
            return GitReport(.success, String(localized: "Değişiklikler stash'e alındı"), String(localized: "Soldaki Stashes başlığından geri uygularsın."))
        }
        await reload()
    }

    func applyStash(_ stash: GitStash, pop: Bool) async {
        await headStep { center, directory in
            await center.run("Stash apply", String(localized: "Stash uygulanıyor…"), detail: stash.title, in: directory, touchesFiles: true) { _ in
                if try await GitService.stashApply(stash, pop: pop, in: directory) {
                    var report = await center.conflictReport("Stash apply", in: directory)
                    report.message += " " + String(localized: "Stash listede duruyor; çözdükten sonra silebilirsin.")
                    return report
                }
                return GitReport(.success, String(localized: "Stash uygulandı"), pop ? String(localized: "Listeden kaldırıldı.") : String(localized: "Listede duruyor."))
            }
        }
    }

    func dropStash(_ stash: GitStash) async {
        let directory = directory
        let done = await center.run("Drop stash", String(localized: "Stash siliniyor…"), detail: stash.title, failure: String(localized: "Stash silinemedi"), in: directory) { _ in
            try await GitService.stashDrop(stash, in: directory)
            return GitReport(.success, String(localized: "Stash silindi"), String(localized: "Geri getirmek için terminalde: git stash store \(stash.id.prefix(8))"), lifetime: .seconds(10))
        }
        if done, scope == .ref(stash.id) { scope = .head }
        await reload()
    }

    func createTag(_ name: String, at commit: GitCommit?, message: String) async {
        let directory = directory
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        await center.run("Tag", String(localized: "Tag ekleniyor…"), detail: name, failure: String(localized: "Tag eklenemedi"), in: directory) { _ in
            try await GitService.createTag(name, at: commit?.id, message: message, in: directory)
            return GitReport(.success, String(localized: "\(name) tag'i eklendi"), String(localized: "\(commit?.shortID ?? "HEAD") üzerinde. Remote'a gitmesi için tag'e sağ tıklayıp push et."))
        }
        await reload()
    }

    func deleteTag(_ ref: GitRef) async { await deleteBranch(ref) }

    func pushTag(_ ref: GitRef) async {
        let directory = directory, center = center
        await center.run("Push", String(localized: "Push ediliyor…"), detail: ref.name, in: directory, network: true, stopped: {
            GitReport(.info, String(localized: "Push durduruldu"), String(localized: "\(ref.name) remote'a gitmiş olabilir; yeniden push etmek zarar vermez."))
        }) { _ in
            let remote = try await GitService.pushTag(ref, in: directory)
            return GitReport(.success, String(localized: "Tag push edildi"), "\(ref.name) → \(remote)")
        }
        await reload()
    }

    /// Dal için çalışma kopyası açar; başarılıysa klasörünü ve dalını döner.
    func addWorktree(for ref: GitRef) async -> (path: String, branch: String)? {
        let directory = directory, existing = refs
        var result: (path: String, branch: String)?
        await center.run("Worktree", String(localized: "Worktree açılıyor…"), detail: ref.name, failure: String(localized: "Worktree açılamadı"), in: directory) { _ in
            let tree = try await GitService.addWorktree(for: ref, existing: existing, in: directory)
            result = tree
            return GitReport(.success, String(localized: "\(tree.branch) için worktree açıldı"), tree.path)
        }
        await reload()
        return result
    }

    func removeWorktree(_ tree: GitWorktree) async {
        let directory = directory
        await center.run("Worktree", String(localized: "Worktree kaldırılıyor…"), detail: tree.name, failure: String(localized: "Worktree kaldırılamadı"), in: directory) { _ in
            guard !tree.isMain, !tree.isCurrent else { throw GitFailure(message: String(localized: "Main worktree ve içinde olduğun worktree kaldırılamaz.")) }
            try await GitService.removeWorktree(at: tree.path, repository: directory)
            return GitReport(.success, String(localized: "\(tree.name) worktree'si kaldırıldı"), tree.branch.map { String(localized: "\($0) branch'i duruyor.") } ?? String(localized: "Commit'leri duruyor."))
        }
        await reload()
    }

    // MARK: Çakışma

    /// Conflict çözmenin bir adımı. Başarılı adım sessizdir: sonucu conflict bölümünde görünür.
    private func conflictStep(_ success: GitReport?, failure: String, _ operation: @escaping @MainActor () async throws -> Void) async {
        await center.run("Conflict", String(localized: "Conflict çözülüyor…"), failure: failure, in: directory, touchesFiles: true) { _ in
            try await operation()
            return success
        }
        await reload()
    }

    func resolve(_ path: String, taking side: GitService.ConflictSide) async {
        let directory = directory
        await conflictStep(nil, failure: String(localized: "Conflict çözülemedi")) { try await GitService.resolve(path, taking: side, in: directory) }
    }

    func markResolved(_ path: String) async {
        let directory = directory
        await conflictStep(nil, failure: String(localized: "Dosya çözüldü sayılamadı")) { try await GitService.markResolved(path, in: directory) }
    }

    /// Birleştirme editörünün ürettiği metni dosyaya yazar ve dosyayı çözüldü olarak işaretler.
    func saveMerge(_ path: String, text: String) async {
        let directory = directory
        await conflictStep(nil, failure: String(localized: "Dosya kaydedilemedi")) {
            do {
                try text.write(toFile: directory + "/" + path, atomically: true, encoding: .utf8)
            } catch {
                throw GitFailure(message: String(localized: "\(path) yazılamadı: \(error.localizedDescription)"))
            }
            try await GitService.markResolved(path, in: directory)
        }
    }

    func continueConflict() async {
        guard let operation = conflict?.operation else { return }
        let directory = directory
        await conflictStep(GitReport(.success, String(localized: "\(operation.label.capitalized(with: AppLanguage.locale)) tamamlandı")), failure: String(localized: "İşlem tamamlanamadı")) {
            try await GitService.continueOperation(operation, in: directory)
        }
    }

    func abortConflict() async {
        guard let operation = conflict?.operation else { return }
        let directory = directory
        let message = operation == .stash ? String(localized: "Stash listede duruyor.") : String(localized: "Repo önceki haline döndü.")
        await conflictStep(GitReport(.success, String(localized: "İşlem abort edildi"), message), failure: String(localized: "Abort edilemedi")) {
            try await GitService.abortOperation(operation, in: directory)
        }
    }

    /// Üzerinde olunan dal; detached HEAD'de `nil`.
    var headBranch: GitRef? { refs.first { $0.kind == .local && $0.isHead } }

    func loadMore() async {
        limit += Self.pageSize
        await reload()
    }

    func select(_ id: GitCommit.ID?) async {
        guard id != selectedID else { return }
        selectedID = id
        guard let commit = commits.first(where: { $0.id == id }) else {
            detail = nil
            return
        }
        let loaded = await GitService.detail(of: commit, in: directory)
        if selectedID == id { detail = loaded }
    }

    /// Ok tuşlarıyla görünen listede bir satır yukarı ya da aşağı.
    func neighbor(_ offset: Int) -> GitCommit.ID? {
        let list = visible.map(\.commit.id)
        guard !list.isEmpty else { return nil }
        guard let selectedID, let index = list.firstIndex(of: selectedID) else { return list.first }
        return list[min(max(index + offset, 0), list.count - 1)]
    }
}
