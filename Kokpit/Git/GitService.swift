import Foundation

struct ChangedFile: Identifiable, Equatable, Sendable {
    var path: String
    /// `git status` kodu: M, A, D, R, ?? …
    var status: String
    /// Yeniden adlandırılan dosyanın önceki yolu.
    var oldPath: String? = nil
    var added: Int?
    var removed: Int?
    var id: String { path }
    var isUntracked: Bool { status == "??" }
}

struct DiffLine: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case header, hunk, added, removed, context }
    var id: Int
    var kind: Kind
    var text: String
}

struct ChangeSet: Equatable, Sendable {
    var isRepository = false
    var branch: String?
    var files: [ChangedFile] = []
}

/// Deponun git işlemleriyle değişen durumu: checkout, commit, pull, push, stash, çakışma çözme… Dosyayı elle düzenlemek bunu değiştirmez.
struct RepoStamp: Equatable, Sendable {
    /// Üzerinde olunan dal ve commit.
    var head = ""
    /// Uzak dala göre durum ve stash sayısı.
    var tracking = ""
    /// Dizin (index) dosyasının tarihi ve boyutu.
    var index = ""

    /// `git status --porcelain=v2 --branch` çıktısının başlık satırlarından.
    init(status: String = "", index: String = "") {
        let lines = status.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("# ") }
        let isHead = { (line: Substring) in line.hasPrefix("# branch.oid ") || line.hasPrefix("# branch.head ") }
        head = lines.filter(isHead).joined(separator: "\n")
        tracking = lines.filter { !isHead($0) }.joined(separator: "\n")
        self.index = index
    }
}

struct GitFailure: Error, Equatable, Sendable {
    var message: String
    /// İleti git'in kendi çıktısıdır; kullanıcıya olduğu gibi değil, kısa bir açıklamayla birlikte gösterilir.
    var isGitOutput = false
    /// İşlem conflict yüzünden yarıda bırakıldı; dosyalar çözülmeyi bekliyor.
    var isConflict = false

    static var conflict: GitFailure { GitFailure(message: GitService.conflictKept, isConflict: true) }

    /// Başarısız komutun bütün çıktısı: conflict bilgisi stdout'a, hata ve indirme özeti stderr'e yazılır.
    static func git(_ output: GitService.Output) -> GitFailure {
        GitFailure(message: [output.stdout, output.stderr].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n"), isGitOutput: true)
    }
}

/// Git'i ayrı süreç olarak çalıştırır. Hiçbir işlem uzaktaki commit'leri ezmek için zorlama (`--force`) kullanmaz.
enum GitService {
    struct Output: Sendable {
        var status: Int32
        var stdout: String
        var stderr: String
        var ok: Bool { status == 0 }
    }

    /// İki borudan okunan veriyi taşır; her alan tek bir kuyruktan yazılır ve ancak ikisi de bitince okunur.
    private final class Collected: @unchecked Sendable {
        var out = Data()
        var err = Data()
    }

    /// Sürecin sonucunu bir kez verir: ya çıktının tamamıyla ya da durdurulmuşsa çıktıyı beklemeden.
    private final class Reply: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Output, Never>?

        init(_ continuation: CheckedContinuation<Output, Never>) { self.continuation = continuation }

        func send(_ output: Output) {
            lock.withLock {
                continuation?.resume(returning: output)
                continuation = nil
            }
        }
    }

    static func run(_ arguments: [String], in directory: String, environment extra: [String: String] = [:]) async -> Output {
        // Kullanıcının dış fark aracı ya da renk ayarı çıktının biçimini değiştirmesin.
        let plain = arguments.first == "diff" ? ["diff", "--no-ext-diff", "--no-color"] + arguments.dropFirst() : arguments
        return await run(tool: "git", plain, in: directory, environment: extra)
    }

