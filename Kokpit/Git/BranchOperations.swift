import Foundation

/// Uzak depodaki bir dal ve bu Mac'teki kaydı.
struct Upstream: Hashable, Sendable {
    var remote: String
    var branch: String
    /// İzleme kaydı: `refs/remotes/origin/dev`.
    var ref: String

    var name: String { "\(remote)/\(branch)" }
    var asRef: GitRef { GitRef(full: ref, name: name, kind: .remote) }
}

/// Listede dalın geçmişi yerine gösterilen commit aralığı: `from`'da olmayıp `to`'da olanlar.
struct CommitRange: Hashable, Sendable {
    enum Kind: Sendable {
        /// Pull ile gelenler ya da reddedilen push'tan sonra uzakta bekleyenler.
        case incoming
        /// Push ile gidenler.
        case outgoing
        /// İki dalın karşılaştırması.
        case compare
    }

    var kind: Kind
    /// Commit'leri olmayan taraf (kısa ad).
    var branch: String
    /// Commit'lerin geldiği taraf (kısa ad).
    var other: String
    var from: String
    var to: String
    /// Dosya farkının tabanı: iki tarafın ayrıldığı commit.
    var base: String
    var count: Int
    var fileCount: Int

    var revision: String { "\(from)..\(to)" }
}

enum PullOutcome: Equatable, Sendable {
    case upToDate(Upstream)
    /// `before`: güncellemeden önceki uç (geri almak için).
    case updated(CommitRange, before: String)
    /// İki tarafta da farklı commit var ve nasıl birleştirileceği söylenmedi; hiçbir şey değişmedi.
    case diverged(ahead: Int, behind: Int, Upstream)
}

/// Stash'lenip geçilen checkout'un sonu. Hepsinde dala geçilmiştir.
enum StashedCheckout: Equatable, Sendable {
    /// Değişiklikler yeni dalda; stash listeden kalktı.
    case applied
    /// Değişiklikler yeni dalla çakıştı: stash listede duruyor, dosyalar çözülmeyi bekliyor.
    case conflict
    /// Değişiklikler uygulanamadı; yalnızca stash listesinde duruyor.
    case kept(GitFailure)
}

/// Push penceresinin gösterdiği ve gönderilecek olan şey. Pencere açıkken atılan yeni commit'ler gitmez: `tip` gönderilir.
struct PushPlan: Equatable, Sendable {
    var branch: String
    var remote: String
    /// Uzaktaki dalın adı.
    var target: String
    /// Uzakta bu adla dal yok; push onu oluşturur.
    var createsBranch: Bool
    /// Uzaktaki dalın son fetch'teki ucu; dal yeni açılacaksa `nil`.
    var remoteTip: String?
    /// Dal başka adla bir uzak dalı izliyor (`origin/dev`); push ona değil, kendi adına gider.
    var otherUpstream: String?
    /// Başarılı push'tan sonra dal bu uzak dalı izlemeye başlar.
    var setsUpstream: Bool
    var tip: String
    var commits: [GitCommit]
    /// `commits` kısaltılmış olabilir; gidecek commit'lerin gerçek sayısı.
    var total: Int
    var base: String
    var files: [ChangedFile]
    /// Uzakta olup burada olmayan commit sayısı (son fetch'e göre); sıfırdan büyükse push reddedilir.
    var behind: Int

    var targetName: String { "\(remote)/\(target)" }
    var upstream: Upstream { Upstream(remote: remote, branch: target, ref: "refs/remotes/\(remote)/\(target)") }
}

enum PushTags: String, CaseIterable, Sendable {
    /// Gönderilen commit'lerdeki açıklamalı tag'ler (`--follow-tags`).
    case branch
    /// Bütün tag'ler (`--tags`).
    case all
}

struct PushResult: Equatable, Sendable {
    enum Branch: Equatable, Sendable {
        case pushed, upToDate
        /// Uzak dal ilerlemiş; hiçbir commit gitmedi.
        case rejected
    }

    var branch: Branch
    var tags: [String] = []
    /// Gönderilemeyen tag'ler (uzakta aynı adla başka bir commit'i gösteriyorlar).
    var refusedTags: [String] = []
}

/// Çalışma kopyasının geçeceği yer.
enum CheckoutTarget: Equatable, Sendable {
    case branch(GitRef)
    case new(name: String, start: GitStart)

