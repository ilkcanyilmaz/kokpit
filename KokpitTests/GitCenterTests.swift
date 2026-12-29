import Foundation
import Testing
@testable import Kokpit

@MainActor
@Suite("Git işlem merkezi")
struct GitCenterTests {
    private func report(_ center: GitCenter) throws -> GitReport { try #require(center.toasts.last?.report) }

    /// Bildirimdeki düğme bir işlem başlatır; işlem bitip repo boşalana kadar beklenir.
    private func press(_ id: GitReport.Action.ID, _ center: GitCenter, in directory: String) async throws {
        let toast = try #require(center.toasts.last), action = try #require(toast.report.action(id)), before = center.revision(in: directory)
        center.perform(action, of: toast)
        for _ in 0..<400 where center.revision(in: directory) == before || center.isBusy(in: directory) { try await Task.sleep(for: .milliseconds(25)) }
        #expect(center.revision(in: directory) > before)
    }

    // MARK: Pull

    @Test func pullGelenCommitleriBildirirVeGosterir() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.git(box.mine, "switch", "-q", "main")
        try await box.theyPush("b.txt", "iki\n", "birinci")
        try await box.theyPush("c.txt", "üç\n", "ikinci")
        let center = GitCenter(), model = HistoryModel(center: center)
        await model.load(directory: box.mine)

        await center.pull("dev", in: box.mine)
        let done = try report(center)
        #expect(done.style == .success && done.title == "dev güncellendi" && done.lifetime != nil)
        #expect(done.message.contains("2 commit") && done.message.contains("2 dosya"))
        #expect(await box.head(box.mine) == "main", "checkout yapılmadan güncellenir")
        let dev = await box.tip(box.mine, "dev")
        #expect(center.arrivals(in: box.mine).count == 2 && center.arrivals(in: box.mine).contains(dev))

        let toast = try #require(center.toasts.last)
        center.perform(try #require(done.action(.showCommits)), of: toast)
        #expect(center.toasts.isEmpty)
        // Başka bir repo'nun görünümü bu yolu almaz; doğru görünüm bir kez alır.
        #expect(center.takeRoute(for: box.theirs) == nil)
        guard case .commits(let range) = center.takeRoute(for: box.mine) else {
            Issue.record("commit'ler gösterilmedi")
            return
        }
        #expect(center.takeRoute(for: box.mine) == nil)
        await model.show(range)
        await model.reload()
        #expect(model.commits.map(\.subject) == ["ikinci", "birinci"])
        #expect(model.rangeFiles.map(\.path) == ["b.txt", "c.txt"] && !model.showsWorkingCopy)

        await center.pull("dev", in: box.mine)
        #expect(try report(center).title == "dev zaten güncel")
        #expect(center.arrivals(in: box.mine).isEmpty)
    }

    @Test func ayrismisPullSorarVeSecileniYapar() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.theyPush("b.txt", "iki\n", "onlarin isi")
        try await box.commit(box.mine, "c.txt", "üç\n", "benim isim")
        let center = GitCenter(), before = await box.tip(box.mine)
        await center.pull("dev", in: box.mine)
        let question = try report(center)
        #expect(question.style == .choice && question.lifetime == nil)
        #expect(question.actions.map(\.id) == [.rebase, .merge, .cancel])
        #expect(await box.tip(box.mine) == before)
        try await press(.rebase, center, in: box.mine)
        #expect(await box.subjects(box.mine) == ["benim isim", "onlarin isi", "ilk"])
        #expect(try report(center).title == "dev güncellendi" && center.toasts.count == 1)
    }

