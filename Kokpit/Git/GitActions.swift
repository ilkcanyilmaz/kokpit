import Foundation

/// Git sekmesinden, alt çubuktan ve bildirimlerdeki düğmelerden başlatılan işlemler. Hepsi `run`'dan geçer; sonucu bildirimdir.
extension GitCenter {
    /// Dal başka bir worktree'de açıksa o worktree.
    private func otherWorktree(holding branch: String, in directory: String) async -> GitWorktree? {
        await GitService.worktrees(in: directory).first { !$0.isCurrent && !$0.isPrunable && $0.branch == branch }
    }

    private func heldReport(_ title: String, _ branch: String, _ tree: GitWorktree) -> GitReport {
        GitReport(.info, title, String(localized: "\(branch) branch'i \(tree.name) worktree'sinde açık; aynı branch iki yerde açılamaz."), actions: [
            .init(id: .openWorktree, title: String(localized: "Worktree'yi aç"), isPrimary: true) { [weak self] in self?.openWorktree(tree) },
        ])
    }

    private func showAction(_ title: String, _ range: CommitRange, in directory: String) -> GitReport.Action {
        .init(id: .showCommits, title: title) { [weak self] in self?.show(.commits(range), in: directory) }
    }

    // MARK: Fetch

    /// Bütün remote'lardaki yenilikleri indirir; dallara ve dosyalara dokunmaz.
    func fetch(in directory: String) async {
        await run("Fetch", String(localized: "Fetch ediliyor…"), in: directory, network: true, retry: { [weak self] in Task { await self?.fetch(in: directory) } }) { _ in
            let before = await GitService.refs(in: directory).filter { $0.kind == .remote }
            try await GitService.fetch(in: directory)
            let tips = Dictionary(uniqueKeysWithValues: before.map { ($0.full, $0.tip) })
            let changed = await GitService.refs(in: directory).filter { $0.kind == .remote && tips[$0.full] != $0.tip }
            return GitReport(.success, String(localized: "Fetch tamamlandı"),
                             changed.isEmpty ? String(localized: "Remote'ta yeni bir şey yok.") : String(localized: "\(changed.count) remote branch yenilendi: \(changed.prefix(3).map(\.name).joined(separator: ", "))\(changed.count > 3 ? "…" : "")"))
        }
    }

    // MARK: Pull

    /// Dalı izlediği uzak dalla günceller. Üzerinde olunmayan dal checkout yapılmadan ilerletilir.
    func pull(_ branch: String, strategy: GitService.PullStrategy = .configured, in directory: String) async {
        let isHead = await GitService.currentBranch(in: directory) == branch
        if !isHead, let tree = await otherWorktree(holding: branch, in: directory) {
            present(heldReport(String(localized: "Pull yapılmadı"), branch, tree), in: directory)
            return
        }
        let retry: @MainActor () -> Void = { [weak self] in Task { await self?.pull(branch, strategy: strategy, in: directory) } }
        await run("Pull", String(localized: "Pull ediliyor…"), detail: branch, in: directory, network: true, touchesFiles: isHead, retry: retry) { step in
            guard let source = await GitService.upstream(of: branch, in: directory) else {
                step.canStop = false
                return GitReport(.info, String(localized: "Pull yapılmadı"), String(localized: "\(branch) branch'inin remote'ta karşılığı yok. İlk push onu oluşturur."), actions: [
                    .init(id: .push, title: "Push '\(branch)'…") { self.requestPush(branch, in: directory) },
                ])
            }
            return try await self.update(branch, from: source, strategy: strategy, step: step, in: directory)
        }
    }