    /// Geçildikten sonra üzerinde olunacak dal.
    var name: String {
        switch self {
        case .branch(let ref): ref.kind == .remote ? GitService.localName(ofRemote: ref.name) : ref.name
        case .new(let name, _): name
        }
    }
}

/// Yeni dalın başladığı yer.
struct GitStart: Hashable, Sendable {
    /// Git'e verilen ad: tam ref ya da hash.
    var revision: String
    /// Ekranda yazan: `dev`, `origin/dev`, `v1.0`, kısa hash.
    var label: String
    /// Tag ya da commit değil, bir dal.
    var isBranch: Bool

    init(_ ref: GitRef) { (revision, label, isBranch) = (ref.full, ref.name, ref.kind != .tag) }
    init(_ commit: GitCommit) { (revision, label, isBranch) = (commit.id, commit.shortID, false) }
}

enum CheckoutOutcome: Equatable, Sendable {
    case done
    /// Commit edilmemiş dosyalar ezilecekti; git hiçbir şeyi değiştirmedi.
    case blocked(files: [String], untracked: [String])
}

extension GitService {
    // MARK: Adresler ve metin

    /// Klasörün içinde olduğu çalışma kopyasının kökü; depo değilse `nil`. Süreç başlatmaz, ekran çizilirken çağrılabilir.
    static func workTreeRoot(of directory: String) -> String? {
        var url = URL(filePath: directory, directoryHint: .isDirectory).resolvingSymlinksInPath()
        while true {
            if FileManager.default.fileExists(atPath: url.appending(path: ".git").path(percentEncoded: false)) { return plainPath(url) }
            let parent = url.deletingLastPathComponent()
            if plainPath(parent) == plainPath(url) { return nil }
            url = parent
        }
    }

    /// Aynı deponun bütün çalışma kopyalarında aynı olan anahtar (ortak `.git` klasörü). Depo değilse klasörün kendisi.
    static func repositoryKey(of directory: String) -> String {
        guard let root = workTreeRoot(of: directory) else { return plainPath(URL(filePath: directory, directoryHint: .isDirectory).resolvingSymlinksInPath()) }
        let git = URL(filePath: root, directoryHint: .isDirectory).appending(path: ".git")
        // Worktree ve submodule'de `.git` bir dosyadır: "gitdir: <yol>".
        guard let text = try? String(contentsOf: git, encoding: .utf8), text.hasPrefix("gitdir:") else { return plainPath(git) }
        let path = text.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
        let own = URL(filePath: path, directoryHint: .isDirectory, relativeTo: URL(filePath: root, directoryHint: .isDirectory)).absoluteURL.standardizedFileURL
        guard let common = try? String(contentsOf: own.appending(path: "commondir"), encoding: .utf8) else { return plainPath(own.resolvingSymlinksInPath()) }
        return plainPath(URL(filePath: common.trimmingCharacters(in: .whitespacesAndNewlines), directoryHint: .isDirectory, relativeTo: own)
            .absoluteURL.standardizedFileURL.resolvingSymlinksInPath())
    }

    /// Klasör, deponun ana klasöründe değil `git worktree` ile açılmış bir kopyada mı. Submodule worktree sayılmaz.
    static func isLinkedWorktree(_ directory: String) -> Bool {
        guard let root = workTreeRoot(of: directory) else { return false }
        let folder = URL(filePath: root, directoryHint: .isDirectory)
        guard let text = try? String(contentsOf: folder.appending(path: ".git"), encoding: .utf8), text.hasPrefix("gitdir:") else { return false }
        let path = text.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
        let own = URL(filePath: path, directoryHint: .isDirectory, relativeTo: folder).absoluteURL.standardizedFileURL
        return FileManager.default.fileExists(atPath: own.appending(path: "commondir").path(percentEncoded: false))
    }

