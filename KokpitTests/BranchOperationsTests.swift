import Foundation
import Testing
@testable import Kokpit

/// Çıplak bir uzak depo ve ondan alınmış iki kopya; her test kendi geçici klasöründe çalışır.
struct GitSandbox {
    let root: String
    var origin: String { root + "/origin.git" }
    var mine: String { root + "/benim" }
    var theirs: String { root + "/onlarin" }

    init() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "kokpit-islem-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        root = url.path(percentEncoded: false)
        try await git(root, "init", "-q", "--bare", "-b", "main", origin)
        try await git(root, "clone", "-q", origin, mine)
        try await configure(mine)
        try await git(mine, "checkout", "-q", "-b", "main")
        try await commit(mine, "a.txt", "bir\n", "ilk")
        try await git(mine, "push", "-q", "-u", "origin", "main")
        try await git(mine, "checkout", "-q", "-b", "dev")
        try await git(mine, "push", "-q", "-u", "origin", "dev")
        try await git(root, "clone", "-q", origin, theirs)
        try await configure(theirs)
        try await git(theirs, "checkout", "-q", "dev")
    }

    func remove() { try? FileManager.default.removeItem(atPath: root) }

    func git(_ path: String, _ arguments: String...) async throws {
        let output = await GitService.run(arguments, in: path)
        try #require(output.ok, "git \(arguments.joined(separator: " ")): \(output.stderr)")
    }

    func configure(_ path: String) async throws {
        for (key, value) in [("user.name", "Deneme"), ("user.email", "deneme@example.com"), ("commit.gpgsign", "false")] { try await git(path, "config", key, value) }
    }

    func write(_ path: String, _ file: String, _ text: String) throws { try text.write(toFile: path + "/" + file, atomically: true, encoding: .utf8) }
    func read(_ path: String, _ file: String) -> String? { try? String(contentsOfFile: path + "/" + file, encoding: .utf8) }

    func commit(_ path: String, _ file: String, _ text: String, _ message: String) async throws {
        try write(path, file, text)
        try await git(path, "add", "-A")
        try await git(path, "commit", "-q", "-m", message)
    }

    func subjects(_ path: String, _ revision: String = "HEAD") async -> [String] {
        (await GitService.history(revision: revision, limit: 50, in: path) ?? []).map(\.subject)
    }

    func head(_ path: String) async -> String { await GitService.text(["symbolic-ref", "--short", "-q", "HEAD"], in: path) }
    func tip(_ path: String, _ revision: String = "HEAD") async -> String { await GitService.text(["rev-parse", revision], in: path) }

    /// Öteki kopyada commit atıp gönderir.
    func theyPush(_ file: String, _ text: String, _ message: String) async throws {
        try await commit(theirs, file, text, message)
        try await git(theirs, "push", "-q")
    }

    /// Git'in o anda çalıştıracağı bir hook yazar.
    func hook(_ name: String, _ script: String, in path: String) throws {
        let file = path + "/.git/hooks/" + name
        try FileManager.default.createDirectory(atPath: path + "/.git/hooks", withIntermediateDirectories: true)
        try "#!/bin/sh\n\(script)\n".write(toFile: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file)
    }

    /// Sonraki fetch uzak depoya bağlanırken `script` benim kopyamda çalışır: indirme sürerken yapılan işin yerine geçer.
    func duringFetch(_ script: String) async throws {
        let file = root + "/fetch-sirasinda.sh"
        try "#!/bin/sh\n(unset GIT_DIR; cd '\(mine)' && \(script)) >/dev/null 2>&1\nexec git-upload-pack \"$@\"\n".write(toFile: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file)
        try await git(mine, "config", "remote.origin.uploadpack", file)
    }

    func ref(_ name: String, in path: String) async throws -> GitRef {
        try #require(await GitService.refs(in: path).first { $0.name == name })
    }
}

@Suite("Branch işlemleri")
struct BranchOperationsTests {
    // MARK: Pull

