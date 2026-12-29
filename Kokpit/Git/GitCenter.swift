import AppKit
import Observation

/// Bir git işleminin sonucu: sağ alttaki bildirimde yazanlar.
struct GitReport {
    enum Style: Equatable, Sendable {
        case running, success
        /// Yapılmadı ama ortada bir hata yok: nedeni ve varsa başka yolu yazar.
        case info
        /// Kullanıcının seçmesi ya da çözmesi gereken bir şey var.
        case choice
        case failure
    }

    struct Action: Identifiable {
        enum ID: String, Sendable {
            case showCommits, showConflicts, abort, rebase, merge, checkout, push, restore, openWorktree, retry, copy, cancel

            /// Basılınca repoda hemen bir işlem başlatır; ötekiler yalnızca bir şey gösterir ya da sorar.
            var startsOperation: Bool {
                switch self {
                case .rebase, .merge, .checkout, .restore, .retry: true
                case .showCommits, .showConflicts, .abort, .push, .openWorktree, .copy, .cancel: false
                }
            }
        }

        let id: ID
        let title: String
        var isPrimary = false
        let run: @MainActor () -> Void
    }

    var style: Style
    var title: String
    var message: String
    /// Git'in kendi metni; açıklamanın altında ayrı bir kutuda gösterilir.
    var output: String?
    var actions: [Action]
    /// Kendiliğinden kapanma süresi; `nil`: kullanıcı kapatana kadar durur.
    var lifetime: Duration?
    /// Conflict çözülünce ya da işlem abort edilince kendiliğinden kalkar.
    var isConflict: Bool

    init(_ style: Style, _ title: String, _ message: String = "", output: String? = nil, actions: [Action] = [], lifetime: Duration? = nil, isConflict: Bool = false) {
        self.style = style
        self.title = title
        self.message = message
        self.output = output
        self.actions = actions
        self.lifetime = lifetime ?? (style == .success ? .seconds(6) : nil)
        self.isConflict = isConflict
    }

    func action(_ id: Action.ID) -> Action? { actions.first { $0.id == id } }

    /// Hatanın kısa açıklaması; git'in uzun metni ayrı durur. Adreslerdeki kimlik bilgisi silinir.
    static func failure(_ title: String, _ error: GitFailure, retry: (@MainActor () -> Void)? = nil) -> GitReport {
        let text = GitService.withoutCredentials(error.message)
        var report: GitReport
        if error.isGitOutput {
            report = GitReport(.failure, title, GitService.explanation(of: text) ?? String(localized: "Git işlemi tamamlayamadı."), output: text.isEmpty ? nil : text)
            if let retry { report.actions.append(.init(id: .retry, title: String(localized: "Yeniden dene"), isPrimary: true, run: retry)) }
        } else {
            // Kokpit'in kendi açıklamasının ilk satırından sonrası git'in çıktısıdır.
            let parts = text.split(separator: "\n", maxSplits: 1).map(String.init)
            report = GitReport(.failure, title, parts.first ?? "", output: parts.count > 1 ? parts[1] : nil)
        }
        if let output = report.output {
            report.actions.append(.init(id: .copy, title: String(localized: "Ayrıntıyı kopyala")) { GitCenter.copy(output) })
        }
        return report
    }
}

/// Ekrandaki bildirim. Süren işlemin kartı bitince aynı kartta sonuca döner.
struct GitToast: Identifiable {
    let id: UUID
    /// İşlemin yapıldığı çalışma kopyası.
    var directory: String
    var report: GitReport
    var canStop = false
    /// Birkaç repoda birden yapılan işlem; sonucu tek bir repoya ait değildir.
    var coversSeveral = false

    /// Bildirim başka bir repodansa yanında yazar.
    var repositoryName: String? { coversSeveral ? nil : URL(filePath: directory).lastPathComponent }
}