    /// Bildirim dururken başka bir dala geçildiyse düğme o dala dokunmaz.
    @Test func eskiBildirimdekiDugmeBaskaBrancheUygulanmaz() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.theyPush("b.txt", "iki\n", "onlarin isi")
        try await box.commit(box.mine, "c.txt", "üç\n", "benim isim")
        let center = GitCenter(), dev = await box.tip(box.mine)
        for strategy in [GitReport.Action.ID.rebase, .merge] {
            try await box.git(box.mine, "switch", "-q", "dev")
            await center.pull("dev", in: box.mine)
            try await box.git(box.mine, "switch", "-q", "main")
            try await press(strategy, center, in: box.mine)
            #expect(await box.subjects(box.mine) == ["ilk"], "main'e dokunulmaz")
            #expect(await box.tip(box.mine, "dev") == dev)
            #expect(try report(center).actions.map(\.id) == [.checkout])
        }
        // Rebase yapılamayınca önerilen merge de yalnızca o dala yapılır.
        try await box.git(box.mine, "switch", "-q", "dev")
        try box.write(box.mine, "a.txt", "yarım\n")
        #expect(await center.rebaseIsRefused(onto: try await box.ref("origin/dev", in: box.mine), in: box.mine))
        let refused = try #require(center.toasts.last)
        try await box.git(box.mine, "switch", "-q", "main")
        center.perform(try #require(refused.report.action(.merge)), of: refused)
        for _ in 0..<200 where center.toasts.last?.report.title != "Merge yapılmadı" { try await Task.sleep(for: .milliseconds(25)) }
        #expect(try report(center).title == "Merge yapılmadı")
        #expect(await box.subjects(box.mine) == ["ilk"])
    }