    /// Verilen uzak dalı `target` dalına katar ("Pull into …"); verilmezse üzerinde olunan dala. Bildirimdeki düğmeler `target` verir:
    /// kullanıcı bu arada başka bir dala geçmiş olabilir.
    func pull(from ref: GitRef, into target: String? = nil, strategy: GitService.PullStrategy, in directory: String) async {
        let head = await GitService.currentBranch(in: directory)
        guard let branch = target ?? head else { return }
        let retry: @MainActor () -> Void = { [weak self] in Task { await self?.pull(from: ref, into: branch, strategy: strategy, in: directory) } }
        await run("Pull", String(localized: "Pull ediliyor…"), detail: "\(ref.name) → \(branch)", in: directory, network: true, touchesFiles: branch == head, retry: retry) { step in
            guard let source = await GitService.upstream(from: ref, in: directory) else { throw GitFailure(message: String(localized: "Branch'in remote'u bulunamadı.")) }
            return try await self.update(branch, from: source, strategy: strategy, step: step, in: directory)
        }
    }

    /// İndirir ve dala katar. `plan` verilirse dal hâlâ o commit'te olmalıdır.
    private func update(_ branch: String, from source: Upstream, strategy: GitService.PullStrategy, plan: PushPlan? = nil, step: Step, in directory: String) async throws -> GitReport {
        try await GitService.fetch(source, in: directory)
        try Task.checkCancellation()
        // İndirme dakikalar sürebilir; bu arada başka bir dala geçilmiş, commit atılmış ya da Claude çalışmaya başlamış olabilir.
        let isHead = await GitService.currentBranch(in: directory) == branch
        if isHead, isClaudeWorking(directory) { return claudeReport(String(localized: "Pull yapılmadı")) }
        if let plan, await GitService.tip(of: branch, in: directory) != plan.tip { return changedReport(plan, in: directory) }
        // Bundan sonrası dalı değiştirir; yarıda kesilmez.
        step.canStop = false
        let outcome: PullOutcome
        do throws(GitFailure) {
            outcome = isHead ? try await GitService.integrate(source, into: branch, strategy: strategy, in: directory) : try await GitService.advance(branch, to: source, in: directory)
        } catch {
            // Koşul `catch where` ile yazılırsa Xcode 26.6'nın derleyicisi çöküyor.
            guard strategy == .rebase, !error.isGitOutput, !error.isConflict else { throw error }
            return rebaseRefused(error.message, merging: source.name, into: branch) { [weak self] in Task { await self?.pull(from: source.asRef, into: branch, strategy: .merge, in: directory) } }
        }
        switch outcome {
        case .upToDate:
            markArrivals([], in: directory)
            return GitReport(.success, String(localized: "\(branch) zaten güncel"), String(localized: "\(source.name) üzerinde yeni commit yok."))
        case .updated(let range, _):
            await markArrivals(range, in: directory)
            return updatedReport(range, in: directory)
        case .diverged(let ahead, let behind, _):
            let title = String(localized: "\(branch) ve \(source.name) ayrışmış")
            guard isHead else {
                return GitReport(.choice, title, String(localized: "Sende \(ahead), \(source.remote) tarafında \(behind) farklı commit var. Önce checkout yap, sonra pull et."), actions: [
                    .init(id: .checkout, title: "Checkout '\(branch)'", isPrimary: true) { [weak self] in Task { await self?.checkout(branch: branch, in: directory) } },
                ])
            }
            return GitReport(.choice, title, String(localized: "Sende \(ahead), \(source.remote) tarafında \(behind) farklı commit var. Hangi yöntemle pull edilsin?"), actions: [
                .init(id: .rebase, title: "Rebase", isPrimary: true) { [weak self] in Task { await self?.pull(from: source.asRef, into: branch, strategy: .rebase, in: directory) } },
                .init(id: .merge, title: "Merge") { [weak self] in Task { await self?.pull(from: source.asRef, into: branch, strategy: .merge, in: directory) } },
                .init(id: .cancel, title: String(localized: "Vazgeç")) {},
            ])
        }
    }

    private func updatedReport(_ range: CommitRange, in directory: String) -> GitReport {
        GitReport(.success, String(localized: "\(range.branch) güncellendi"), String(localized: "\(range.other) branch'inden \(range.count) commit geldi, \(range.fileCount) dosya değişti."),
                  actions: [showAction(String(localized: "Gelen commit'leri göster"), range, in: directory)])
    }