/// Bildirimdeki bir düğmenin Git alanında açtığı yer.
struct GitRoute: Equatable, Sendable {
    enum Destination: Equatable, Sendable { case commits(CommitRange), conflicts, abort }

    var id = UUID()
    var directory: String
    var destination: Destination
}

struct PushRequest: Identifiable, Equatable, Sendable {
    var directory: String
    var branch: String
    var id: String { "\(directory)|\(branch)" }
}

/// Commit edilmemiş dosyaların engellediği checkout; pencere stash'leyip geçmeyi önerir.
struct BlockedCheckout: Identifiable, Equatable, Sendable {
    let id = UUID()
    var directory: String
    var target: CheckoutTarget
    var files: [String]
    var untracked: [String]
}

/// Bütün git işlemlerinin geçtiği yer. Git sekmesi, alt çubuk ve çoklu repo görünümü bunu kullanır: bir repoda aynı anda tek
/// işlem çalışır (repo'nun worktree'leri birlikte sayılır) ve her sonuç sağ altta bildirim olur.
@MainActor
@Observable
final class GitCenter {
    static let shared = GitCenter()
    static let visibleLimit = 3

    /// Çalışan işlemin elindeki kart. Geri dönüşü olmayan bölüme girince `canStop` kapatılır.
    @MainActor
    final class Step {
        fileprivate weak var center: GitCenter?
        fileprivate let id: UUID
        fileprivate(set) var isStopped = false
        var canStop: Bool { didSet { center?.setCanStop(canStop, for: id) } }

        fileprivate init(id: UUID, canStop: Bool, center: GitCenter) {
            self.id = id
            self.canStop = canStop
            self.center = center
        }
    }

    struct Activity: Equatable {
        let id: UUID
        /// "Push ediliyor…"
        let title: String
    }

    private(set) var toasts: [GitToast] = []
    private var activities: [String: Activity] = [:]
    /// Repoda biten her işlemde artar; açık görünümler buna bakarak yenilenir.
    private var revisions: [String: Int] = [:]
    /// Son pull ile gelen commit'ler; listede "yeni" diye işaretlenir.
    private var arrivals: [String: Set<GitCommit.ID>] = [:]
    private(set) var route: GitRoute?
    var pushRequest: PushRequest?
    var blockedCheckout: BlockedCheckout?

    @ObservationIgnored private var steps: [UUID: (step: Step, task: Task<GitReport?, any Error>)] = [:]
    @ObservationIgnored private var keys: [String: (repository: String, root: String)] = [:]
    /// Claude bu çalışma kopyasında çalışıyor mu. Uygulama açılırken bağlanır.
    @ObservationIgnored var isClaudeWorking: @MainActor (String) -> Bool = { _ in false }
    /// Worktree'yi yeni bir sekmede açar. Uygulama açılırken bağlanır.
    @ObservationIgnored var openWorktree: @MainActor (GitWorktree) -> Void = { _ in }

    // MARK: Okuma

    private func located(_ directory: String) -> (repository: String, root: String) {
        if let known = keys[directory] { return known }
        let repository = GitService.repositoryKey(of: directory)
        // Henüz repo olmayan klasör sonradan `git init` görebilir; yalnızca repolar hatırlanır.
        guard let root = GitService.workTreeRoot(of: directory) else { return (repository, directory) }
        keys[directory] = (repository, root)
        return (repository, root)
    }

    private func key(_ directory: String) -> String { located(directory).repository }

    func activity(in directory: String) -> Activity? { activities[key(directory)] }
    func isBusy(in directory: String) -> Bool { activity(in: directory) != nil }
    func revision(in directory: String) -> Int { revisions[key(directory), default: 0] }
    func arrivals(in directory: String) -> Set<GitCommit.ID> { arrivals[key(directory), default: []] }
    func isSameRepository(_ a: String, _ b: String) -> Bool { key(a) == key(b) }
    /// Aynı repo'nun aynı worktree'si; biri ötekinin alt klasörü olabilir.
    func isSameWorkTree(_ a: String, _ b: String) -> Bool { located(a).root == located(b).root }