    private static func plainPath(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// Adreslerdeki kullanıcı adı, parola ve token ekrana ve panoya gitmez: `https://ad:token@host` → `https://host`.
    static func withoutCredentials(_ text: String) -> String {
        text.replacing(/([A-Za-z][A-Za-z0-9+.\-]*:\/\/)[^\/\s@'"]*(?:@[^\/\s@'"]*)*@/) { $0.output.1 }
    }

    /// Git'in çıktısındaki bilinen hatanın kısa açıklaması; bilinmiyorsa `nil`.
    static func explanation(of output: String) -> String? {
        func has(_ parts: String...) -> Bool { parts.contains { output.localizedCaseInsensitiveContains($0) } }
        if has("Authentication failed", "could not read Username", "could not read Password", "Permission denied (publickey", "terminal prompts disabled", "Invalid username or") {
            return String(localized: "Remote girişi kabul etmedi. Terminalde bir kez `git fetch` çalıştırıp giriş yap, sonra yeniden dene.")
        }
        if has("Could not resolve host", "Failed to connect", "Connection timed out", "Operation timed out", "Network is unreachable", "Connection refused", "Could not connect") {
            return String(localized: "Remote'a ulaşılamadı. İnternet bağlantını kontrol edip yeniden dene.")
        }
        if has("Repository not found", "does not appear to be a git repository", "repository does not exist") {
            return String(localized: "Remote'taki repo bulunamadı ya da ona erişim yetkin yok.")
        }
        if has("protected branch", "GH006", "GH013") { return String(localized: "Remote bu branch'e doğrudan push'u kabul etmiyor (korumalı branch).") }
        if has("hook declined", "pre-push hook", "pre-receive hook") { return String(localized: "Bir git hook'u işlemi reddetti.") }
        if has("index.lock", "Another git process") {
            return String(localized: "Repoda başka bir git işlemi sürüyor. Biraz sonra yeniden dene.")
        }
        if has("would be overwritten") { return String(localized: "Commit edilmemiş değişikliklerin ezilecekti; hiçbir şey değişmedi. Önce commit et ya da stash'le.") }
        if has("already checked out at", "already used by worktree", "refusing to fetch into branch") { return String(localized: "Branch başka bir worktree'de açık.") }
        return nil
    }

    // MARK: Uzak karşılık

    private static func remotes(in directory: String) async -> [String] {
        await text(["remote"], in: directory).split(separator: "\n").map(String.init)
    }

    /// Yerel dalın izlediği uzak dal. Yoksa, silinmişse ya da yerel bir dalı izliyorsa `nil`.
    static func upstream(of branch: String, in directory: String) async -> Upstream? {
        let format = "--format=%(upstream)%1f%(upstream:remotename)%1f%(upstream:remoteref)%1f%(upstream:track)"
        let fields = await text(["for-each-ref", format, "refs/heads/\(branch)"], in: directory).split(separator: "\n").first?
            .split(separator: "\u{1f}", omittingEmptySubsequences: false).map(String.init) ?? []
        guard fields.count == 4, fields[0].hasPrefix("refs/remotes/"), !fields[1].isEmpty, fields[2].hasPrefix("refs/heads/"), fields[3] != "[gone]" else { return nil }
        return Upstream(remote: fields[1], branch: String(fields[2].dropFirst("refs/heads/".count)), ref: fields[0])
    }

    /// Uzak dal satırının (`origin/dev`) uzak deposu ve dalı.
    static func upstream(from ref: GitRef, in directory: String) async -> Upstream? {
        guard ref.kind == .remote, let parts = splitRemote(ref.name, remotes: await remotes(in: directory)) else { return nil }
        return Upstream(remote: parts.remote, branch: parts.branch, ref: ref.full)
    }

    /// `a`'da olup `b`'de olmayan ve `b`'de olup `a`'da olmayan commit sayıları.
    static func divergence(_ a: String, _ b: String, in directory: String) async -> (ahead: Int, behind: Int)? {
        let counts = await text(["rev-list", "--left-right", "--count", "\(a)...\(b)", "--"], in: directory).split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        return counts.count == 2 ? (counts[0], counts[1]) : nil
    }

    /// `from`'da olmayıp `to`'da olan commit'ler ve ayrılma noktasından bu yana değişen dosyalar.
    static func range(_ kind: CommitRange.Kind, branch: String, other: String, from: String, to: String, in directory: String) async -> CommitRange {
        // Dallar sonradan ilerlese de aralık aynı commit'leri göstersin diye uçlar hash'e çevrilir.
        async let start = text(["rev-parse", "\(from)^{commit}"], in: directory)
        async let end = text(["rev-parse", "\(to)^{commit}"], in: directory)
        let (from, to) = await (start, end)
        async let count = text(["rev-list", "--count", "\(from)..\(to)", "--"], in: directory)
        let base = await text(["merge-base", from, to], in: directory)
        let root = base.isEmpty ? emptyTree : base
        let files = await changes(from: root, to: to, in: directory)
        return CommitRange(kind: kind, branch: branch, other: other, from: from, to: to, base: root, count: Int(await count) ?? 0, fileCount: files.count)
    }

    // MARK: Pull

    /// Uzak deponun yeniliklerini indirir; dallara ve dosyalara dokunmaz. Dal uzakta silinmişse hata verir.
    static func fetch(_ source: Upstream, in directory: String) async throws(GitFailure) {
        try check(await runRemote(["fetch", source.remote], in: directory))
        // Silinen dalın eski kaydı bu Mac'te durur; ona bakıp "güncel" denmesin.
        let located = await text(["rev-parse", "--git-path", "FETCH_HEAD"], in: directory)
        let path = located.hasPrefix("/") ? located : directory + "/" + located
        guard let heads = try? String(contentsOfFile: path, encoding: .utf8), heads.contains("\tbranch '") else { return }
        guard heads.contains("\tbranch '\(source.branch)' of ") else {
            throw GitFailure(message: String(localized: "\(source.name) artık remote'ta yok; silinmiş ya da adı değişmiş olabilir."))
        }
    }

    /// İndirilmiş uzak dalı üzerinde olunan dala katar. İki taraf ayrışmışsa ve yöntem verilmemişse hiçbir şey yapmadan `diverged` döner.
    /// Conflict çıkarsa işlem yarıda bırakılır ve `conflictKept` atılır.
    static func integrate(_ source: Upstream, into branch: String, strategy: PullStrategy, in directory: String) async throws(GitFailure) -> PullOutcome {
        try await requireNoOperation(in: directory)
        guard let counts = await divergence("HEAD", source.ref, in: directory) else {
            throw GitFailure(message: String(localized: "\(branch) ile \(source.name) karşılaştırılamadı."))
        }
        if counts.behind == 0 { return .upToDate(source) }
        let before = await text(["rev-parse", "HEAD"], in: directory)
        let tip = await text(["rev-parse", source.ref], in: directory)
        if counts.ahead > 0, strategy == .configured { return .diverged(ahead: counts.ahead, behind: counts.behind, source) }
        let arrived = await range(.incoming, branch: branch, other: source.name, from: before, to: tip, in: directory)
        if counts.ahead == 0 {
            try check(await run(["merge", "--ff-only", source.ref], in: directory, environment: quiet))
        } else if strategy == .merge {
            _ = try await merge(source.asRef, in: directory)
        } else {
            _ = try await rebase(onto: source.asRef, in: directory)
        }
        return .updated(arrived, before: before)
    }

    /// Üzerinde olunmayan bir dalı uzak dalın ucuna ilerletir; çalışma kopyasına dokunmaz. Yalnızca fast-forward yapar.
    static func advance(_ branch: String, to source: Upstream, in directory: String) async throws(GitFailure) -> PullOutcome {
        let full = "refs/heads/\(branch)"
        guard let counts = await divergence(full, source.ref, in: directory) else {
            throw GitFailure(message: String(localized: "\(branch) ile \(source.name) karşılaştırılamadı."))
        }
        if counts.behind == 0 { return .upToDate(source) }
        if counts.ahead > 0 { return .diverged(ahead: counts.ahead, behind: counts.behind, source) }
        let before = await text(["rev-parse", full], in: directory)
        let tip = await text(["rev-parse", source.ref], in: directory)
        // Git burada da korur: dal bir worktree'de açıksa ya da ileri sarma değilse reddeder.
        try check(await run(["fetch", "--no-tags", "--no-recurse-submodules", ".", "\(source.ref):\(full)"], in: directory))
        return .updated(await range(.incoming, branch: branch, other: source.name, from: before, to: tip, in: directory), before: before)
    }

    // MARK: Push

    static let pushListLimit = 500

    /// Dalın nereye, hangi commit'lerle gideceği. Uzak depoya bağlanmaz; son fetch'e göredir.
    static func pushPlan(for branch: String, in directory: String) async throws(GitFailure) -> PushPlan {
        let tip = await tip(of: branch, in: directory)
        guard !tip.isEmpty else { throw GitFailure(message: String(localized: "\(branch) branch'i bulunamadı.")) }
        let all = await remotes(in: directory)
        guard !all.isEmpty else { throw GitFailure(message: String(localized: "Bu reponun remote'u yok.")) }
        let tracked = await upstream(of: branch, in: directory)
        var chosen = await text(["config", "--get", "branch.\(branch).pushRemote"], in: directory)
        if chosen.isEmpty { chosen = await text(["config", "--get", "remote.pushDefault"], in: directory) }
        // İzlenen dal uzakta silinmişse de git push'u o remote'a yapar.
        let configured = await text(["config", "--get", "branch.\(branch).remote"], in: directory)
        let remote = [chosen, tracked?.remote ?? "", configured, "origin"].first(where: all.contains) ?? all[0]
        // `git push`un varsayılanı gibi: başka adla izlenen dala (ör. dev'den açılmış bir dal) yanlışlıkla gönderilmez.
        let followsUpstream = ["upstream", "tracking"].contains(await text(["config", "--get", "push.default"], in: directory))
        var target = branch
        if let tracked, tracked.remote == remote, tracked.branch == branch || followsUpstream { target = tracked.branch }
        let isTracked = tracked?.remote == remote && tracked?.branch == target
        let ref = isTracked ? tracked?.ref ?? "" : "refs/remotes/\(remote)/\(target)"
        let exists = await run(["rev-parse", "--verify", "-q", ref], in: directory).ok

        let revisions = exists ? ["\(ref)..\(tip)"] : [tip, "--not", "--remotes=\(remote)"]
        let commits = await history(revisions: revisions, limit: pushListLimit, in: directory) ?? []
        let total = commits.count < pushListLimit ? commits.count : Int(await text(["rev-list", "--count"] + revisions, in: directory)) ?? commits.count
        var base = tip
        if exists {
            let common = await text(["merge-base", ref, tip], in: directory)
            base = common.isEmpty ? emptyTree : common
        } else if !commits.isEmpty {
            // Yeni dalın commit'leri, uzakta bulunan en yakın commit'in üstünde başlar.
            let boundary = await text(["rev-list", "--boundary", "--topo-order"] + revisions, in: directory).split(separator: "\n").last { $0.hasPrefix("-") }
            base = boundary.map { String($0.dropFirst()) } ?? emptyTree
        }
        return PushPlan(branch: branch, remote: remote, target: target, createsBranch: !exists,
                        remoteTip: exists ? await text(["rev-parse", ref], in: directory) : nil,
                        otherUpstream: tracked.flatMap { $0.remote == remote && $0.branch != target ? $0.name : nil },
                        setsUpstream: !isTracked && (tracked == nil || tracked?.remote == remote),
                        tip: tip, commits: commits, total: total, base: base,
                        files: total == 0 ? [] : await changes(from: base, to: tip, in: directory),
                        behind: exists ? await divergence(tip, ref, in: directory)?.behind ?? 0 : 0)
    }

    /// Yalnızca planda görünen commit'i gönderir. Zorlama yok: uzak dal ilerlemişse `rejected` döner ve hiçbir şey değişmez;
    /// seçilen tag'ler de gitmez.
    static func push(_ plan: PushPlan, tags: PushTags?, in directory: String) async throws(GitFailure) -> PushResult {
        let flags: [String] = switch tags {
        case nil: ["--no-follow-tags"]
        case .branch: ["--follow-tags"]
        case .all: ["--tags"]
        }
        let command = ["push", "--porcelain"] + flags, target = [plan.remote, "\(plan.tip):refs/heads/\(plan.target)"]
        // Git dalı reddederken tag'leri kabul edebilir; `--atomic` ile ikisi birlikte gider ya da hiçbiri gitmez.
        let output = await runRemote(command + (tags == nil ? [] : ["--atomic"]) + target, in: directory)
        let result = parsePush(output.stdout, target: plan.target)
        if tags != nil, result?.branch != .rejected, output.stdout.contains("(atomic push failed)") || output.stderr.contains("does not support --atomic") {
            // Engel dal değil: bir tag uzakta başka bir commit'i gösteriyor ya da remote `--atomic` bilmiyor. Önce dal, sonra tag'ler.
            var sent = try await push(plan, tags: nil, in: directory)
            guard sent.branch != .rejected else { return sent }
            let rest = await runRemote(command + target, in: directory)
            guard let result = parsePush(rest.stdout, target: plan.target) else { throw .git(rest) }
            (sent.tags, sent.refusedTags) = (result.tags, result.refusedTags)
            return sent
        }
        guard let result else { throw .git(output) }
        if result.branch != .rejected, plan.setsUpstream {
            _ = await run(["branch", "--set-upstream-to=\(plan.targetName)", plan.branch], in: directory)
        }
        return result
    }

    /// `git push --porcelain` satırları: `<işaret>\t<kaynak>:<hedef>\t<özet>`. Dalın sonucu yoksa ya da ilerlemiş uzak dal dışında
    /// bir nedenle reddedildiyse `nil`; o zaman git'in kendi iletisi gösterilir.
    static func parsePush(_ text: String, target: String) -> PushResult? {
        var branch: PushResult.Branch?
        var result = PushResult(branch: .upToDate)
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 3, let flag = fields[0].first, let destination = fields[1].split(separator: ":").last else { continue }
            if destination == "refs/heads/\(target)" {
                switch flag {
                case "!":
                    guard fields[2].contains("(fetch first)") || fields[2].contains("(non-fast-forward)") else { return nil }
                    branch = .rejected
                case "=": branch = .upToDate
                default: branch = .pushed
                }
            } else if destination.hasPrefix("refs/tags/") {
                let name = String(destination.dropFirst("refs/tags/".count))
                if flag == "!" { result.refusedTags.append(name) } else if flag != "=" { result.tags.append(name) }
            }
        }
        guard let branch else { return nil }
        result.branch = branch
        return result
    }

    /// Yerel dalın ucu; dal yoksa boş.
    static func tip(of branch: String, in directory: String) async -> String { await text(["rev-parse", "--verify", "-q", "refs/heads/\(branch)"], in: directory) }

    /// Commit yerel dalın geçmişinde mi.
    static func contains(_ commit: String, in branch: String, directory: String) async -> Bool {
        await run(["merge-base", "--is-ancestor", commit, "refs/heads/\(branch)"], in: directory).ok
    }

    /// Uzak depodaki dalın o anki ucu. Dal yoksa boş; sorulamadıysa `nil`.
    static func remoteTip(_ upstream: Upstream, in directory: String) async -> String? {
        let output = await runRemote(["ls-remote", upstream.remote, "refs/heads/\(upstream.branch)"], in: directory, timeout: .seconds(20))
        return output.ok ? output.stdout.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "" : nil
    }

    // MARK: Dal açma, geçme, yeniden adlandırma

    /// Yazılan adın dal adı olmasına engel; yoksa `nil`. Git'in ad kuralları (`git check-ref-format`).
    static func branchNameProblem(_ name: String, existing: [GitRef]) -> String? {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        let invalid = name.unicodeScalars.contains { $0.value < 33 || $0.value == 127 || " ~^:?*[\\".unicodeScalars.contains($0) }
            || name.contains("..") || name.contains("@{") || name == "@" || name == "HEAD" || name.hasPrefix("-") || name.hasSuffix(".")
            || parts.contains { $0.isEmpty || $0.hasPrefix(".") || $0.hasSuffix(".lock") }
        if invalid { return String(localized: "Geçersiz branch adı. Boşluk, `..`, `~`, `^`, `:` içeremez, `-` ile başlayamaz.") }
        let locals = existing.filter { $0.kind == .local }.map(\.name)
        if locals.contains(name) { return String(localized: "\(name) adında bir branch zaten var.") }
        // Git dalları klasör gibi saklar: `ozellik` varken `ozellik/x` açılamaz.
        if let clash = locals.first(where: { $0.hasPrefix(name + "/") || name.hasPrefix($0 + "/") }) {
            return String(localized: "\(clash) branch'i varken bu ad kullanılamaz.")
        }
        return nil
    }

    private static func requireBranchName(_ name: String, existing: [GitRef]) throws(GitFailure) {
        if let problem = branchNameProblem(name, existing: existing) { throw GitFailure(message: problem) }
    }

    /// Dal açar, geçmez. Uzak daldan açılsa da onu izlemez; yoksa ilk push yanlış dala giderdi.
    static func createBranch(_ name: String, at start: GitStart, existing: [GitRef], in directory: String) async throws(GitFailure) {
        try requireBranchName(name, existing: existing)
        try check(await run(["branch", "--no-track", name, start.revision], in: directory))
    }

    /// Yalnızca bu Mac'teki ad değişir.
    static func renameBranch(_ ref: GitRef, to name: String, existing: [GitRef], in directory: String) async throws(GitFailure) {
        guard ref.kind == .local else { throw GitFailure(message: String(localized: "Yalnızca local branch'lerin adı değişir.")) }
        try requireBranchName(name, existing: existing.filter { $0.full != ref.full })
        try check(await run(["branch", "-m", ref.name, name], in: directory))
    }

    /// Silinen dalı aynı commit'te, aynı uzak dalı izleyecek biçimde geri açar.
    static func restoreBranch(_ name: String, tip: String, upstream: String?, in directory: String) async throws(GitFailure) {
        try check(await run(["branch", "--no-track", name, tip], in: directory))
        if let upstream { _ = await run(["branch", "--set-upstream-to=\(upstream)", name], in: directory) }
    }

    static func restoreTag(_ name: String, object: String, in directory: String) async throws(GitFailure) {
        // Açıklamalı tag'in nesnesi de olduğu gibi geri gelir. Boş eski değer: bu arada açılmış aynı adlı tag ezilmez.
        try check(await run(["update-ref", "refs/tags/\(name)", object, ""], in: directory))
    }

    /// Dala geçer. Commit edilmemiş dosyalar ezilecekse geçmez ve dosyaları döner.
    static func checkout(_ target: CheckoutTarget, existing: [GitRef], in directory: String) async throws(GitFailure) -> CheckoutOutcome {
        do {
            switch target {
            case .branch(let ref): try await switchBranch(to: ref, existing: existing, in: directory)
            case .new(let name, let start):
                try requireBranchName(name, existing: existing)
                try await switchHead(to: name, ["--no-track", "-c", name, start.revision], in: directory)
            }
            return .done
        } catch {
            let found = overwrittenFiles(in: error.message)
            guard !(found.files + found.untracked).isEmpty else { throw error }
            return .blocked(files: found.files, untracked: found.untracked)
        }
    }

    /// Git'in "would be overwritten by checkout" iletisindeki dosyalar: izlenenler ve izlenmeyenler.
    static func overwrittenFiles(in message: String) -> (files: [String], untracked: [String]) {
        var files: [String] = [], untracked: [String] = []
        var isUntracked: Bool?
        for line in message.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.contains("would be overwritten by") {
                isUntracked = line.contains("untracked")
            } else if line.hasPrefix("\t"), let isUntracked {
                let path = String(line.dropFirst())
                if isUntracked { untracked.append(path) } else { files.append(path) }
            } else {
                isUntracked = nil
            }
        }
        return (files, untracked)
    }

    /// Commit edilmemiş değişiklikleri stash'e alıp geçer ve orada geri uygular. Geçilemezse değişiklikler eski yerine konur ve hata atılır.
    static func stashAndCheckout(_ target: CheckoutTarget, existing: [GitRef], in directory: String) async throws(GitFailure) -> StashedCheckout {
        try await requireNoOperation(in: directory)
        let title = "Kokpit checkout: \(target.name)"
        // Daha önce geri uygulanamamış aynı adlı bir stash yenisi sanılmasın.
        let older = Set(await stashes(in: directory).map(\.id))
        try await stashSave(message: title, includeUntracked: false, in: directory)
        guard let saved = await stashes(in: directory).first(where: { $0.title == title && !older.contains($0.id) }) else {
            throw GitFailure(message: String(localized: "Değişiklikler stash'e alınamadı."))
        }
        do throws(GitFailure) {
            if case .blocked(let files, let untracked) = try await checkout(target, existing: existing, in: directory) {
                throw GitFailure(message: String(localized: "Şu dosyalar checkout'u engelliyor: \((files + untracked).joined(separator: ", "))"))
            }
        } catch {
            // `--index`: hazırlanmış (staged) dosyalar da olduğu gibi geri gelir. Araya giren stash sırayı kaydırabilir; hash kaymaz.
            guard await run(["stash", "apply", "--index", saved.id], in: directory).ok else {
                throw GitFailure(message: String(localized: "Değişikliklerin geri konamadı; stash listesinde “\(title)” adıyla duruyor.") + "\n" + error.message)
            }
            if let entry = await stashes(in: directory).first(where: { $0.id == saved.id }) { _ = try? await stashDrop(entry, in: directory) }
            throw error
        }
        let entry = await stashes(in: directory).first { $0.id == saved.id } ?? saved
        do throws(GitFailure) {
            return try await stashApply(entry, pop: true, in: directory) ? .conflict : .applied
        } catch {
            return .kept(error)
        }
    }
}