    private func markArrivals(_ range: CommitRange, in directory: String) async {
        let ids = await GitService.text(["rev-list", "--max-count=2000", range.revision], in: directory).split(separator: "\n").map(String.init)
        markArrivals(Set(ids), in: directory)
    }

    private func rebaseRefused(_ reason: String, merging source: String, into branch: String, merge: @escaping @MainActor () -> Void) -> GitReport {
        GitReport(.info, String(localized: "Rebase yapılmadı"), reason, actions: [.init(id: .merge, title: "Merge '\(source)' into '\(branch)'", run: merge)])
    }

    // MARK: Push

    /// Push penceresini açar; hangi commit'lerin gideceği orada görünür.
    func requestPush(_ branch: String, in directory: String) { pushRequest = PushRequest(directory: directory, branch: branch) }

    func push(_ plan: PushPlan, tags: PushTags?, in directory: String) async {
        let retry: @MainActor () -> Void = { [weak self] in Task { await self?.push(plan, tags: tags, in: directory) } }
        await run("Push", String(localized: "Push ediliyor…"), detail: "\(plan.branch) → \(plan.targetName)", in: directory, network: true, retry: retry,
                  stopped: { await self.stoppedPush(plan, tags: tags, in: directory) }) { step in
            // Dala sonradan eklenen commit zaten gitmez. Ama gösterilen commit amend, rebase ya da reset ile bırakılmışsa o da gönderilmez.
            guard await GitService.contains(plan.tip, in: plan.branch, directory: directory) else { return self.changedReport(plan, in: directory) }
            return try await self.send(plan, tags: tags, step: step, in: directory)
        }
    }

    private func changedReport(_ plan: PushPlan, in directory: String) -> GitReport {
        GitReport(.info, String(localized: "Push yapılmadı"), String(localized: "\(plan.branch) bu arada değişti; hiçbir şey yapılmadı. Push penceresini yeniden açıp gidecek commit'lere bak."), actions: [
            .init(id: .push, title: "Push '\(plan.branch)'…", isPrimary: true) { [weak self] in self?.requestPush(plan.branch, in: directory) },
        ])
    }

    private func send(_ plan: PushPlan, tags: PushTags?, step: Step, in directory: String) async throws -> GitReport {
        let result = try await GitService.push(plan, tags: tags, in: directory)
        step.canStop = false
        if result.branch == .rejected { return await rejectedReport(plan, tags: tags, in: directory) }
        var parts: [String] = []
        if result.branch == .pushed {
            parts.append(plan.total > 0 ? String(localized: "\(plan.branch): \(plan.total) commit \(plan.targetName) branch'ine gitti.") : String(localized: "\(plan.targetName) branch'i oluşturuldu."))
        }
        if !result.tags.isEmpty { parts.append(String(localized: "\(result.tags.count) tag push edildi: \(result.tags.prefix(3).joined(separator: ", "))\(result.tags.count > 3 ? "…" : "")")) }
        if !result.refusedTags.isEmpty { parts.append(String(localized: "Push edilemeyen tag'ler (remote'ta aynı adla başka bir tag var): \(result.refusedTags.joined(separator: ", "))")) }
        if parts.isEmpty { return GitReport(.success, String(localized: "Push edilecek yeni bir şey yok"), String(localized: "\(plan.targetName) zaten güncel.")) }
        let range = CommitRange(kind: .outgoing, branch: plan.branch, other: plan.targetName, from: plan.remoteTip ?? plan.base, to: plan.tip, base: plan.base, count: plan.total, fileCount: plan.files.count)
        return GitReport(result.refusedTags.isEmpty ? .success : .info, String(localized: "Push edildi"), parts.joined(separator: " "),
                         actions: plan.total > 0 && result.branch == .pushed ? [showAction(String(localized: "Commit'leri göster"), range, in: directory)] : [])
    }