    // MARK: Çalıştırma

    /// Repoda bir işlem çalıştırır ve sonucunu bildirir. Repoda başka bir işlem sürüyorsa yapmaz ve bunu söyler.
    /// - `operation`: hata ve conflict başlığında geçen ad ("Pull" → "Pull yapılamadı", "Pull yarıda kaldı").
    /// - `network`: ağ işlemi; kartı hemen görünür ve durdurulabilir.
    /// - `touchesFiles`: çalışma kopyasını değiştirir; Claude o klasörde çalışırken başlatılmaz.
    /// - `others`: birkaç repoda birden yapılan işlemin öteki repoları; hepsi birlikte kilitlenir.
    /// - `stopped`: durdurulan işlemin gerçekte nerede kaldığına bakıp söyler.
    /// İşlem hatasız bittiyse `true` döner. Pencere kapansa da işlem sürer.
    @discardableResult
    func run(_ operation: String, _ title: String, detail: String = "", failure: String? = nil, in directory: String, alsoIn others: [String] = [],
             network: Bool = false, touchesFiles: Bool = false,
             retry: (@MainActor () -> Void)? = nil, stopped: (@MainActor () async -> GitReport)? = nil,
             _ work: @escaping @MainActor (Step) async throws -> GitReport?) async -> Bool {
        let keys = Set(([directory] + others).map(key))
        guard keys.allSatisfy({ activities[$0] == nil }) else {
            present(busyReport(failure ?? String(localized: "\(operation) yapılmadı")), in: directory)
            return false
        }
        if touchesFiles, ([directory] + others).contains(where: isClaudeWorking) {
            present(claudeReport(failure ?? String(localized: "\(operation) yapılmadı")), in: directory)
            return false
        }
        let id = UUID()
        let step = Step(id: id, canStop: network, center: self)
        let task = Task { try await work(step) }
        for key in keys { activities[key] = Activity(id: id, title: title) }
        steps[id] = (step, task)
        let card = GitToast(id: id, directory: located(directory).root, report: GitReport(.running, title, detail), canStop: network, coversSeveral: keys.count > 1)
        if network { insert(card) }
        // Kısa işlemin kartı bir an görünüp kaybolmasın diye beklenir.
        let delayed = network ? nil : Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { self?.insert(card) }
        }