    @Test func baskaBranchCheckoutYapmadanGuncellenir() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.git(box.mine, "switch", "-q", "main")
        try box.write(box.mine, "a.txt", "kaydedilmedi\n")
        try await box.theyPush("b.txt", "iki\n", "birinci")
        try await box.theyPush("c.txt", "üç\n", "ikinci")

        let source = try #require(await GitService.upstream(of: "dev", in: box.mine))
        #expect(source == Upstream(remote: "origin", branch: "dev", ref: "refs/remotes/origin/dev"))
        try await GitService.fetch(source, in: box.mine)
        let before = await box.tip(box.mine, "dev")
        guard case .updated(let range, before) = try await GitService.advance("dev", to: source, in: box.mine) else {
            Issue.record("dev güncellenmedi")
            return
        }
        #expect(range.count == 2 && range.fileCount == 2 && range.branch == "dev" && range.other == "origin/dev")
        #expect(await box.subjects(box.mine, range.revision) == ["ikinci", "birinci"])
        #expect(await box.subjects(box.mine, "dev") == ["ikinci", "birinci", "ilk"])
        // Üzerinde olunan branch ve kaydedilmemiş dosya olduğu gibi durur.
        #expect(await box.head(box.mine) == "main")
        #expect(box.read(box.mine, "a.txt") == "kaydedilmedi\n")
        #expect(try await GitService.advance("dev", to: source, in: box.mine) == .upToDate(source))
    }

    @Test func ayrismisBranchSormadanBirlestirilmez() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.theyPush("b.txt", "iki\n", "onlarin isi")
        try await box.commit(box.mine, "c.txt", "üç\n", "benim isim")
        let source = try #require(await GitService.upstream(of: "dev", in: box.mine))
        try await GitService.fetch(source, in: box.mine)
        let before = await box.tip(box.mine)
        #expect(try await GitService.integrate(source, into: "dev", strategy: .configured, in: box.mine) == .diverged(ahead: 1, behind: 1, source))
        #expect(await box.tip(box.mine) == before)

        guard case .updated(let range, _) = try await GitService.integrate(source, into: "dev", strategy: .rebase, in: box.mine) else {
            Issue.record("rebase yapılmadı")
            return
        }
        // Gelenler yalnızca onların commit'i ve dosyasıdır; benimkiler sayılmaz.
        #expect(range.count == 1 && range.fileCount == 1)
        #expect(await box.subjects(box.mine, range.revision) == ["onlarin isi"])
        #expect(await box.subjects(box.mine) == ["benim isim", "onlarin isi", "ilk"])

        // Üzerinde olunmayan ayrışmış branch'e dokunulmaz.
        try await box.theyPush("d.txt", "dört\n", "sonraki")
        try await box.git(box.mine, "switch", "-q", "main")
        try await GitService.fetch(source, in: box.mine)
        #expect(try await GitService.advance("dev", to: source, in: box.mine) == .diverged(ahead: 1, behind: 1, source))
    }

    @Test func pullMergeVeConflict() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.theyPush("b.txt", "iki\n", "onlarin isi")
        try await box.commit(box.mine, "c.txt", "üç\n", "benim isim")
        let source = try #require(await GitService.upstream(of: "dev", in: box.mine))
        try await GitService.fetch(source, in: box.mine)
        guard case .updated(let range, _) = try await GitService.integrate(source, into: "dev", strategy: .merge, in: box.mine) else {
            Issue.record("merge yapılmadı")
            return
        }
        #expect(range.count == 1 && range.fileCount == 1)
        #expect(await GitService.history(revision: "HEAD", limit: 1, in: box.mine)?.first?.isMerge == true)

        try await box.git(box.theirs, "pull", "-q", "--no-rebase")
        try await box.theyPush("a.txt", "onlarin\n", "onlar a")
        try await box.commit(box.mine, "a.txt", "benim\n", "ben a")
        try await GitService.fetch(source, in: box.mine)
        await #expect(throws: GitFailure.conflict) {
            _ = try await GitService.integrate(source, into: "dev", strategy: .merge, in: box.mine)
        }
        #expect(await GitService.conflictState(in: box.mine) == ConflictState(operation: .merge, files: ["a.txt"]))
        // Yarım işlem varken yenisi başlamaz.
        await #expect(throws: GitFailure.self) { _ = try await GitService.integrate(source, into: "dev", strategy: .merge, in: box.mine) }
    }

    @Test func uzaktaSilinenBranchGuncelSayilmaz() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.git(box.theirs, "push", "-q", "origin", "--delete", "dev")
        let source = try #require(await GitService.upstream(of: "dev", in: box.mine))
        do {
            try await GitService.fetch(source, in: box.mine)
            Issue.record("Silinmiş branch fark edilmedi")
        } catch {
            #expect(error.message.contains("artık remote'ta yok"))
        }
        // Kaydı da silinmişse izlenen branch yok sayılır.
        try await box.git(box.mine, "fetch", "-q", "--prune")
        #expect(await GitService.upstream(of: "dev", in: box.mine) == nil)
        let dev = try await box.ref("dev", in: box.mine)
        #expect(dev.isGone && dev.upstream == "origin/dev" && dev.ahead == 0)
        #expect(await GitService.upstream(of: "yok", in: box.mine) == nil)
    }

    // MARK: Push

    @Test func pushYalnizcaGorunenCommitiGonderir() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.commit(box.mine, "b.txt", "bir\niki\n", "birinci")
        try await box.commit(box.mine, "c.txt", "üç\n", "ikinci")
        // Üzerinde olunmayan branch de gönderilir.
        try await box.git(box.mine, "switch", "-q", "main")
        let plan = try await GitService.pushPlan(for: "dev", in: box.mine)
        #expect(plan.commits.map(\.subject) == ["ikinci", "birinci"] && plan.total == 2)
        #expect(plan.files.map(\.path) == ["b.txt", "c.txt"] && plan.files.first?.added == 2)
        #expect(plan.targetName == "origin/dev" && !plan.createsBranch && !plan.setsUpstream && plan.behind == 0)

        // Pencere açıkken atılan commit gitmez.
        try await box.git(box.mine, "switch", "-q", "dev")
        try await box.commit(box.mine, "d.txt", "dört\n", "sonradan")
        #expect(try await GitService.push(plan, tags: nil, in: box.mine) == PushResult(branch: .pushed))
        #expect(await box.subjects(box.origin, "refs/heads/dev") == ["ikinci", "birinci", "ilk"])
        #expect(try await box.ref("dev", in: box.mine).ahead == 1)
        #expect(try await GitService.push(plan, tags: nil, in: box.mine).branch == .upToDate)
    }

    @Test func ilerlemisUzakBranchPushuReddeder() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.theyPush("b.txt", "iki\n", "onlarin isi")
        try await box.commit(box.mine, "c.txt", "üç\n", "benim isim")
        let stale = try await GitService.pushPlan(for: "dev", in: box.mine)
        #expect(stale.behind == 0, "fetch yapılmadan bilinmez")
        #expect(try await GitService.push(stale, tags: nil, in: box.mine).branch == .rejected)
        #expect(await box.subjects(box.origin, "refs/heads/dev") == ["onlarin isi", "ilk"])
        try await GitService.fetch(stale.upstream, in: box.mine)
        let known = try await GitService.pushPlan(for: "dev", in: box.mine)
        #expect(known.behind == 1 && known.total == 1)
        #expect(try await GitService.push(known, tags: nil, in: box.mine).branch == .rejected)
    }

    @Test func yeniBranchKendiAdiylaGider() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        // origin/dev'den açılan branch dev'i izlemez; ilk push dev'e gitmez.
        let start = GitStart(try await box.ref("origin/dev", in: box.mine))
        let existing = await GitService.refs(in: box.mine)
        #expect(try await GitService.checkout(.new(name: "ozellik/kart", start: start), existing: existing, in: box.mine) == .done)
        #expect(await GitService.upstream(of: "ozellik/kart", in: box.mine) == nil)
        let empty = try await GitService.pushPlan(for: "ozellik/kart", in: box.mine)
        #expect(empty.createsBranch && empty.total == 0 && empty.files.isEmpty)
        try await box.commit(box.mine, "k.txt", "kart\n", "kart")
        let plan = try await GitService.pushPlan(for: "ozellik/kart", in: box.mine)
        #expect(plan.createsBranch && plan.setsUpstream && plan.targetName == "origin/ozellik/kart")
        #expect(plan.commits.map(\.subject) == ["kart"] && plan.files.map(\.path) == ["k.txt"])
        #expect(try await GitService.push(plan, tags: nil, in: box.mine).branch == .pushed)
        #expect(await GitService.upstream(of: "ozellik/kart", in: box.mine)?.name == "origin/ozellik/kart")
        #expect(await box.subjects(box.origin, "refs/heads/dev") == ["ilk"])
    }

    @Test func baskaAdiIzleyenBranchOnaGitmez() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.git(box.mine, "switch", "-q", "-c", "duzeltme", "--track", "origin/dev")
        try await box.commit(box.mine, "d.txt", "d\n", "düzeltme")
        let plan = try await GitService.pushPlan(for: "duzeltme", in: box.mine)
        #expect(plan.target == "duzeltme" && plan.createsBranch && plan.otherUpstream == "origin/dev" && plan.setsUpstream)
        // Kullanıcı git'e "izlenen branch'e gönder" demişse ona uyulur.
        try await box.git(box.mine, "config", "push.default", "upstream")
        let explicit = try await GitService.pushPlan(for: "duzeltme", in: box.mine)
        #expect(explicit.target == "dev" && !explicit.createsBranch && !explicit.setsUpstream && explicit.otherUpstream == nil)
    }

    @Test func tagSecimineGoreGider() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.git(box.mine, "tag", "-a", "v0", "-m", "eski", "main")
        try await box.commit(box.mine, "b.txt", "iki\n", "birinci")
        try await box.git(box.mine, "tag", "-a", "v1", "-m", "bir")
        try await box.git(box.mine, "switch", "-q", "-c", "yan")
        try await box.commit(box.mine, "y.txt", "yan\n", "yan")
        try await box.git(box.mine, "tag", "-a", "v2", "-m", "yan")
        let plan = try await GitService.pushPlan(for: "dev", in: box.mine)
        let pushed = try await GitService.push(plan, tags: .branch, in: box.mine)
        // Yalnızca gönderilen branch'in geçmişindeki tag'ler.
        #expect(pushed.branch == .pushed && Set(pushed.tags) == ["v0", "v1"])
        let all = try await GitService.push(try await GitService.pushPlan(for: "dev", in: box.mine), tags: .all, in: box.mine)
        #expect(all.branch == .upToDate && all.tags == ["v2"])
    }

    @Test func reddedilenPushTagleriDeGondermez() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.theyPush("b.txt", "iki\n", "onlarin isi")
        try await box.commit(box.mine, "c.txt", "üç\n", "benim isim")
        try await box.git(box.mine, "tag", "-a", "v1", "-m", "bir")
        let plan = try await GitService.pushPlan(for: "dev", in: box.mine)
        for tags in PushTags.allCases {
            #expect(try await GitService.push(plan, tags: tags, in: box.mine).branch == .rejected)
            #expect(await GitService.refs(in: box.origin).contains { $0.kind == .tag } == false)
        }
    }

    @Test func remotetaBaskaCommitiGosterenTagDaliEngellemez() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.git(box.theirs, "tag", "v1", "main")
        try await box.git(box.theirs, "push", "-q", "origin", "v1")
        try await box.commit(box.mine, "c.txt", "üç\n", "benim isim")
        try await box.git(box.mine, "tag", "v1")
        try await box.git(box.mine, "tag", "v2")
        let result = try await GitService.push(try await GitService.pushPlan(for: "dev", in: box.mine), tags: .all, in: box.mine)
        #expect(result == PushResult(branch: .pushed, tags: ["v2"], refusedTags: ["v1"]))
        #expect(await box.subjects(box.origin, "refs/heads/dev") == ["benim isim", "ilk"])
        // Gidecek commit yokken de reddedilen tag ötekileri tutmaz.
        try await box.git(box.mine, "tag", "v3")
        let again = try await GitService.push(try await GitService.pushPlan(for: "dev", in: box.mine), tags: .all, in: box.mine)
        #expect(again == PushResult(branch: .upToDate, tags: ["v3"], refusedTags: ["v1"]))
    }

    /// İzlediği dal uzakta silinmiş olsa da push kendi remote'una gider.
    @Test func silinmisDaliIzleyenBranchKendiRemotunaGider() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        let fork = box.root + "/fork.git"
        try await box.git(box.root, "init", "-q", "--bare", fork)
        try await box.git(box.mine, "remote", "add", "fork", fork)
        try await box.git(box.mine, "switch", "-q", "-c", "yan")
        try await box.git(box.mine, "push", "-q", "-u", "fork", "yan")
        try await box.git(fork, "branch", "-D", "yan")
        try await box.git(box.mine, "fetch", "-q", "--prune", "fork")
        let plan = try await GitService.pushPlan(for: "yan", in: box.mine)
        #expect(plan.targetName == "fork/yan" && plan.createsBranch)
    }

    @Test func pushCiktisiOkunur() {
        let accepted = "To https://example.com/x.git\n \trefs/heads/dev:refs/heads/dev\t1..2\n*\trefs/tags/v1:refs/tags/v1\t[new tag]\n!\trefs/tags/v0:refs/tags/v0\t[rejected] (already exists)\nDone"
        #expect(GitService.parsePush(accepted, target: "dev") == PushResult(branch: .pushed, tags: ["v1"], refusedTags: ["v0"]))
        #expect(GitService.parsePush("!\tabc:refs/heads/dev\t[rejected] (non-fast-forward)", target: "dev")?.branch == .rejected)
        // Korumalı branch "önce pull yap" diye anlatılmaz.
        #expect(GitService.parsePush("!\tabc:refs/heads/dev\t[remote rejected] (protected branch hook declined)", target: "dev") == nil)
        #expect(GitService.parsePush("", target: "dev") == nil)
    }

    // MARK: Branch

    @Test func branchAcilirAdiDegisirVeGeriGelir() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        var refs = await GitService.refs(in: box.mine)
        let main = GitStart(try await box.ref("main", in: box.mine))
        try await GitService.createBranch("deneme", at: main, existing: refs, in: box.mine)
        #expect(await box.head(box.mine) == "dev")
        refs = await GitService.refs(in: box.mine)
        await #expect(throws: GitFailure.self) { try await GitService.createBranch("deneme", at: main, existing: refs, in: box.mine) }

        let dev = try await box.ref("dev", in: box.mine)
        try await GitService.renameBranch(dev, to: "gelistirme", existing: refs, in: box.mine)
        #expect(await box.head(box.mine) == "gelistirme")
        #expect(await GitService.upstream(of: "gelistirme", in: box.mine)?.name == "origin/dev")
        #expect(await box.subjects(box.origin, "refs/heads/dev") == ["ilk"])

        try await box.git(box.mine, "switch", "-q", "main")
        let renamed = try await box.ref("gelistirme", in: box.mine)
        let tip = try await GitService.deleteBranch(renamed, in: box.mine)
        try await GitService.restoreBranch("gelistirme", tip: tip, upstream: renamed.upstream, in: box.mine)
        #expect(try await box.ref("gelistirme", in: box.mine) == renamed)

        try await box.git(box.mine, "tag", "-a", "v1", "-m", "açıklama")
        let tag = try await box.ref("v1", in: box.mine)
        let object = try await GitService.deleteTag(tag, in: box.mine)
        try await GitService.restoreTag("v1", object: object, in: box.mine)
        #expect(try await box.ref("v1", in: box.mine) == tag)
        await #expect(throws: GitFailure.self) { try await GitService.restoreTag("v1", object: object, in: box.mine) }
    }

    @Test func gecersizBranchAdlariSoylenir() {
        let refs = [GitRef(full: "refs/heads/dev", name: "dev", kind: .local), GitRef(full: "refs/heads/a/b", name: "a/b", kind: .local),
                    GitRef(full: "refs/remotes/origin/uzak", name: "origin/uzak", kind: .remote)]
        for name in ["", "iki kelime", "-x", "a..b", "x~1", "x:y", "x/", "/x", "x//y", ".gizli", "x/.y", "x.lock", "x.", "@", "x@{1}", "HEAD", "dev", "dev/x", "a", "a/b/c"] {
            #expect(GitService.branchNameProblem(name, existing: refs) != nil, "\(name)")
        }
        for name in ["uzak", "ozellik/kart", "a/c", "sürüm-1.2", "DEV-12"] { #expect(GitService.branchNameProblem(name, existing: refs) == nil, "\(name)") }
    }

    @Test func engellenenCheckoutDosyalariSoylerVeStashleGecer() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.commit(box.mine, "a.txt", "dev\nson\n", "devde")
        try await box.git(box.mine, "switch", "-q", "main")
        try await box.git(box.mine, "switch", "-q", "-c", "ucuncu")
        try await box.commit(box.mine, "a.txt", "bir\n1\n2\n3\n4\n5\n", "uzun")
        try await box.git(box.mine, "switch", "-q", "-c", "dorduncu")
        try await box.commit(box.mine, "a.txt", "başka\n1\n2\n3\n4\n5\n", "ilk satır")
        try box.write(box.mine, "a.txt", "başka\n1\n2\n3\n4\nbeş\n")
        let refs = await GitService.refs(in: box.mine)
        let target = CheckoutTarget.branch(try await box.ref("ucuncu", in: box.mine))
        #expect(try await GitService.checkout(target, existing: refs, in: box.mine) == .blocked(files: ["a.txt"], untracked: []))
        #expect(await box.head(box.mine) == "dorduncu")

        #expect(try await GitService.stashAndCheckout(target, existing: refs, in: box.mine) == .applied)
        #expect(await box.head(box.mine) == "ucuncu")
        #expect(box.read(box.mine, "a.txt") == "bir\n1\n2\n3\n4\nbeş\n")
        #expect(await GitService.stashes(in: box.mine).isEmpty)

        // Aynı satır iki tarafta da değiştiyse conflict çıkar ve stash durur.
        #expect(try await GitService.stashAndCheckout(.branch(try await box.ref("dev", in: box.mine)), existing: refs, in: box.mine) == .conflict)
        #expect(await box.head(box.mine) == "dev")
        #expect(await GitService.conflictState(in: box.mine)?.files == ["a.txt"])
        #expect(await GitService.stashes(in: box.mine).count == 1)
    }

    @Test func gecilemeyenBranchtaDegisikliklerGeriGelir() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.git(box.mine, "worktree", "add", "-q", box.root + "/ikinci", "main")
        try box.write(box.mine, "a.txt", "kaydedilmedi\n")
        try box.write(box.mine, "yeni.txt", "hazır\n")
        try await box.git(box.mine, "add", "yeni.txt")
        let refs = await GitService.refs(in: box.mine)
        let main = CheckoutTarget.branch(try await box.ref("main", in: box.mine))
        await #expect(throws: GitFailure.self) { _ = try await GitService.stashAndCheckout(main, existing: refs, in: box.mine) }
        #expect(await box.head(box.mine) == "dev")
        #expect(await GitService.stashes(in: box.mine).isEmpty)
        #expect(await GitService.text(["status", "--porcelain"], in: box.mine).split(separator: "\n").count == 2)
        #expect(await GitService.text(["diff", "--cached", "--name-only"], in: box.mine) == "yeni.txt")
    }

    /// post-checkout hook'u hata verince git de hata döner, ama dala geçilmiştir.
    @Test func hookHataVerseDeCheckoutYapilmistir() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try box.hook("post-checkout", "exit 1", in: box.mine)
        let refs = await GitService.refs(in: box.mine), main = CheckoutTarget.branch(try await box.ref("main", in: box.mine))
        try box.write(box.mine, "a.txt", "yarım\n")
        #expect(try await GitService.stashAndCheckout(main, existing: refs, in: box.mine) == .applied)
        #expect(await box.head(box.mine) == "main")
        #expect(box.read(box.mine, "a.txt") == "yarım\n")
        #expect(await GitService.stashes(in: box.mine).isEmpty)
        #expect(try await GitService.checkout(.new(name: "yeni", start: GitStart(try await box.ref("dev", in: box.mine))), existing: refs, in: box.mine) == .done)
        #expect(await box.head(box.mine) == "yeni")
    }

    /// Yalnızca alt modülün içi değiştiyse git stash açmaz ama hata da vermez; eski bir stash yenisi sanılmaz.
    @Test func eskiStashYenisiSanilmaz() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try box.write(box.mine, "a.txt", "eski\n")
        try await box.git(box.mine, "stash", "push", "-q", "-m", "Kokpit checkout: main")
        try await box.git(box.mine, "-c", "protocol.file.allow=always", "submodule", "add", "-q", box.origin, "alt")
        try await box.git(box.mine, "commit", "-q", "-m", "alt modül")
        try box.write(box.mine, "alt/a.txt", "alt modülde\n")
        let refs = await GitService.refs(in: box.mine), main = CheckoutTarget.branch(try await box.ref("main", in: box.mine))
        await #expect(throws: GitFailure.self) { _ = try await GitService.stashAndCheckout(main, existing: refs, in: box.mine) }
        #expect(await box.head(box.mine) == "dev")
        #expect(box.read(box.mine, "a.txt") == "bir\n")
        #expect(await GitService.stashes(in: box.mine).count == 1)
    }

    // MARK: Aynı adlı tag ve uzaktan silme

    @Test func ayniAdliTagDalAdiniBozmaz() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.git(box.mine, "tag", "dev", "main")
        #expect(await GitService.currentBranch(in: box.mine) == "dev")
        #expect(await GitService.headLabel(in: box.mine) == HeadLabel(name: "dev", isDetached: false))
        await #expect(throws: GitFailure.self) { try await GitService.deleteBranch(try await box.ref("dev", in: box.mine), in: box.mine) }
        try await box.git(box.mine, "switch", "-q", "--detach")
        #expect(await GitService.currentBranch(in: box.mine) == nil)
        #expect(await GitService.headLabel(in: box.mine)?.isDetached == true)
    }

    @Test func uzaktanSilmeTagaVeGorulmemisCommitlereDokunmaz() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        // Dal uzakta silinmiş, aynı adlı tag duruyor.
        try await box.git(box.mine, "push", "-q", "origin", "dev:refs/heads/surum", "dev:refs/tags/surum")
        try await box.git(box.mine, "fetch", "-q", "origin")
        try await box.git(box.theirs, "push", "-q", "origin", ":refs/heads/surum")
        let stale = try #require(await GitService.refs(in: box.mine).first { $0.full == "refs/remotes/origin/surum" })
        #expect(try await GitService.deleteRemoteBranch(stale, in: box.mine) == .alreadyGone)
        #expect(await GitService.refs(in: box.origin).contains { $0.full == "refs/tags/surum" })
        #expect(await GitService.refs(in: box.mine).contains { $0.full == stale.full } == false)

        // Son fetch'ten sonra başkası commit göndermiş.
        let dev = try await box.ref("origin/dev", in: box.mine)
        try await box.theyPush("b.txt", "iki\n", "onlarin isi")
        await #expect(throws: GitFailure.self) { _ = try await GitService.deleteRemoteBranch(dev, in: box.mine) }
        #expect(await box.subjects(box.origin, "refs/heads/dev") == ["onlarin isi", "ilk"])
        try await GitService.fetch(in: box.mine)
        guard case .deleted(let tip) = try await GitService.deleteRemoteBranch(dev, in: box.mine) else {
            Issue.record("branch silinmedi")
            return
        }
        #expect(await box.tip(box.theirs) == tip)
    }

    @Test func izlenmeyenDosyaCheckoutuEngellerse() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.commit(box.mine, "yeni.txt", "dev\n", "yeni dosya")
        try await box.git(box.mine, "switch", "-q", "main")
        try box.write(box.mine, "yeni.txt", "izlenmeyen\n")
        let refs = await GitService.refs(in: box.mine)
        #expect(try await GitService.checkout(.branch(try await box.ref("dev", in: box.mine)), existing: refs, in: box.mine) == .blocked(files: [], untracked: ["yeni.txt"]))
        #expect(box.read(box.mine, "yeni.txt") == "izlenmeyen\n")
        let both = GitService.overwrittenFiles(in: "error: Your local changes to the following files would be overwritten by checkout:\n\ta b.txt\n\tç.txt\nPlease commit your changes or stash them before you switch branches.\nerror: The following untracked working tree files would be overwritten by checkout:\n\tx.txt\nAborting")
        #expect(both.files == ["a b.txt", "ç.txt"] && both.untracked == ["x.txt"])
    }

    // MARK: Karşılaştırma ve metin

    @Test func ikiBranchKarsilastirilir() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.commit(box.mine, "b.txt", "iki\n", "devde")
        try await box.git(box.mine, "switch", "-q", "main")
        try await box.commit(box.mine, "c.txt", "üç\n", "mainde")
        let range = await GitService.range(.compare, branch: "main", other: "dev", from: "refs/heads/main", to: "refs/heads/dev", in: box.mine)
        #expect(range.count == 1 && range.fileCount == 1)
        #expect(await box.subjects(box.mine, range.revision) == ["devde"])
        #expect(await GitService.changes(from: range.base, to: range.to, in: box.mine).map(\.path) == ["b.txt"])
    }

    @Test func depoAnahtariWorktreelerdeAynidir() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        let tree = box.root + "/ikinci"
        try await box.git(box.mine, "worktree", "add", "-q", tree, "main")
        try FileManager.default.createDirectory(atPath: tree + "/alt/klasor", withIntermediateDirectories: true)
        #expect(GitService.workTreeRoot(of: tree + "/alt/klasor") == tree)
        #expect(GitService.workTreeRoot(of: box.root) == nil)
        #expect(GitService.repositoryKey(of: tree + "/alt") == GitService.repositoryKey(of: box.mine))
        #expect(GitService.repositoryKey(of: box.mine) == box.mine + "/.git")
        #expect(GitService.repositoryKey(of: box.theirs) != GitService.repositoryKey(of: box.mine))
    }

    @Test func adreslerdekiKimlikBilgisiSilinir() {
        #expect(GitService.withoutCredentials("fatal: unable to access 'https://kisi:gizli@example.com/x.git/': 403") == "fatal: unable to access 'https://example.com/x.git/': 403")
        #expect(GitService.withoutCredentials("To https://x-access-token:a@b@example.com/x.git") == "To https://example.com/x.git")
        #expect(GitService.withoutCredentials("git@example.com:x/y.git") == "git@example.com:x/y.git")
        #expect(GitService.withoutCredentials("https://example.com/x@y") == "https://example.com/x@y")
        #expect(GitService.explanation(of: "fatal: could not read Username for 'https://example.com': terminal prompts disabled")?.contains("giriş") == true)
        #expect(GitService.explanation(of: "beklenmeyen") == nil)
    }
}