    private func rejectedReport(_ plan: PushPlan, tags: PushTags?, in directory: String) async -> GitReport {
        let title = String(localized: "Push reddedildi")
        do {
            try await GitService.fetch(plan.upstream, in: directory)
        } catch {
            return .failure(title, error) { [weak self] in Task { await self?.push(plan, tags: tags, in: directory) } }
        }
        let range = await GitService.range(.incoming, branch: plan.branch, other: plan.targetName, from: plan.tip, to: plan.upstream.ref, in: directory)
        let show = showAction(String(localized: "Gelen \(range.count) commit'i göster"), range, in: directory)
        guard await GitService.currentBranch(in: directory) == plan.branch else {
            return GitReport(.failure, title, String(localized: "\(plan.targetName) üzerinde sende olmayan \(range.count) commit var. Almak için önce \(plan.branch) branch'ine checkout yap. Senin commit'lerin duruyor."), actions: [
                .init(id: .checkout, title: "Checkout '\(plan.branch)'", isPrimary: true) { [weak self] in Task { await self?.checkout(branch: plan.branch, in: directory) } }, show,
            ])
        }
        return GitReport(.failure, title, String(localized: "\(plan.targetName) üzerinde sende olmayan \(range.count) commit var. Önce onları alman gerekiyor; senin \(plan.total) commit'in duruyor."), actions: [
            .init(id: .rebase, title: String(localized: "Rebase edip push et"), isPrimary: true) { [weak self] in Task { await self?.pullAndPush(plan, tags: tags, strategy: .rebase, in: directory) } },
            .init(id: .merge, title: String(localized: "Merge edip push et")) { [weak self] in Task { await self?.pullAndPush(plan, tags: tags, strategy: .merge, in: directory) } },
            show,
        ])
    }

    /// Reddedilen push'tan sonra: uzaktaki commit'leri alır ve aynı commit'leri yeniden gönderir.
    func pullAndPush(_ plan: PushPlan, tags: PushTags?, strategy: GitService.PullStrategy, in directory: String) async {
        let retry: @MainActor () -> Void = { [weak self] in Task { await self?.pullAndPush(plan, tags: tags, strategy: strategy, in: directory) } }
        await run("Pull", String(localized: "Pull ve push ediliyor…"), detail: "\(plan.targetName) ⇄ \(plan.branch)", failure: String(localized: "Pull ve push yapılamadı"), in: directory, network: true, touchesFiles: true, retry: retry) { step in
            // Kullanıcının push penceresinde görmediği bir commit gönderilmesin.
            guard await GitService.tip(of: plan.branch, in: directory) == plan.tip else { return self.changedReport(plan, in: directory) }
            let report = try await self.update(plan.branch, from: plan.upstream, strategy: strategy, plan: plan, step: step, in: directory)
            guard report.style == .success else {
                guard strategy == .rebase, report.action(.merge) != nil else { return report }
                // Rebase yapılamadı; önerilen merge de push'la biter.
                var refused = report
                refused.actions = [.init(id: .merge, title: String(localized: "Merge edip push et")) { Task { await self.pullAndPush(plan, tags: tags, strategy: .merge, in: directory) } }]
                return refused
            }
            let next = try await GitService.pushPlan(for: plan.branch, in: directory)
            var sent = try await self.send(next, tags: tags, step: step, in: directory)
            if sent.style == .success, let show = report.action(.showCommits) {
                sent.message = report.message + " " + sent.message
                sent.actions = [show]
            }
            return sent
        }
    }

    /// Durdurulan push'un commit'leri origin'e ulaşmış olabilir; söylemeden önce sorulur.
    private func stoppedPush(_ plan: PushPlan, tags: PushTags?, in directory: String) async -> GitReport {
        // Gidecek commit yoktu; yalnızca tag'ler gidiyordu ve dala bakmak onlar hakkında bir şey söylemez.
        if tags != nil, plan.remoteTip == plan.tip {
            return GitReport(.info, String(localized: "Push durduruldu"), String(localized: "Tag'lerin gidip gitmediği bilinmiyor. Yeniden push edersen eksik olanlar gider."))
        }
        return switch await GitService.remoteTip(plan.upstream, in: directory) {
        case plan.tip:
            GitReport(.success, String(localized: "Push edildi"), String(localized: "Durdurulmadan önce tamamlanmıştı: \(plan.total) commit \(plan.targetName) branch'inde."))
        case nil:
            GitReport(.info, String(localized: "Push durduruldu"), String(localized: "\(plan.remote) yanıt vermediği için commit'lerin gidip gitmediği bilinmiyor. Fetch yapıp bak."))
        default:
            GitReport(.info, String(localized: "Push durduruldu"), String(localized: "\(plan.targetName) branch'ine hiçbir commit gitmedi."), lifetime: .seconds(6))
        }
    }