        var report: GitReport?
        var succeeded = false
        do {
            report = try await task.value
            succeeded = true
        } catch {
            let problem = error as? GitFailure ?? GitFailure(message: error.localizedDescription)
            report = problem.isConflict
                ? await conflictReport(operation, in: directory)
                : .failure(failure ?? String(localized: "\(operation) yapılamadı"), problem, retry: retry)
        }
        delayed?.cancel()
        if step.isStopped {
            succeeded = false
            report = await stopped?() ?? GitReport(.info, String(localized: "\(operation) durduruldu"), String(localized: "Dosyalarına ve branch'lerine dokunulmadı."), lifetime: .seconds(6))
        }
        steps[id] = nil
        for key in keys {
            activities[key] = nil
            revisions[key, default: 0] += 1
        }
        finish(id, report, in: directory, coversSeveral: keys.count > 1)
        return succeeded
    }

    private func busyReport(_ title: String) -> GitReport { GitReport(.info, title, String(localized: "Repoda başka bir git işlemi sürüyor. Biraz sonra yeniden dene."), lifetime: .seconds(6)) }

    func claudeReport(_ title: String) -> GitReport { GitReport(.info, title, String(localized: "Claude bu klasörde çalışıyor; dosyaları değiştiren işlemler tur bitince açılır.")) }

    func stop(_ id: GitToast.ID) {
        guard let (step, task) = steps[id], step.canStop, !step.isStopped else { return }
        step.isStopped = true
        step.canStop = false
        task.cancel()
    }

    private func setCanStop(_ canStop: Bool, for id: UUID) {
        if let index = toasts.firstIndex(where: { $0.id == id }) { toasts[index].canStop = canStop }
    }

    // MARK: Bildirimler

    func present(_ report: GitReport, in directory: String) { insert(GitToast(id: UUID(), directory: located(directory).root, report: report)) }

    func dismiss(_ id: GitToast.ID) { toasts.removeAll { $0.id == id && $0.report.style != .running } }

    /// Düğmeye basılınca bildirim kapanır; kopyalama dışında. Repo o an meşgulse bildirim durur, düğmeye sonra yeniden basılabilir.
    func perform(_ action: GitReport.Action, of toast: GitToast) {
        if action.id.startsOperation, isBusy(in: toast.directory) {
            present(busyReport(String(localized: "\(action.title) yapılmadı")), in: toast.directory)
            return
        }
        if action.id != .copy { dismiss(toast.id) }
        action.run()
    }

    private func insert(_ toast: GitToast) {
        toasts.append(toast)
        while toasts.count > Self.visibleLimit {
            // Yer açmak için önce kendiliğinden kapanacak olan, sonra en eski sonuç kalkar. Süren işlemin kartı kalkmaz.
            let older = toasts.dropLast()
            guard let index = older.firstIndex(where: { $0.report.lifetime != nil })
                ?? older.firstIndex(where: { $0.report.style != .running && !$0.report.isConflict })
                ?? older.firstIndex(where: { $0.report.style != .running }) else { return }
            toasts.remove(at: index)
        }
    }

    private func finish(_ id: UUID, _ report: GitReport?, in directory: String, coversSeveral: Bool) {
        let index = toasts.firstIndex { $0.id == id }
        guard let report else {
            if let index { toasts.remove(at: index) }
            return
        }
        let toast = GitToast(id: id, directory: located(directory).root, report: report, coversSeveral: coversSeveral)
        if let index { toasts[index] = toast } else { insert(toast) }
    }

    func hasConflictToast(in directory: String) -> Bool { toasts.contains { $0.report.isConflict && isSameWorkTree($0.directory, directory) } }

    /// Conflict'i kalmayan çalışma kopyasının "yarıda kaldı" bildirimini kaldırır.
    func conflictEnded(in directory: String) {
        guard hasConflictToast(in: directory) else { return }
        toasts.removeAll { $0.report.isConflict && isSameWorkTree($0.directory, directory) }
    }

    func conflictReport(_ operation: String, in directory: String) async -> GitReport {
        let count = await GitService.conflictState(in: directory)?.files.count ?? 0
        return GitReport(.choice, String(localized: "\(operation) yarıda kaldı"), String(localized: "\(count) dosyada conflict var. Dosyaların kaybolmadı: Git alanından çöz ya da abort edip önceki hale dön."), actions: [
            .init(id: .showConflicts, title: String(localized: "Conflict'leri göster"), isPrimary: true) { [weak self] in self?.show(.conflicts, in: directory) },
            .init(id: .abort, title: String(localized: "Abort…")) { [weak self] in self?.show(.abort, in: directory) },
        ], isConflict: true)
    }

    // MARK: Git alanında gösterme

    func show(_ destination: GitRoute.Destination, in directory: String) { route = GitRoute(directory: directory, destination: destination) }

    /// Görünüm yolu açtıysa alır; aynı yol ikinci kez açılmaz.
    func takeRoute(for directory: String) -> GitRoute.Destination? {
        guard let route else { return nil }
        // Commit'ler repo'nun her worktree'sinden görünür; conflict yalnızca kendi worktree'sinde çözülür.
        let isHere = if case .commits = route.destination { isSameRepository(route.directory, directory) } else { isSameWorkTree(route.directory, directory) }
        guard isHere else { return nil }
        self.route = nil
        return route.destination
    }

    func markArrivals(_ ids: Set<GitCommit.ID>, in directory: String) { arrivals[key(directory)] = ids }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