    /// Klasörün içinde bulunduğu deponun kökü; klasörün kendisi kökse ya da depo değilse klasör.
    static func root(of directory: String) async -> String {
        let output = await run(["rev-parse", "--show-cdup"], in: directory)
        let up = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard output.ok, !up.isEmpty else { return directory }
        let path = URL(filePath: directory, directoryHint: .isDirectory).appending(path: up).standardizedFileURL.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// Çalışan süreci iptal için tutar; alanlara yalnızca kilit altında dokunulur.
    private final class Handle: @unchecked Sendable {
        let lock = NSLock()
        var process: Process?
        var isCancelled = false
        var wasCancelled: Bool { lock.withLock { isCancelled } }

        func attach(_ process: Process) {
            lock.withLock {
                self.process = process
                if isCancelled { process.terminate() }
            }
        }

        func cancel() {
            lock.withLock {
                isCancelled = true
                process?.terminate()
            }
        }
    }

    /// PATH'teki bir aracı (git, gh, grep…) çalıştırır; kabuk kullanılmaz, argümanlar olduğu gibi geçer.
    /// Görev iptal edilirse süreç sonlandırılır.
    static func run(tool: String, _ arguments: [String], in directory: String, environment extra: [String: String] = [:]) async -> Output {
        let handle = Handle()
        return await withTaskCancellationHandler {
            await launch(tool: tool, arguments, in: directory, environment: extra, handle: handle)
        } onCancel: {
            handle.cancel()
        }
    }

    private static func launch(tool: String, _ arguments: [String], in directory: String, environment extra: [String: String], handle: Handle) async -> Output {
        await withCheckedContinuation { continuation in
            let reply = Reply(continuation)
            // Süreç yalnızca bu kapanışta kurulur; sonlanma bildirimi dışında başka yerden dokunulmaz.
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/env")
            process.arguments = [tool] + arguments
            process.currentDirectoryURL = URL(filePath: directory)
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (environment["PATH"] ?? "")
            environment["GIT_TERMINAL_PROMPT"] = "0"
            environment["GIT_OPTIONAL_LOCKS"] = "0"
            environment["LC_ALL"] = "C"
            // Bu uygulama Anthropic anahtarını kullanmaz; başlattığı araçlara da geçirmez.
            environment["ANTHROPIC_API_KEY"] = nil
            environment.merge(extra) { $1 }
            process.environment = environment
            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            process.standardInput = FileHandle.nullDevice
            let collected = Collected()
            let group = DispatchGroup()
            // `waitUntilExit` arka plan iş parçacığında sonlanmayı kaçırabildiği için bildirim beklenir.
            group.enter()
            process.terminationHandler = { ended in
                group.leave()
                // Git'in başlattığı bir hook git'ten uzun yaşayıp boruları açık tutabilir; durdurulan işlem onu beklemez.
                guard handle.wasCancelled else { return }
                let status = ended.terminationStatus
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 1) { reply.send(Output(status: status, stdout: "", stderr: "")) }
            }
            do {
                try process.run()
            } catch {
                reply.send(Output(status: -1, stdout: "", stderr: error.localizedDescription))
                return
            }
            handle.attach(process)
            // İki boru ayrı kuyruklarda okunur; biri dolarsa süreç takılmasın.
            let outHandle = out.fileHandleForReading, errHandle = err.fileHandleForReading
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                collected.out = outHandle.readDataToEndOfFile()
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                collected.err = errHandle.readDataToEndOfFile()
                group.leave()
            }
            group.notify(queue: .global(qos: .userInitiated)) {
                reply.send(Output(status: process.terminationStatus, stdout: String(decoding: collected.out, as: UTF8.self), stderr: String(decoding: collected.err, as: UTF8.self)))
            }
        }
    }

    // MARK: Okuma

    static func changes(in directory: String) async -> ChangeSet {
        let status = await run(["status", "--porcelain=v1", "-z", "--untracked-files=all"], in: directory)
        guard status.ok else { return ChangeSet() }
        var files = parseStatus(status.stdout)
        let numstat = await run(["diff", "HEAD", "--numstat", "-z"], in: directory)
        if numstat.ok {
            let counts = parseNumstat(numstat.stdout)
            for index in files.indices {
                if let count = counts[files[index].path] { (files[index].added, files[index].removed) = count }
            }
        }
        let branch = await run(["branch", "--show-current"], in: directory)
        let name = branch.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return ChangeSet(isRepository: true, branch: name.isEmpty ? nil : name, files: files)
    }

    /// Dizin (index) dosyasının yeri; klasör depo değilse `nil`.
    private static func indexURL(in directory: String) async -> URL? {
        let located = await run(["rev-parse", "--git-path", "index"], in: directory)
        guard located.ok else { return nil }
        let path = located.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") ? URL(filePath: path) : URL(filePath: directory).appending(path: path)
    }

    /// Deponun o anki damgası; depo değilse boş. Sık sorulduğu için dosyalara bakılmaz: hiçbir dosyaya uymayan yol verilir.
    static func stamp(in directory: String) async -> RepoStamp {
        async let status = run(["status", "--porcelain=v2", "--branch", "--show-stash", "--untracked-files=no", "--", ":(top,literal).kokpit-yok"], in: directory)
        async let index = indexURL(in: directory)
        let output = await status
        guard output.ok, let index = await index else { return RepoStamp() }
        let attributes = try? FileManager.default.attributesOfItem(atPath: index.path(percentEncoded: false))
        let date = (attributes?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate
        return RepoStamp(status: output.stdout, index: date.map { "\($0)|\(attributes?[.size] as? Int ?? 0)" } ?? "")
    }

    /// Commit ya da pull request, ekranda adı yazan daldan başkasına gitmesin. `expected` boşsa dal seçili değildir (detached HEAD).
    static func requireBranch(_ expected: String?, in directory: String) async throws(GitFailure) {
        let output = await run(["branch", "--show-current"], in: directory)
        try check(output)
        let current = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard current != expected ?? "" else { return }
        throw GitFailure(message: String(localized: "Bu arada \(current.isEmpty ? "HEAD" : current) checkout edildi; hiçbir şey yapılmadı. Değişiklikleri gözden geçirip yeniden dene."))
    }

    /// Dosyanın `commit` ile çalışma kopyası arasındaki farkı.
    static func diff(of file: ChangedFile, since commit: String = "HEAD", in directory: String) async -> [DiffLine] {
        if !file.isUntracked {
            // Eski yol da verilir; yoksa git taşınan dosyayı baştan sona yeni sayar. Yol kalıp değil, olduğu gibi okunur.
            let output = await run(["diff", "--find-renames", commit, "--"] + [file.oldPath, file.path].compactMap(\.self),
                                   in: directory, environment: ["GIT_LITERAL_PATHSPECS": "1"])
            if output.ok, !output.stdout.isEmpty { return parseDiff(output.stdout) }
        }
        // İzlenmeyen dosya (ya da henüz commit'i olmayan depo): içeriğin tamamı eklenmiş sayılır.
        let url = URL(filePath: directory).appending(path: file.path)
        guard let handle = try? FileHandle(forReadingFrom: url), let data = try? handle.read(upToCount: 200_000), !data.contains(0) else {
            return [DiffLine(id: 0, kind: .header, text: String(localized: "Bu dosyanın içeriği metin olarak gösterilemiyor."))]
        }
        // Okunan parça çok baytlı bir harfin ortasında bitebilir; o harf atılır, dosya yine gösterilir.
        return textLines(String(decoding: data, as: UTF8.self)).enumerated().map { DiffLine(id: $0.offset, kind: .added, text: $0.element) }
    }

    /// Satırlara böler. Swift "\r\n"yi tek karakter saydığı için `split` Windows satır sonlu dosyaları bölmez.
    static func rows(of text: String) -> [String] {
        text.components(separatedBy: "\n").map { $0.unicodeScalars.last == "\r" ? String($0.unicodeScalars.dropLast()) : $0 }
    }

    static func parseStatus(_ porcelain: String) -> [ChangedFile] {
        var files: [ChangedFile] = []
        var fields = porcelain.split(separator: "\0", omittingEmptySubsequences: true).makeIterator()
        while let field = fields.next() {
            guard field.count > 3 else { continue }
            let code = field.prefix(2)
            let path = String(field.dropFirst(3))
            // Yeniden adlandırmada eski yol ayrı alan olarak gelir.
            let old = code.contains("R") || code.contains("C") ? fields.next().map(String.init) : nil
            files.append(ChangedFile(path: path, status: code == "??" ? "??" : code.trimmingCharacters(in: .whitespaces), oldPath: code.contains("R") ? old : nil))
        }
        return files
    }

    static func parseNumstat(_ text: String) -> [String: (Int?, Int?)] {
        var result: [String: (Int?, Int?)] = [:]
        var fields = text.split(separator: "\0", omittingEmptySubsequences: false).makeIterator()
        while let field = fields.next() {
            let parts = field.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            var path = String(parts[2])
            if path.isEmpty {
                _ = fields.next()
                path = fields.next().map(String.init) ?? ""
            }
            result[path] = (Int(parts[0]), Int(parts[1]))
        }
        return result
    }

    static func parseDiff(_ text: String) -> [DiffLine] {
        var lines: [DiffLine] = []
        var inHunk = false
        var rows = rows(of: text)
        if rows.last?.isEmpty == true { rows.removeLast() }
        for (index, line) in rows.enumerated() {
            // "\\ No newline at end of file" bir içerik satırı değildir.
            if line.hasPrefix("\\") { continue }
            let kind: DiffLine.Kind
            if line.hasPrefix("@@") {
                kind = .hunk
                inHunk = true
            } else if !inHunk {
                kind = .header
            } else if line.hasPrefix("+") {
                kind = .added
            } else if line.hasPrefix("-") {
                kind = .removed
            } else if line.hasPrefix("diff --git") {
                kind = .header
                inHunk = false
            } else {
                kind = .context
            }
            if kind == .header { continue }
            lines.append(DiffLine(id: index, kind: kind, text: kind == .hunk ? line : String(line.dropFirst())))
        }
        return lines
    }

    // MARK: Tur anlık görüntüleri

    private static let sensitiveSnapshotNames = [
        ".env", ".env.*", ".envrc", ".netrc", ".npmrc", ".pypirc", "*.pem", "*.key",
        "*.p12", "*.pfx", "id_rsa*", "id_ed25519*", "credentials.json", "secrets.json"
    ]

    private static func excludesFromSnapshot(_ path: String) -> Bool {
        path.split(separator: "/").contains { component in
            sensitiveSnapshotNames.contains { pattern in
                fnmatch(pattern, component.lowercased(), 0) == 0
            }
        }
    }

    /// Çalışma kopyasının o anki halini (izlenmeyen dosyalar dahil, .gitignore'a uyarak) bir git ağacı olarak yazar ve
    /// kimliğini döner. Geçici bir dizin dosyası kullanır: çalışma kopyasına, gerçek dizine, dallara dokunmaz; yalnızca
    /// deponun nesne deposuna başıboş nesneler ekler (git bunları zamanla kendisi temizler).
    static func snapshot(in directory: String) async -> String? {
        guard let real = await indexURL(in: directory) else { return nil }
        let temporary = FileManager.default.temporaryDirectory.appending(path: "kokpit-index-\(UUID().uuidString)")
        // Gerçek dizinin kopyasıyla başlamak değişmeyen dosyaların yeniden okunmasını önler.
        try? FileManager.default.copyItem(at: real, to: temporary)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let environment = ["GIT_INDEX_FILE": temporary.path(percentEncoded: false)]
        let excluded = sensitiveSnapshotNames.flatMap { pattern in
            [":(top,glob,icase)**/\(pattern)", ":(top,glob,icase)**/\(pattern)/**"]
        }
        // Çalışma dosyasını okumadan kopyalanan dizindeki hassas kayıtları da çıkar.
        guard await run(["rm", "--cached", "-qrf", "--ignore-unmatch", "--"] + excluded,
                        in: directory, environment: environment).ok else { return nil }
        let exclusions = excluded.map { $0.replacingOccurrences(of: ":(top,", with: ":(exclude,top,") }
        guard await run(["add", "-A", "--", ":/"] + exclusions,
                        in: directory, environment: environment).ok else { return nil }
        let tree = await run(["write-tree"], in: directory, environment: environment)
        let id = tree.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return tree.ok && !id.isEmpty ? id : nil
    }

    /// İki anlık görüntü arasında değişen dosyalar.
    static func changes(from: String, to: String, in directory: String) async -> [ChangedFile] {
        let status = await run(["diff", "--no-renames", "--name-status", "-z", from, to], in: directory)
        guard status.ok else { return [] }
        var files = parseNameStatus(status.stdout)
        let numstat = await run(["diff", "--no-renames", "--numstat", "-z", from, to], in: directory)
        if numstat.ok {
            let counts = parseNumstat(numstat.stdout)
            for index in files.indices {
                if let count = counts[files[index].path] { (files[index].added, files[index].removed) = count }
            }
        }
        return files
    }

    static func diff(of path: String, from: String, to: String, in directory: String) async -> [DiffLine] {
        let output = await run(["diff", "--no-renames", from, to, "--", path], in: directory)
        return output.ok ? parseDiff(output.stdout) : []
    }

    /// `git diff --name-status -z` çıktısı: `M\0yol\0A\0yol\0…`; taşınan dosyada `R100\0eski\0yeni\0`.
    static func parseNameStatus(_ text: String) -> [ChangedFile] {
        var files: [ChangedFile] = []
        var fields = text.split(separator: "\0", omittingEmptySubsequences: true).makeIterator()
        while let status = fields.next(), let path = fields.next() {
            if status.hasPrefix("R") || status.hasPrefix("C") {
                guard let new = fields.next() else { break }
                files.append(ChangedFile(path: String(new), status: String(status.prefix(1)), oldPath: status.hasPrefix("R") ? String(path) : nil))
                continue
            }
            files.append(ChangedFile(path: String(path), status: String(status.prefix(1))))
        }
        return files
    }

    /// Çalışma kopyasını `tree` anlık görüntüsüne döndürür: o andan sonra değişen ya da silinen dosyalar eski haline
    /// gelir, sonradan eklenen dosyalar silinir. `current` çağrıdan hemen önce alınmış anlık görüntüdür; yalnızca ikisi
    /// arasında farklı olan dosyalara dokunulur. Gerçek dizin ve dallar değişmez.
    static func restore(to tree: String, from current: String, in directory: String) async throws(GitFailure) {
        let files = await changes(from: tree, to: current, in: directory).filter { !excludesFromSnapshot($0.path) }
        guard !files.isEmpty else { return }
        // Yol depo dışına çıkamaz.
        guard files.allSatisfy({ !$0.path.hasPrefix("/") && !$0.path.split(separator: "/").contains("..") }) else {
            throw GitFailure(message: String(localized: "Beklenmeyen bir dosya yolu var; hiçbir şey değiştirilmedi."))
        }
        let temporary = FileManager.default.temporaryDirectory.appending(path: "kokpit-index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let environment = ["GIT_INDEX_FILE": temporary.path(percentEncoded: false)]
        try await check(run(["read-tree", tree], in: directory, environment: environment))
        let manager = FileManager.default
        let added = files.filter { $0.status == "A" }.map(\.path)
        let addedNames = Set(added.map { $0.lowercased() })
        func type(_ path: String) -> FileAttributeType? {
            (try? manager.attributesOfItem(atPath: directory + "/" + path))?[.type] as? FileAttributeType
        }
        // Anlık görüntüde olmayıp diskte duran dosya bu arada .gitignore'a girmiştir (ör. doldurulmuş bir .env). Şu anki
        // içeriği hiçbir görüntüde yoktur, üzerine yazılırsa geri getirilemez; dokunulmaz. Adının yalnızca büyük/küçük
        // harfi değişen dosya da diskte görünür, o geri yüklenir.
        let restored = files.filter { file in
            if file.status == "A" { return false }
            return file.status != "D" || addedNames.contains(file.path.lowercased()) || type(file.path) == nil
        }.map(\.path)
        // Önce eklenenler silinir: sonra silinseydi aynı yere geri yüklenen dosya da giderdi. Klasör olarak görünen
        // ekleme iç içe bir depodur; içindeki iş görüntüde saklanmadığı için silinmez.
        for path in added {
            guard let kind = type(path), kind != .typeDirectory else { continue }
            try? manager.removeItem(atPath: directory + "/" + path)
        }
        if !restored.isEmpty {
            try await check(run(["checkout-index", "-f", "--"] + restored, in: directory, environment: environment))
        }
    }

    // MARK: Yazma (hepsi kullanıcı onayından sonra çağrılır)

    static func commitAll(message: String, in directory: String) async throws(GitFailure) {
        try await requireNoConflicts(in: directory)
        try await check(run(["add", "-A"], in: directory))
        try await check(run(["commit", "-m", message], in: directory))
    }

    /// Çakışan dosyalar `git add` ile çözülmüş sayılır; içindeki işaretlerle (`<<<<<<<`) commit edilmesin.
    private static func requireNoConflicts(in directory: String) async throws(GitFailure) {
        guard let state = await conflictState(in: directory), !state.files.isEmpty else { return }
        throw GitFailure(message: String(localized: "Conflict'i çözülmemiş \(state.files.count) dosya var. Önce Git alanından çöz."))
    }

    /// Yalnızca verilen dosyaları commit eder; diğer değişiklikler çalışma kopyasında kalır.
    static func commit(message: String, files: [String], in directory: String) async throws(GitFailure) {
        guard !files.isEmpty else { throw GitFailure(message: String(localized: "Commit için dosya seçilmedi.")) }
        try await requireNoConflicts(in: directory)
        // Yeniden adlandırılan dosyanın eski yolu da commit'e girer; yoksa dosya iki adla birden kalır.
        let renamed = await changes(in: directory).files.filter { files.contains($0.path) }.compactMap(\.oldPath)
        // Silinmesi zaten hazırlanmış dosya ne diskte ne dizindedir; `git add` onu bulamayıp hata verir.
        var known: [String] = []
        for path in files {
            if (try? FileManager.default.attributesOfItem(atPath: directory + "/" + path)) != nil {
                known.append(path)
            } else if await !run(["ls-files", "--", path], in: directory).stdout.isEmpty {
                known.append(path)
            }
        }
        if !known.isEmpty { try await check(run(["add", "--"] + known, in: directory)) }
        try await check(run(["commit", "-m", message, "--"] + files + renamed, in: directory))
    }

    /// `<üst klasör>/<proje>-worktrees/<ad>` altında `claude/<ad>` dalıyla yeni worktree açar.
    static func addWorktree(named name: String, repository: String) async throws(GitFailure) -> (path: String, branch: String) {
        let slug = AccountProvisioner.slug(name)
        guard !slug.isEmpty else { throw GitFailure(message: String(localized: "Addan klasör adı üretilemedi.")) }
        let repositoryURL = URL(filePath: repository)
        let path = repositoryURL.deletingLastPathComponent()
            .appending(path: "\(repositoryURL.lastPathComponent)-worktrees").appending(path: slug).path(percentEncoded: false)
        let branch = "claude/\(slug)"
        try await check(run(["worktree", "add", path, "-b", branch], in: repository))
        return (path, branch)
    }

    /// Değişiklik varsa git reddeder; zorlanmaz. Dal silinmez.
    static func removeWorktree(at path: String, repository: String) async throws(GitFailure) {
        try await check(run(["worktree", "remove", path], in: repository))
    }

    /// Çakışma çıkarsa birleştirme geri alınır ve hata döner.
    static func merge(branch: String, into repository: String) async throws(GitFailure) {
        try await requireNoOperation(in: repository)
        let output = await run(["merge", "--no-edit", branch], in: repository)
        guard !output.ok else { return }
        _ = await run(["merge", "--abort"], in: repository)
        throw GitFailure(message: (output.stdout + output.stderr).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func check(_ output: Output) throws(GitFailure) {
        guard output.ok else {
            throw GitFailure(message: (output.stderr.isEmpty ? output.stdout : output.stderr).trimmingCharacters(in: .whitespacesAndNewlines), isGitOutput: true)
        }
    }
}

/// Değişiklikler panelinin durumu; izlenen klasör ya da kapsam değişince yeniden yüklenir.
@MainActor
@Observable
final class ChangesModel {
    private(set) var changeSet = ChangeSet()
    /// Ekrandaki dosyaların ait olduğu kapsam. İstenen kapsam yüklenene kadar öncekidir; başlık, liste ve düğmeler hep buna bakar.
    private(set) var scope = ChangeScope.uncommitted
    /// Kapsamdan bağımsız olarak commit edilmemiş dosyalar.
    private(set) var uncommitted: [ChangedFile] = []
    private(set) var base: BranchBase?
    private(set) var branchCount = 0
    /// Seçili dosyanın farkı; okunana kadar `nil`.
    private(set) var page: DiffPage?
    private(set) var stamps: [String: String] = [:]
    private(set) var isLoading = false
    var errorMessage: String?
    var selectedPath: String? {
        didSet {
            guard selectedPath != oldValue else { return }
            page = nil
            Task { await loadPage() }
        }
    }
    private(set) var directory = ""
    /// Kaç kez okunduğu; alt alta duran farklar her okumadan sonra yenilenir.
    private(set) var loadCount = 0
    /// Ekrandakiler okunmaya başlarken deponun durumu.
    private(set) var stamp: RepoStamp?
    private var requested = ChangeScope.uncommitted
    /// Tur kapsamında karşılaştırılan iki anlık görüntü.
    private var range: (from: String, to: String)?

    var selectedIndex: Int? { changeSet.files.firstIndex { $0.path == selectedPath } }
    var selectedFile: ChangedFile? { selectedIndex.map { changeSet.files[$0] } }

    /// Turda `to` boşsa o anki çalışma kopyasıyla karşılaştırılır. Kapsam okunamazsa commit edilmemişler gösterilir.
    func refresh(directory: String, scope wanted: ChangeScope = .uncommitted) async {
        self.directory = directory
        requested = wanted
        isLoading = true
        // Okuma sürerken yapılan işlem de fark edilsin diye damga en başta alınır.
        let stamp = await GitService.stamp(in: directory)
        async let foundBase = GitService.branchBase(in: directory)
        var loaded = await GitService.changes(in: directory)
        loaded.files = await GitService.countingUntracked(loaded.files, in: directory)
        let uncommitted = loaded.files
        let base = await foundBase
        let branchFiles = if let base { await GitService.changes(since: base.commit, uncommitted: uncommitted, in: directory) } else { [ChangedFile]() }
        var shown = ChangeScope.uncommitted
        var newRange: (from: String, to: String)?
        switch wanted {
        case .uncommitted: break
        case .branch:
            if base != nil {
                shown = .branch
                loaded.files = branchFiles
            }
        case .turn(_, let from, let to):
            if loaded.isRepository, let to = await (to == nil ? GitService.snapshot(in: directory) : to) {
                shown = wanted
                newRange = (from, to)
                loaded.files = await GitService.changes(from: from, to: to, in: directory)
            }
        }
        let stamps = await GitService.stamps(of: loaded.files, in: directory)
        // İptal edilen yenilemenin git süreçleri yarıda kesilir; boş sonucu "depo değil" diye gösterilmez.
        guard directory == self.directory, wanted == requested, !Task.isCancelled else { return }
        if shown != scope { page = nil }
        range = newRange
        scope = shown
        self.uncommitted = uncommitted
        self.base = base
        self.stamps = stamps
        branchCount = branchFiles.count
        changeSet = loaded
        self.stamp = stamp
        loadCount += 1
        isLoading = false
        if !loaded.files.contains(where: { $0.path == selectedPath }) { selectedPath = loaded.files.first?.path }
        await loadPage()
    }

    /// Son okumadan beri depoda git işlemi yapıldı mı (Git alanından, alt çubuktan, terminalden); yapıldıysa ekrandakiler eskidir.
    func isStale() async -> Bool {
        guard !isLoading, let stamp else { return false }
        let directory = directory
        let now = await GitService.stamp(in: directory)
        return !Task.isCancelled && !isLoading && directory == self.directory && stamp == self.stamp && now != stamp
    }

    /// Gizlenen değişmemiş satırlar için dosyanın tamamı.
    func content(of path: String) async -> [String]? {
        await GitService.content(of: path, tree: range?.to, in: directory)
    }

    private func loadPage() async {
        guard let file = selectedFile else { return page = nil }
        let directory = directory, scope = scope
        let loaded = await page(for: file)
        if file.path == selectedPath, directory == self.directory, scope == self.scope { page = loaded }
    }

    /// Seçili olmayan bir dosyanın farkı; genişletilmiş panelde dosyalar alt alta gösterilir.
    func page(for file: ChangedFile) async -> DiffPage {
        let directory = directory
        let lines = if let range {
            await GitService.diff(of: file.path, from: range.from, to: range.to, in: directory)
        } else {
            await GitService.diff(of: file, since: scope == .branch ? base?.commit ?? "HEAD" : "HEAD", in: directory)
        }
        return await Self.page(path: file.path, lines: lines)
    }

    /// Bölümleme ana iş parçacığının dışında yapılır; büyük farkta arayüz takılmasın.
    nonisolated static func page(path: String, lines: [DiffLine]) async -> DiffPage {
        DiffPage(path: path, sections: DiffSection.build(from: lines))
    }
}
