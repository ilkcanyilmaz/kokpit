import SwiftUI

extension GitService {
    /// Çalışma kopyasının üzerinde olduğu yer: dal adı, dal yoksa (detached HEAD) kısa commit kimliği. Git deposu değilse `nil`.
    static func headLabel(in directory: String) async -> HeadLabel? {
        let branch = await run(["symbolic-ref", "--short", "-q", "HEAD"], in: directory)
        let name = branch.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if branch.ok, !name.isEmpty { return HeadLabel(name: name, isDetached: false) }
        let commit = await run(["rev-parse", "--short", "HEAD"], in: directory)
        let id = commit.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return commit.ok && !id.isEmpty ? HeadLabel(name: id, isDetached: true) : nil
    }
}

struct HeadLabel: Equatable, Sendable {
    var name: String
    /// Dal üzerinde değil; `name` kısa commit kimliğidir.
    var isDetached: Bool
}

/// Etkin klasörün dalını izler. Araç çubuğu öğesi içerik yokken kurulmadığı için durum burada, görünümün dışında tutulur.
@MainActor @Observable
final class BranchWatcher {
    private(set) var head: HeadLabel?
    private(set) var branches: [GitRef] = []
    private(set) var isSwitching = false
    /// Commit edilmemiş dosya sayısı.
    private(set) var dirty = 0
    /// Dal, uzak dala göre durum ya da dosya sayısı değişince artar; Git alanı buna bakarak yenilenir.
    private(set) var revision = 0
    /// Süren çekme ya da gönderme.
    private(set) var activity: String?
    var failure: (title: String, message: String)?

    /// Uzak dala göre gönderilmemiş ve alınmamış commit sayıları.
    var ahead: Int { Self.count("↑", in: track) }
    var behind: Int { Self.count("↓", in: track) }
    private var track: String { branches.first(where: \.isHead)?.track ?? "" }

    /// `↑2 ↓4` → 2 ya da 4; yoksa 0.
    static func count(_ mark: Character, in track: String) -> Int {
        track.split(separator: " ").first { $0.first == mark }.flatMap { Int($0.dropFirst()) } ?? 0
    }

    /// Klasör değişene (görev iptal edilene) kadar iki saniyede bir yeniden okur.
    func watch(_ directory: String) async {
        head = nil
        branches = []
        dirty = 0
        var turn = 0
        while !Task.isCancelled {
            // Dosya durumu büyük depolarda pahalıdır; dal bilgisinden seyrek okunur.
            await reload(directory, countsFiles: turn % 3 == 0)
            turn += 1
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func reload(_ directory: String, countsFiles: Bool = true) async {
        let label = await GitService.headLabel(in: directory)
        let refs = label == nil ? [] : await GitService.refs(in: directory).filter { $0.kind == .local }
        let files = label != nil && countsFiles ? await GitService.changes(in: directory).files.count : nil
        guard !Task.isCancelled else { return }
        let isNew = head != label || branches != refs || files.map { $0 != dirty } ?? false
        if head != label { head = label }
        if branches != refs { branches = refs }
        if let files, dirty != files { dirty = files }
        if isNew { revision += 1 }
    }

    /// Alt çubuktaki çekme ve gönderme. Çakışma çıkarsa `true` döner; Git alanı açılıp oradan çözülür.
    func sync(_ action: HistoryModel.RemoteAction, in directory: String) async -> Bool {
        guard activity == nil else { return false }
        defer { activity = nil }
        var hasConflict = false
        do {
            switch action {
            case .fetch:
                activity = String(localized: "Uzak depo okunuyor…")
                try await GitService.fetch(in: directory)
            case .pull(let strategy):
                activity = String(localized: "Çekiliyor…")
                try await GitService.pull(strategy, in: directory)
            case .push:
                activity = String(localized: "Gönderiliyor…")
                try await GitService.push(in: directory)
            }
        } catch {
            hasConflict = await GitService.conflictState(in: directory) != nil
            if !hasConflict {
                let title = switch action {
                case .fetch: String(localized: "Uzak depo okunamadı")
                case .pull: String(localized: "Çekilemedi")
                case .push: String(localized: "Gönderilemedi")
                }
                failure = (title, error.message)
            }
        }
        await reload(directory)
        revision += 1
        return hasConflict
    }

    func switchTo(_ ref: GitRef, in directory: String) async {
        guard !isSwitching else { return }
        isSwitching = true
        defer { isSwitching = false }
        let trees = await GitService.worktrees(in: directory)
        if let tree = trees.first(where: { !$0.isCurrent && $0.branch == ref.name }) {
            failure = (String(localized: "Dala geçilemedi"), String(localized: "\(ref.name) dalı \(tree.name) çalışma kopyasında açık; aynı dal iki yerde açılamaz."))
            return
        }
        do throws(GitFailure) {
            try await GitService.switchBranch(to: ref, existing: branches, in: directory)
        } catch {
            failure = (String(localized: "Dala geçilemedi"), error.message)
        }
        await reload(directory)
    }
}

/// Araç çubuğunda proje adının yanındaki dal göstergesi. Tıklanınca yerel dalları listeler ve seçilene geçer.
struct BranchIndicator: View {
    let watcher: BranchWatcher
    let head: HeadLabel
    let directory: String
    /// Claude çalışırken dal değiştirilmez.
    let isWorking: Bool
    let showHistory: () -> Void

    var body: some View {
        Menu {
            Section(isWorking ? "Claude çalışırken dal değiştirilemez" : "Yerel dallar") {
                ForEach(watcher.branches) { ref in
                    Toggle(ref.name, isOn: Binding { ref.isHead } set: { _ in
                        if !ref.isHead { Task { await watcher.switchTo(ref, in: directory) } }
                    })
                    .disabled(isWorking || watcher.isSwitching)
                }
            }
            Divider()
            Button("Git geçmişini göster", systemImage: "arrow.triangle.pull", action: showHistory)
            Button("Dal adını kopyala", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(head.name, forType: .string)
            }
        } label: {
            HStack(spacing: 5) {
                Group { if head.isDetached { Image(systemName: "number") } else { Glyph("branch", 15) } }.foregroundStyle(Surface.accent)
                Text(head.name).foregroundStyle(.primary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220).fixedSize()
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .frame(height: 27)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .tip(head.isDetached ? String(localized: "Dal üzerinde değil: \(head.name)") : String(localized: "Dal: \(head.name)"), String(localized: "Yerel dalları listeler ve seçtiğine geçer."))
        .accessibilityLabel(head.isDetached ? "Dal yok, commit \(head.name)" : "Geçerli dal \(head.name)")
    }
}