    // MARK: Checkout ve branch açma

    /// Yerel dala adıyla geçer; bildirimlerdeki düğmeler kullanır.
    func checkout(branch: String, in directory: String) async {
        guard let ref = await GitService.refs(in: directory).first(where: { $0.kind == .local && $0.name == branch }) else { return }
        await checkout(.branch(ref), in: directory)
    }

    @discardableResult
    func checkout(_ target: CheckoutTarget, in directory: String) async -> Bool {
        if case .branch = target, let tree = await otherWorktree(holding: target.name, in: directory) {
            present(heldReport(String(localized: "Checkout yapılmadı"), target.name, tree), in: directory)
            return false
        }
        var isDone = false
        await run("Checkout", String(localized: "Checkout yapılıyor…"), detail: target.name, in: directory, touchesFiles: true) { _ in
            switch try await GitService.checkout(target, existing: await GitService.refs(in: directory), in: directory) {
            case .done:
                isDone = true
                return await self.arrivedReport(target, in: directory)
            case .blocked(let files, let untracked):
                self.blockedCheckout = BlockedCheckout(directory: directory, target: target, files: files, untracked: untracked)
                return nil
            }
        }
        return isDone
    }

    private func arrivedReport(_ target: CheckoutTarget, in directory: String) async -> GitReport {
        let dirty = await GitService.changes(in: directory).files.count
        let title = if case .new(_, let start) = target { String(localized: "\(target.name), \(start.label) üzerinden açıldı") } else { String(localized: "\(target.name) branch'ine geçildi") }
        return GitReport(.success, title, dirty > 0 ? String(localized: "Commit edilmemiş \(dirty) dosyan seninle geldi.") : "")
    }

    /// Commit edilmemiş değişiklikleri stash'leyip geçer ve orada geri uygular.
    func stashAndCheckout(_ target: CheckoutTarget, in directory: String) async {
        await run("Checkout", String(localized: "Stash'lenip geçiliyor…"), detail: target.name, in: directory, touchesFiles: true) { _ in
            switch try await GitService.stashAndCheckout(target, existing: await GitService.refs(in: directory), in: directory) {
            case .applied:
                return await self.arrivedReport(target, in: directory)
            case .conflict:
                var report = await self.conflictReport("Stash apply", in: directory)
                report.title = String(localized: "\(target.name) branch'ine geçildi, stash conflict çıkardı")
                return report
            case .kept(let error):
                var report = GitReport.failure(String(localized: "\(target.name) branch'ine geçildi, stash uygulanamadı"), error)
                report.message = String(localized: "Değişikliklerin kaybolmadı; stash listesinde duruyor.") + " " + report.message
                return report
            }
        }
    }

    /// Yeni dal; istenirse hemen geçilir.
    func createBranch(_ name: String, from start: GitStart, checksOut: Bool, in directory: String) async -> Bool {
        if checksOut { return await checkout(.new(name: name, start: start), in: directory) }
        return await run("New Branch", String(localized: "Branch açılıyor…"), detail: name, failure: String(localized: "Branch açılamadı"), in: directory) { _ in
            try await GitService.createBranch(name, at: start, existing: await GitService.refs(in: directory), in: directory)
            return GitReport(.success, String(localized: "\(name) branch'i açıldı"), String(localized: "\(start.label) üzerinden açıldı; üzerinde olduğun branch değişmedi."), actions: [
                .init(id: .checkout, title: "Checkout '\(name)'") { Task { await self.checkout(branch: name, in: directory) } },
            ])
        }
    }

