import Foundation

/// Değişiklikler panelinin gösterdiği aralık.
enum ChangeScope: Equatable, Sendable {
    /// Son commit'e göre çalışma kopyası.
    case uncommitted
    /// Dalın karşılaştırma noktasından bu yana: commit edilenler ve edilmeyenler birlikte.
    case branch
    /// Bir istemden sonrakiler; `to` boşsa şu ana kadar.
    case turn(id: Int, from: String, to: String?)
}

/// Dalın tamamı gösterilirken karşılaştırılan nokta.
struct BranchBase: Equatable, Sendable {
    /// "main" ya da ana daldayken "origin/main".
    var name: String
    var commit: String
    /// Ana dalın kendisindeyken ayrılma noktası yoktur; uzak depoya henüz gönderilmeyenler gösterilir.
    var isUnpushed: Bool
}

extension ChangedFile {
    enum Change: Equatable, Sendable {
        case modified, added, deleted, renamed, conflicted

        var title: String {
            switch self {
            case .modified: String(localized: "Değişti")
            case .added: String(localized: "Yeni")
            case .deleted: String(localized: "Silindi")
            case .renamed: String(localized: "Taşındı")
            case .conflicted: String(localized: "Çakıştı")
            }
        }
    }

    /// `git status` kodunun anlamı. İki harfli kodda ilki hazırlanan, ikincisi çalışma kopyasındaki durumdur.
    var change: Change {
        if status.contains("U") || status == "AA" || status == "DD" { return .conflicted }
        if status.contains("D") { return .deleted }
        if status.contains("R") { return .renamed }
        if status == "??" || status.contains("A") || status.contains("C") { return .added }
        return .modified
    }

    var name: String { path.split(separator: "/").last.map(String.init) ?? path }
    var folder: String { path.split(separator: "/").dropLast().joined(separator: "/") }
}

extension GitService {
    private static func line(_ arguments: [String], in directory: String) async -> String? {
        let output = await run(arguments, in: directory)
        let text = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return output.ok && !text.isEmpty ? text : nil
    }

    /// Dalın ana daldan ayrıldığı commit; ana daldayken uzak depoya gönderilmiş son commit. Ana dal ya da uzak depo yoksa `nil`.
    static func branchBase(in directory: String) async -> BranchBase? {
        let current = await line(["branch", "--show-current"], in: directory)
        var main: String?
        if let head = await line(["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"], in: directory), head.hasPrefix("origin/") {
            main = String(head.dropFirst("origin/".count))
        } else {
            for name in ["main", "master"] where main == nil {
                for ref in ["refs/heads/\(name)", "refs/remotes/origin/\(name)"] where main == nil {
                    if await line(["rev-parse", "--verify", "--quiet", ref], in: directory) != nil { main = name }
                }
            }
        }
        guard let main else { return nil }

        if current == main {
            var upstream = await line(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}"], in: directory)
            if upstream == nil, await line(["rev-parse", "--verify", "--quiet", "refs/remotes/origin/\(main)"], in: directory) != nil {
                upstream = "origin/\(main)"
            }
            guard let upstream, let commit = await line(["merge-base", "HEAD", upstream], in: directory) else { return nil }
            return BranchBase(name: upstream, commit: commit, isUnpushed: true)
        }

        // Yerel ana dal eski kalmış ya da uzaktakinden ileride olabilir; dala en yakın ayrılma noktası doğru olandır.
        let local = await line(["merge-base", "HEAD", "refs/heads/\(main)"], in: directory)
        let remote = await line(["merge-base", "HEAD", "refs/remotes/origin/\(main)"], in: directory)
        guard var commit = local ?? remote else { return nil }
        if let remote, remote != commit, await run(["merge-base", "--is-ancestor", commit, remote], in: directory).ok { commit = remote }
        return BranchBase(name: main, commit: commit, isUnpushed: false)
    }

    /// `commit`'ten çalışma kopyasına kadar değişen dosyalar. Git'in izlemediği yeni dosyalar `uncommitted`'tan eklenir.
    static func changes(since commit: String, uncommitted: [ChangedFile], in directory: String) async -> [ChangedFile] {
        let status = await run(["diff", "--find-renames", "--name-status", "-z", commit], in: directory)
        guard status.ok else { return [] }
        var files = parseNameStatus(status.stdout)
        let numstat = await run(["diff", "--find-renames", "--numstat", "-z", commit], in: directory)
        if numstat.ok {
            let counts = parseNumstat(numstat.stdout)
            for index in files.indices {
                if let count = counts[files[index].path] { (files[index].added, files[index].removed) = count }
            }
        }
        let known = Set(files.map(\.path))
        files += uncommitted.filter { $0.isUntracked && !known.contains($0.path) }
        return files.sorted { $0.path < $1.path }
    }

    /// Git izlemediği dosyanın satırlarını saymaz; küçük metin dosyaları burada sayılır.
    static func countingUntracked(_ files: [ChangedFile], in directory: String) async -> [ChangedFile] {
        var files = files
        for index in files.indices.filter({ files[$0].isUntracked }).prefix(200) {
            guard let lines = textLines(of: files[index].path, in: directory, limit: 200_000) else { continue }
            files[index].added = lines.count
            files[index].removed = 0
        }
        return files
    }

    /// Dosyanın satırları; ikili, okunamayan ya da `limit` bayttan büyük dosyada `nil`.
    static func textLines(of path: String, in directory: String, limit: Int) -> [String]? {
        let url = URL(filePath: directory).appending(path: path)
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
              values.fileSize ?? 0 <= limit, let data = try? Data(contentsOf: url), !data.contains(0) else { return nil }
        return textLines(String(decoding: data, as: UTF8.self))
    }

    static func textLines(_ text: String) -> [String] {
        var lines = rows(of: text)
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    /// Farkın yeni tarafındaki dosyanın tamamı; gizlenen değişmemiş satırları açmak için. `tree` boşsa çalışma kopyası okunur.
    static func content(of path: String, tree: String?, in directory: String) async -> [String]? {
        guard let tree else { return textLines(of: path, in: directory, limit: 4_000_000) }
        let output = await run(["show", "\(tree):\(path)"], in: directory)
        return output.ok ? textLines(output.stdout) : nil
    }

    /// Dosyanın diskteki halini ayırt eden kısa damga; "incelendi" işareti dosya sonradan değişince düşsün diye.
    static func stamps(of files: [ChangedFile], in directory: String) async -> [String: String] {
        var result: [String: String] = [:]
        for file in files {
            let attributes = try? FileManager.default.attributesOfItem(atPath: directory + "/" + file.path)
            let date = (attributes?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate
            result[file.path] = date.map { "\($0)|\(attributes?[.size] as? Int ?? 0)" } ?? "yok"
        }
        return result
    }
}

/// İncelendi işaretleri. Yalnızca bellekte tutulur; panel kapanıp açılınca kaybolmaz, uygulama kapanınca sıfırlanır.
@MainActor
@Observable
final class ReviewMarks {
    static let shared = ReviewMarks()
    private var marks: [String: String] = [:]

    func contains(_ key: String, stamp: String) -> Bool { marks[key] == stamp }
    func set(_ key: String, stamp: String?) { marks[key] = stamp }
}