    /// İndirme sürerken terminalde başka bir dala geçildi: gelenler istenen dala işlenir, geçilen dala değil.
    @Test func indirmeSurerkenDegisenBranchKarismaz() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.theyPush("b.txt", "iki\n", "onlarin isi")
        try await box.duringFetch("git switch -q main")
        let center = GitCenter()
        await center.pull("dev", in: box.mine)
        #expect(await box.head(box.mine) == "main")
        #expect(await box.subjects(box.mine) == ["ilk"])
        #expect(await box.subjects(box.mine, "dev") == ["onlarin isi", "ilk"])
        #expect(try report(center).title == "dev güncellendi")
    }

    @Test func indirmeSurerkenClaudeBaslarsaDosyalaraDokunulmaz() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.theyPush("b.txt", "iki\n", "onlarin isi")
        let center = GitCenter()
        var asked = 0
        center.isClaudeWorking = { _ in
            asked += 1
            return asked > 1
        }
        await center.pull("dev", in: box.mine)
        #expect(try report(center).style == .info && report(center).message.contains("Claude"))
        #expect(await box.subjects(box.mine) == ["ilk"])
    }

    @Test func izlemeyenBranchPullEdilmezVePushOnerilir() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.git(box.mine, "switch", "-q", "--no-track", "-c", "yeni")
        let center = GitCenter()
        await center.pull("yeni", in: box.mine)
        #expect(try report(center).style == .info)
        let toast = try #require(center.toasts.last)
        center.perform(try #require(toast.report.action(.push)), of: toast)
        #expect(center.pushRequest == PushRequest(directory: box.mine, branch: "yeni"))
    }

    // MARK: Conflict

    @Test func conflictBildirimiCozulenKadarDurur() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.theyPush("a.txt", "onlarin\n", "onlarin isi")
        try await box.commit(box.mine, "a.txt", "benim\n", "benim isim")
        let center = GitCenter(), model = HistoryModel(center: center)
        await model.load(directory: box.mine)
        await center.pull("dev", strategy: .merge, in: box.mine)
        let stuck = try report(center)
        #expect(stuck.title == "Pull yarıda kaldı" && stuck.isConflict && stuck.lifetime == nil && stuck.message.hasPrefix("1 dosyada"))

        // Sonradan gelen başarılı bildirimler onu ekrandan itmez.
        for number in 1...4 { center.present(GitReport(.success, "sonuç \(number)"), in: box.mine) }
        #expect(center.toasts.count == GitCenter.visibleLimit && center.hasConflictToast(in: box.mine))

        center.show(.abort, in: box.mine)
        #expect(center.takeRoute(for: box.mine) == .abort)
        await model.reload()
        #expect(model.conflict?.files == ["a.txt"] && center.hasConflictToast(in: box.mine))
        // Claude conflict'i çözerken bildirimdeki Abort onun işini silmez.
        center.isClaudeWorking = { _ in true }
        await model.abortConflict()
        #expect(try report(center).title == "Abort edilemedi" && model.conflict?.files == ["a.txt"])
        center.isClaudeWorking = { _ in false }
        await model.abortConflict()
        #expect(model.conflict == nil && !center.hasConflictToast(in: box.mine))
        #expect(await box.subjects(box.mine) == ["benim isim", "ilk"])
    }

    // MARK: Push

    @Test func pushSonucuVeReddedilenPushunDevami() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.commit(box.mine, "c.txt", "üç\n", "benim isim")
        let center = GitCenter()
        await center.push(try await GitService.pushPlan(for: "dev", in: box.mine), tags: nil, in: box.mine)
        #expect(try report(center).title == "Push edildi" && report(center).message.contains("1 commit"))
        guard let toast = center.toasts.last, let show = toast.report.action(.showCommits) else {
            Issue.record("gidenler gösterilemiyor")
            return
        }
        center.perform(show, of: toast)
        guard case .commits(let sent) = center.takeRoute(for: box.mine) else {
            Issue.record("gidenler gösterilmedi")
            return
        }
        #expect(await box.subjects(box.mine, sent.revision) == ["benim isim"])

        try await box.git(box.theirs, "pull", "-q")
        try await box.theyPush("b.txt", "iki\n", "onlarin isi")
        try await box.commit(box.mine, "d.txt", "dört\n", "gecikmiş")
        await center.push(try await GitService.pushPlan(for: "dev", in: box.mine), tags: nil, in: box.mine)
        let refused = try report(center)
        #expect(refused.style == .failure && refused.title == "Push reddedildi")
        #expect(refused.actions.map(\.id) == [.rebase, .merge, .showCommits])
        #expect(await box.subjects(box.origin, "dev") == ["onlarin isi", "benim isim", "ilk"])
        try await press(.rebase, center, in: box.mine)
        #expect(await box.subjects(box.origin, "dev") == ["gecikmiş", "onlarin isi", "benim isim", "ilk"])
        #expect(try report(center).title == "Push edildi")
    }

    /// Commit edilmemiş dosya varken rebase yapılmaz; önerilen merge, istenen push'u da bitirir.
    @Test func rebaseYapilamayincaMergePushuBitirir() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.theyPush("b.txt", "iki\n", "onlarin isi")
        try await box.commit(box.mine, "c.txt", "üç\n", "benim isim")
        try box.write(box.mine, "a.txt", "yarım\n")
        let center = GitCenter()
        await center.push(try await GitService.pushPlan(for: "dev", in: box.mine), tags: nil, in: box.mine)
        try await press(.rebase, center, in: box.mine)
        let refused = try report(center)
        #expect(refused.style == .info && refused.title == "Rebase yapılmadı" && refused.actions.map(\.title) == ["Merge edip push et"])
        #expect(await box.subjects(box.origin, "dev") == ["onlarin isi", "ilk"])
        try await press(.merge, center, in: box.mine)
        #expect(try report(center).title == "Push edildi")
        #expect(await box.subjects(box.origin, "dev").first == "Merge remote-tracking branch 'origin/dev' into dev")
        #expect(box.read(box.mine, "a.txt") == "yarım\n")
    }

    @Test func pencereDisindaAtilanCommitDevamdaGonderilmez() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.theyPush("b.txt", "iki\n", "onlarin isi")
        try await box.commit(box.mine, "c.txt", "üç\n", "görülen")
        let center = GitCenter(), plan = try await GitService.pushPlan(for: "dev", in: box.mine)
        try await box.commit(box.mine, "d.txt", "dört\n", "görülmeyen")
        let before = await box.tip(box.mine)
        await center.pullAndPush(plan, tags: nil, strategy: .rebase, in: box.mine)
        #expect(try report(center).title == "Push yapılmadı" && report(center).action(.push) != nil)
        #expect(await box.tip(box.mine) == before)
        #expect(await box.subjects(box.origin, "dev") == ["onlarin isi", "ilk"])

        // Commit indirme sürerken atılırsa da.
        let seen = try await GitService.pushPlan(for: "dev", in: box.mine)
        try await box.duringFetch("git commit -q --allow-empty -m gec")
        await center.pullAndPush(seen, tags: nil, strategy: .merge, in: box.mine)
        #expect(try report(center).title == "Push yapılmadı")
        #expect(await box.subjects(box.mine) == ["gec", "görülmeyen", "görülen", "ilk"])
        #expect(await box.subjects(box.origin, "dev") == ["onlarin isi", "ilk"])
    }

    /// Push başarısız olduktan sonra amend edilen commit, eski bildirimdeki "Yeniden dene" ile gönderilmez.
    @Test func birakilanCommitYenidenDenemedeGonderilmez() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.commit(box.mine, "gizli.txt", "parola\n", "yanlışlıkla")
        let center = GitCenter(), plan = try await GitService.pushPlan(for: "dev", in: box.mine)
        try await box.git(box.mine, "remote", "set-url", "origin", box.root + "/yok.git")
        await center.push(plan, tags: nil, in: box.mine)
        #expect(try report(center).title == "Push yapılamadı")
        try await box.git(box.mine, "remote", "set-url", "origin", box.origin)
        try await box.git(box.mine, "rm", "-q", "gizli.txt")
        try await box.git(box.mine, "commit", "-q", "--amend", "--allow-empty", "-m", "temiz")
        try await press(.retry, center, in: box.mine)
        #expect(try report(center).title == "Push yapılmadı")
        #expect(await box.subjects(box.origin, "dev") == ["ilk"])
        let toast = try #require(center.toasts.last)
        center.perform(try #require(toast.report.action(.push)), of: toast)
        #expect(center.pushRequest?.branch == "dev")
    }

    @Test func ulasilamayanRemoteHatayiVeCiktiyiYazar() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.git(box.mine, "remote", "set-url", "origin", box.root + "/yok.git")
        let center = GitCenter()
        await center.pull("dev", in: box.mine)
        let failed = try report(center)
        #expect(failed.style == .failure && failed.title == "Pull yapılamadı" && failed.lifetime == nil)
        #expect(!failed.message.isEmpty && failed.output?.isEmpty == false)
        #expect(failed.actions.map(\.id) == [.retry, .copy])
        try await box.git(box.mine, "remote", "set-url", "origin", box.origin)
        try await press(.retry, center, in: box.mine)
        #expect(try report(center).title == "dev zaten güncel")
    }

    @Test func hataCiktisindakiKimlikBilgisiGorunmez() throws {
        let error = GitFailure.git(.init(status: 128, stdout: "", stderr: "fatal: unable to access 'https://kisi:gizli@example.com/a.git/': Could not resolve host: example.com"))
        let report = GitReport.failure("Pull yapılamadı", error)
        #expect(report.output?.contains("gizli") == false && report.output?.contains("example.com") == true)
    }

    // MARK: Kilit, Claude ve durdurma

    @Test func birRepodaAyniAndaTekIslemCalisir() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        let tree = box.root + "/kopya"
        try await box.git(box.mine, "worktree", "add", "-q", "-b", "kopya", tree)
        let center = GitCenter()
        let first = Task { await center.run("A", "A…", in: box.mine) { _ in
            try await Task.sleep(for: .milliseconds(900))
            return GitReport(.success, "bitti")
        } }
        while !center.isBusy(in: box.mine) { await Task.yield() }
        #expect(center.isBusy(in: tree) && !center.isBusy(in: box.theirs))
        #expect(center.toasts.isEmpty, "kısa süren işlemin kartı hemen açılmaz")
        #expect(await !center.run("B", "B…", in: tree) { _ in GitReport(.success, "olmamalı") })
        #expect(center.toasts.map(\.report.title) == ["B yapılmadı"])
        #expect(await center.run("C", "C…", in: box.theirs) { _ in nil })

        // Repo meşgulken basılan düğmenin bildirimi kapanmaz; seçenek kaybolmaz.
        var pressed = 0
        center.present(GitReport(.choice, "seç", actions: [.init(id: .rebase, title: "Rebase") { pressed += 1 }]), in: tree)
        let question = try #require(center.toasts.last)
        center.perform(try #require(question.report.action(.rebase)), of: question)
        #expect(pressed == 0 && center.toasts.map(\.report.title) == ["B yapılmadı", "seç", "Rebase yapılmadı"])
        for toast in center.toasts where toast.id != question.id { center.dismiss(toast.id) }
        try await Task.sleep(for: .milliseconds(650))
        #expect(center.toasts.map(\.report.style) == [.choice, .running])
        center.dismiss(question.id)
        #expect(await first.value)
        #expect(center.toasts.map(\.report.title) == ["bitti"] && !center.isBusy(in: tree))
    }

    @Test func claudeCalisirkenDosyalarDegismez() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        let center = GitCenter()
        center.isClaudeWorking = { $0 == box.mine }
        try await box.git(box.mine, "switch", "-q", "main")
        #expect(await !center.checkout(.branch(try await box.ref("dev", in: box.mine)), in: box.mine))
        #expect(try report(center).style == .info)
        #expect(await box.head(box.mine) == "main")
        // Üzerinde olunmayan dalı güncellemek dosyalara dokunmaz.
        try await box.theyPush("b.txt", "iki\n", "onlarin isi")
        await center.pull("dev", in: box.mine)
        #expect(try report(center).title == "dev güncellendi")
    }

    @Test func surenAgIslemiDurdurulur() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        let center = GitCenter()
        let running = Task { await center.run("Pull", "Pull ediliyor…", in: box.mine, network: true) { _ in
            try await Task.sleep(for: .seconds(30))
            return nil
        } }
        while center.toasts.isEmpty { await Task.yield() }
        let card = try #require(center.toasts.first)
        #expect(card.canStop)
        center.dismiss(card.id)
        #expect(center.toasts.count == 1, "süren işlemin kartı kapatılmaz")
        center.stop(card.id)
        #expect(await !running.value)
        #expect(try report(center).title == "Pull durduruldu")

        // Geri dönüşü olmayan bölümde durdurulamaz.
        let locked = Task { await center.run("Pull", "Pull ediliyor…", in: box.mine, network: true) { step in
            step.canStop = false
            try await Task.sleep(for: .milliseconds(200))
            return GitReport(.success, "tamam")
        } }
        while center.toasts.last?.report.style != .running || center.toasts.last?.canStop == true { await Task.yield() }
        center.stop(try #require(center.toasts.last).id)
        #expect(await locked.value)
        #expect(try report(center).title == "tamam")
    }

    /// Uzun süren pre-push hook'u git öldükten sonra da sürer; Durdur onu beklemez. Yalnızca tag giderken sonuç bilinmez.
    @Test func durdurulanPushHookuBeklemez() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try box.hook("pre-push", "touch basladi\nsleep 12", in: box.mine)
        try await box.git(box.mine, "tag", "-a", "v1", "-m", "bir")
        let center = GitCenter(), plan = try await GitService.pushPlan(for: "dev", in: box.mine)
        let running = Task { await center.push(plan, tags: .branch, in: box.mine) }
        for _ in 0..<400 where box.read(box.mine, "basladi") == nil { try await Task.sleep(for: .milliseconds(25)) }
        #expect(box.read(box.mine, "basladi") != nil)
        let clock = ContinuousClock(), start = clock.now
        center.stop(try #require(center.toasts.last).id)
        await running.value
        #expect(clock.now - start < .seconds(6))
        #expect(try report(center).title == "Push durduruldu" && report(center).message.contains("Tag"))
        #expect(!center.isBusy(in: box.mine))
        #expect(await GitService.refs(in: box.origin).contains { $0.kind == .tag } == false)
    }

    // MARK: Checkout, silme

    /// Geçildikten sonra stash uygulanamazsa bildirim "geçilemedi" demez, değişikliklerin yerini söyler.
    @Test func uygulanamayanStashinYeriSoylenir() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        // Hook yeni dalda bir dosyayı stage'ler; stage'lenmiş dosya varken stash uygulanmaz.
        try box.hook("post-checkout", "echo x > hook.txt; git add hook.txt", in: box.mine)
        try box.write(box.mine, "a.txt", "yarım\n")
        let center = GitCenter()
        await center.stashAndCheckout(.branch(try await box.ref("main", in: box.mine)), in: box.mine)
        #expect(await box.head(box.mine) == "main")
        #expect(try report(center).title == "main branch'ine geçildi, stash uygulanamadı" && report(center).message.contains("stash listesinde"))
        #expect(await GitService.stashes(in: box.mine).map(\.title) == ["Kokpit checkout: main"])
    }

    @Test func engellenenCheckoutPencereAcarVeStashleGecer() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.commit(box.mine, "a.txt", "bir\nde\nde\nde\nson\n", "dev'de")
        try await box.git(box.mine, "switch", "-q", "main")
        try box.write(box.mine, "a.txt", "benim\n")
        let center = GitCenter(), dev = try await box.ref("dev", in: box.mine)
        #expect(await !center.checkout(.branch(dev), in: box.mine))
        let blocked = try #require(center.blockedCheckout)
        #expect(blocked.files == ["a.txt"] && blocked.untracked.isEmpty && blocked.target == .branch(dev) && center.toasts.isEmpty)
        await center.stashAndCheckout(blocked.target, in: box.mine)
        #expect(await box.head(box.mine) == "dev")
        #expect(try report(center).isConflict, "aynı satırlar iki yerde de değişti")
        #expect(await GitService.stashes(in: box.mine).count == 1, "stash silinmez")
    }

    @Test func silinenBranchBildirimdenGeriGelir() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.commit(box.mine, "c.txt", "üç\n", "yalnızca burada")
        try await box.git(box.mine, "switch", "-q", "main")
        let center = GitCenter(), dev = try await box.ref("dev", in: box.mine)
        #expect(await center.delete(dev, in: box.mine))
        #expect(await GitService.refs(in: box.mine).contains { $0.full == dev.full } == false)
        #expect(try report(center).message.contains(dev.tip.prefix(8)))
        try await press(.restore, center, in: box.mine)
        let restored = try await box.ref("dev", in: box.mine)
        #expect(restored.tip == dev.tip && restored.upstream == "origin/dev")
    }

    @Test func yeniBranchVeKarsilastirma() async throws {
        let box = try await GitSandbox()
        defer { box.remove() }
        try await box.commit(box.mine, "c.txt", "üç\n", "dev'de")
        let center = GitCenter(), model = HistoryModel(center: center)
        await model.load(directory: box.mine)
        let main = try #require(model.refs.first { $0.name == "main" })
        await model.compare(main)
        await model.reload()
        #expect(model.scope.range?.kind == .compare && model.commits.isEmpty)
        await model.swapComparison()
        await model.reload()
        #expect(model.commits.map(\.subject) == ["dev'de"] && model.rangeFiles.map(\.path) == ["c.txt"])
        #expect(model.isOnHead(try #require(model.commits.first)))

        await model.createBranch("yeni", from: GitStart(main), checksOut: false)
        #expect(await box.head(box.mine) == "dev" && model.scope.range != nil)
        await model.createBranch("yeni-2", from: GitStart(main), checksOut: true)
        #expect(await box.head(box.mine) == "yeni-2" && model.scope == .head)
        await model.rename(try #require(model.refs.first { $0.name == "yeni" }), to: "eski")
        #expect(model.refs.contains { $0.name == "eski" } && !model.refs.contains { $0.name == "yeni" })
    }

    // MARK: Dosya ağacı

    @Test func dosyalarKlasorlereAyrilir() {
        let files = ["src/map/cache/a.swift", "src/map/cache/b.swift", "README.md", "src/z.swift"].map { ChangedFile(path: $0, status: "M") }
        let tree = FileTreeNode.build(files)
        #expect(tree.map(\.name) == ["src", "README.md"])
        #expect(tree[0].count == 3 && tree[0].children.map(\.name) == ["map/cache", "z.swift"])
        let rows = FileTreeNode.rows(tree, closed: ["src/map/cache"])
        #expect(rows.map(\.node.name) == ["src", "map/cache", "z.swift", "README.md"] && rows.map(\.depth) == [0, 1, 1, 0])
        #expect(FileTreeNode.rows(tree, closed: []).count == 6)
    }
}