    func rename(_ ref: GitRef, to name: String, in directory: String) async -> Bool {
        await run("Rename", String(localized: "Adı değiştiriliyor…"), detail: ref.name, failure: String(localized: "Branch'in adı değişmedi"), in: directory) { _ in
            try await GitService.renameBranch(ref, to: name, existing: await GitService.refs(in: directory), in: directory)
            let remains = ref.upstream.map { String(localized: "Remote'taki branch eski adıyla duruyor: \($0)") } ?? ""
            return GitReport(.success, "\(ref.name) → \(name)", remains)
        }
    }

    // MARK: Merge ve rebase

    /// `target`: bildirimdeki düğmenin söylediği dal. Kullanıcı bu arada ondan ayrıldıysa merge yapılmaz.
    @discardableResult
    func merge(_ ref: GitRef, into target: String? = nil, in directory: String) async -> Bool {
        let head = await GitService.currentBranch(in: directory) ?? "HEAD"
        if let target, target != head {
            present(GitReport(.info, String(localized: "Merge yapılmadı"), String(localized: "Artık \(target) branch'inde değilsin; hiçbir şey değişmedi."), actions: [
                .init(id: .checkout, title: "Checkout '\(target)'", isPrimary: true) { [weak self] in Task { await self?.checkout(branch: target, in: directory) } },
            ]), in: directory)
            return false
        }
        return await run("Merge", String(localized: "Merge ediliyor…"), detail: "\(ref.name) → \(head)", in: directory, touchesFiles: true) { _ in
            switch try await GitService.merge(ref, in: directory) {
            case .upToDate:
                return GitReport(.success, String(localized: "Merge edilecek bir şey yok"), String(localized: "\(head) zaten \(ref.name) branch'indeki her şeyi içeriyor."))
            case .fastForward(let before), .merged(let before):
                let range = await GitService.range(.incoming, branch: head, other: ref.name, from: before, to: ref.full, in: directory)
                return GitReport(.success, String(localized: "\(ref.name), \(head) branch'ine merge edildi"),
                                 String(localized: "\(range.count) commit geldi, \(range.fileCount) dosya değişti. Geri almak için terminalde: git reset --keep \(before.prefix(8))"),
                                 actions: [self.showAction(String(localized: "Gelen commit'leri göster"), range, in: directory)], lifetime: .seconds(10))
            }
        }
    }

    /// Üzerinde olunan dalı verilen dalın ucuna taşır. Yapılamıyorsa nedenini yazar ve merge önerir.
    @discardableResult
    func rebase(onto ref: GitRef, in directory: String) async -> Bool {
        let head = await GitService.currentBranch(in: directory) ?? "HEAD"
        if await rebaseIsRefused(onto: ref, in: directory) { return false }
        return await run("Rebase", String(localized: "Rebase ediliyor…"), detail: "\(head) → \(ref.name)", in: directory, touchesFiles: true) { _ in
            try await self.rebased(head, onto: ref, in: directory)
        }
    }

    private func rebased(_ head: String, onto ref: GitRef, in directory: String) async throws -> GitReport {
        switch try await GitService.rebase(onto: ref, in: directory) {
        case .upToDate:
            GitReport(.success, String(localized: "Rebase edilecek bir şey yok"), String(localized: "\(head) zaten \(ref.name) branch'inin ucunda."))
        case .rebased(let before):
            GitReport(.success, String(localized: "\(head), \(ref.name) üzerine rebase edildi"), String(localized: "Geri almak için terminalde: git reset --keep \(before.prefix(8))"), lifetime: .seconds(10))
        }
    }

    /// Rebase'e engel varsa nedenini bildirir ve `true` döner. `branch` verilmezse üzerinde olunan dala bakılır.
    func rebaseIsRefused(of branch: GitRef? = nil, onto ref: GitRef, in directory: String) async -> Bool {
        guard let blocker = await GitService.rebaseBlocker(of: branch, onto: ref, in: directory) else { return false }
        // Başka bir dalın rebase'i yerine üzerinde olunan dala merge önermek yanlış yöne giderdi.
        let head = await GitService.currentBranch(in: directory) ?? "HEAD"
        let report = branch == nil ? rebaseRefused(blocker, merging: ref.name, into: head) { [weak self] in Task { await self?.merge(ref, into: head, in: directory) } }
            : GitReport(.info, String(localized: "Rebase yapılmadı"), blocker)
        present(report, in: directory)
        return true
    }

    /// Dala geçer ve onu, şu an üzerinde olunan dalın ucuna taşır.
    @discardableResult
    func checkoutAndRebase(_ ref: GitRef, onto base: GitRef, in directory: String) async -> Bool {
        if await rebaseIsRefused(of: ref, onto: base, in: directory) { return false }
        if let tree = await otherWorktree(holding: ref.name, in: directory) {
            present(heldReport(String(localized: "Checkout yapılmadı"), ref.name, tree), in: directory)
            return false
        }
        return await run("Rebase", String(localized: "Checkout ve rebase yapılıyor…"), detail: "\(ref.name) → \(base.name)", in: directory, touchesFiles: true) { _ in
            try await GitService.switchBranch(to: ref, existing: [], in: directory)
            return try await self.rebased(ref.name, onto: base, in: directory)
        }
    }

    // MARK: Silme

    @discardableResult
    func delete(_ ref: GitRef, in directory: String) async -> Bool {
        let failure = String(localized: "\(ref.name) silinemedi")
        if ref.kind == .remote {
            let retry: @MainActor () -> Void = { [weak self] in Task { await self?.delete(ref, in: directory) } }
            return await run("Delete", String(localized: "Remote'tan siliniyor…"), detail: ref.name, failure: failure, in: directory, network: true, retry: retry, stopped: {
                GitReport(.info, String(localized: "Silme durduruldu"), String(localized: "\(ref.name) remote'tan silinmiş olabilir. Fetch yapıp bak."))
            }) { _ in
                switch try await GitService.deleteRemoteBranch(ref, in: directory) {
                case .deleted(let tip):
                    let branch = GitService.localName(ofRemote: ref.name)
                    return GitReport(.success, String(localized: "\(ref.name) remote'tan silindi"), String(localized: "Geri getirmek için terminalde: git push \(ref.name.dropLast(branch.count + 1)) \(tip.prefix(8)):refs/heads/\(branch)"), lifetime: .seconds(10))
                case .alreadyGone:
                    return GitReport(.success, String(localized: "\(ref.name) listeden kaldırıldı"), String(localized: "Branch remote'ta zaten yoktu."))
                }
            }
        }
        return await run("Delete", String(localized: "Siliniyor…"), detail: ref.name, failure: failure, in: directory) { _ in
            let isTag = ref.kind == .tag
            let tip = isTag ? try await GitService.deleteTag(ref, in: directory) : try await GitService.deleteBranch(ref, in: directory)
            return GitReport(.success, String(localized: "\(ref.name) silindi"), isTag ? String(localized: "Yalnızca bu Mac'ten silindi; push edildiyse remote'taki tag duruyor.") : String(localized: "Son commit'i \(tip.prefix(8)). Yalnızca bu Mac'ten silindi."), actions: [
                .init(id: .restore, title: String(localized: "git.undo", defaultValue: "Geri al")) { Task { await self.restore(ref, tip: tip, in: directory) } },
            ], lifetime: .seconds(10))
        }
    }

    private func restore(_ ref: GitRef, tip: String, in directory: String) async {
        await run("Restore", String(localized: "Geri getiriliyor…"), detail: ref.name, failure: String(localized: "\(ref.name) geri getirilemedi"), in: directory) { _ in
            if ref.kind == .tag {
                try await GitService.restoreTag(ref.name, object: tip, in: directory)
            } else {
                try await GitService.restoreBranch(ref.name, tip: tip, upstream: ref.isGone ? nil : ref.upstream, in: directory)
            }
            return GitReport(.success, String(localized: "\(ref.name) geri geldi"))
        }
    }
}
