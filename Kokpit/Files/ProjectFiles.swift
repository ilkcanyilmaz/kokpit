import Foundation

/// Ağaçta bir satır.
struct FileNode: Identifiable, Equatable, Sendable {
    var path: String
    var name: String
    var depth: Int
    var isDirectory: Bool
    var id: String { path }
}

/// Git'in çalışma kopyası hakkında söyledikleri; yollar mutlaktır.
struct FileStatus: Equatable, Sendable {
    enum Mark: Sendable { case added, modified, deleted }

    var marks: [String: Mark] = [:]
    /// İçinde değişen dosya olan klasörler.
    var changedFolders: Set<String> = []
    var ignored: Set<String> = []

    /// Kendisi ya da üst klasörlerinden biri yok sayılıyor mu.
    func isIgnored(_ path: String) -> Bool {
        guard !ignored.isEmpty else { return false }
        var current = path
        while current.count > 1 {
            if ignored.contains(current) { return true }
            guard let slash = current.lastIndex(of: "/") else { return false }
            current = String(current[..<slash])
        }
        return false
    }

    static func read(_ directory: String) async -> FileStatus {
        let output = await GitService.run(["status", "--porcelain=v1", "-z", "--untracked-files=all", "--ignored=matching"], in: directory)
        guard output.ok else { return FileStatus() }
        // Depo kökü, klasörün verildiği biçimden bulunur; git'in yazdığı kök sembolik bağlantıları çözer ve ağaçtaki yollarla eşleşmezdi.
        var prefix = await GitService.run(["rev-parse", "--show-prefix"], in: directory).stdout
        while prefix.hasSuffix("\n") || prefix.hasSuffix("/") { prefix.removeLast() }
        let root = prefix.isEmpty ? directory : directory.hasSuffix("/" + prefix) ? String(directory.dropLast(prefix.count + 1)) : await GitService.root(of: directory)
        return parse(output.stdout, root: root)
    }

    static func parse(_ output: String, root: String) -> FileStatus {
        var status = FileStatus()
        var fields = output.split(separator: "\0", omittingEmptySubsequences: true).makeIterator()
        while let field = fields.next() {
            guard field.count > 3 else { continue }
            let code = String(field.prefix(2))
            var path = root + "/" + field.dropFirst(3)
            if path.hasSuffix("/") { path.removeLast() }
            // Taşınan dosyada eski ad ayrı bir alan olarak gelir.
            if code.contains("R") || code.contains("C") { _ = fields.next() }
            if code == "!!" {
                status.ignored.insert(path)
                continue
            }
            status.marks[path] = code == "??" || code.contains("A") || code.contains("R") ? .added : code.contains("D") ? .deleted : .modified
            var folder = (path as NSString).deletingLastPathComponent
            while folder.count > root.count, status.changedFolders.insert(folder).inserted { folder = (folder as NSString).deletingLastPathComponent }
        }
        return status
    }
}

enum FileTree {
    private static let hidden: Set<String> = [".git", ".DS_Store"]

    /// Klasörün içeriği: önce klasörler, sonra dosyalar, ada göre.
    static func children(of folder: String, depth: Int) -> [FileNode] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.filter { !hidden.contains($0) }.map { name in
            let path = folder == "/" ? "/" + name : folder + "/" + name
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            return FileNode(path: path, name: name, depth: depth, isDirectory: isDirectory.boolValue)
        }
        .sorted { $0.isDirectory != $1.isDirectory ? $0.isDirectory : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Açık klasörlerin içeriğiyle birlikte ekranda görünecek satırlar.
    static func rows(root: String, expanded: Set<String>) -> [FileNode] {
        var rows: [FileNode] = []
        func add(_ folder: String, _ depth: Int) {
            for node in children(of: folder, depth: depth) {
                rows.append(node)
                if node.isDirectory, expanded.contains(node.path) { add(node.path, depth + 1) }
            }
        }
        add(root, 0)
        return rows
    }

    /// Dosyayı görünür kılmak için açılması gereken klasörler.
    static func ancestors(of path: String, in root: String) -> [String] {
        guard path.hasPrefix(root + "/") else { return [] }
        var folders: [String] = []
        var folder = (path as NSString).deletingLastPathComponent
        while folder.count > root.count {
            folders.append(folder)
            folder = (folder as NSString).deletingLastPathComponent
        }
        return folders
    }
}

/// Hızlı açma: dosya listesi, sorgu ve sıralama.
enum FileFinder {
    struct Query: Equatable, Sendable {
        var text: String
        var line: Int?

        /// `rota:42` → "rota", 42. satır.
        init(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if let colon = trimmed.firstIndex(of: ":") {
                text = String(trimmed[..<colon])
                line = Int(trimmed[trimmed.index(after: colon)...].prefix { $0.isNumber }).flatMap { $0 > 0 ? $0 : nil }
            } else {
                text = trimmed
            }
        }
    }

    struct Match: Equatable, Sendable, Identifiable {
        var path: String
        var score: Int
        /// Göreli yolda eşleşen karakterlerin yerleri.
        var hits: [Int]
        var id: String { path }
    }

    private static let limit = 60_000
    private static let skipped: Set<String> = [".git", "node_modules", ".build", "DerivedData", "Pods", ".venv", "build", "dist"]

    /// Klasördeki dosyalar, klasöre göreli. Git deposunda yok sayılanlar gelmez.
    static func files(in directory: String) async -> [String] {
        let output = await GitService.run(["ls-files", "--cached", "--others", "--exclude-standard", "-z"], in: directory)
        if output.ok {
            var seen = Set<Substring>()
            return output.stdout.split(separator: "\0").filter { seen.insert($0).inserted }.prefix(limit).map(String.init)
        }
        return await Task.detached { walk(directory) }.value
    }

    private static func walk(_ directory: String) -> [String] {
        guard let walker = FileManager.default.enumerator(atPath: directory) else { return [] }
        var found: [String] = []
        while let path = walker.nextObject() as? String, found.count < limit {
            let isDirectory = walker.fileAttributes?[.type] as? FileAttributeType == .typeDirectory
            if isDirectory {
                if skipped.contains((path as NSString).lastPathComponent) { walker.skipDescendants() }
            } else if !path.hasSuffix(".DS_Store") {
                found.append(path)
            }
        }
        return found
    }

    /// Türkçe harfler de Latin karşılığıyla eşleşir; uzunluk korunur ki vurgu yerleri kaymasın.
    static func fold(_ text: String) -> [Character] {
        text.map { character in
            switch character {
            case "ı", "İ", "I": return "i"
            default:
                let folded = String(character).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                return folded.count == 1 ? folded.first ?? character : character
            }
        }
    }

    /// Harfler sırayla geçiyorsa eşleşir. Ad başında, sözcük başında ve bitişik eşleşen daha önce gelir.
    static func match(_ query: [Character], _ path: String) -> Match? {
        guard !query.isEmpty else { return Match(path: path, score: 0, hits: []) }
        let characters = Array(path), folded = fold(path)
        guard folded.count == characters.count else { return nil }
        let name = (characters.lastIndex(of: "/") ?? -1) + 1
        /// Verilen yerden başlayarak açgözlü eşleştirir.
        func attempt(from start: Int) -> (score: Int, hits: [Int])? {
            var hits: [Int] = [], score = 0, position = start
            for wanted in query {
                guard let found = folded[position...].firstIndex(of: wanted) else { return nil }
                if let last = hits.last, found == last + 1 { score += 12 }
                if found == name { score += 24 }
                let previous = found > 0 ? characters[found - 1] : "/"
                if "/-_. ".contains(previous) || characters[found].isUppercase && previous.isLowercase { score += 10 }
                score -= min(found - position, 8)
                hits.append(found)
                position = found + 1
                if position > folded.count { return nil }
            }
            return (score, hits)
        }
        var best: (score: Int, hits: [Int])?
        // Önce dosya adında aranır; adda geçmiyorsa bütün yolda.
        for (index, character) in folded.enumerated() where character == query[0] {
            guard let found = attempt(from: index) else { break }
            let bonus = index >= name ? 40 : 0
            if best.map({ found.score + bonus > $0.score }) ?? true { best = (found.score + bonus, found.hits) }
        }
        guard let best else { return nil }
        return Match(path: path, score: best.score - characters.count / 6, hits: best.hits)
    }

    static func rank(_ query: String, in paths: [String], limit: Int = 60) -> [Match] {
        let wanted = fold(query.filter { $0 != " " })
        return Array(paths.compactMap { match(wanted, $0) }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.path < $1.path }.prefix(limit))
    }
}

/// Projede metin arama (`git grep`); depo olmayan klasörde de çalışır.
enum ProjectSearch {
    struct Options: Equatable, Sendable {
        var matchesCase = false
        var isRegex = false
    }

    struct Hit: Equatable, Sendable, Identifiable {
        /// 1'den başlar.
        var line: Int
        var text: String
        var id: Int { line }
    }

    struct FileHits: Equatable, Sendable, Identifiable {
        var path: String
        var hits: [Hit]
        var id: String { path }
    }

    struct Result: Equatable, Sendable {
        var files: [FileHits] = []
        var isCut = false
        var error: String?
        var count: Int { files.reduce(0) { $0 + $1.hits.count } }
    }

    static let limit = 2_000

    static func run(_ query: String, options: Options, in directory: String) async -> Result {
        guard !query.isEmpty else { return Result() }
        var arguments = ["grep", "-n", "-I", "-z", "--no-color", "--max-count=200", options.isRegex ? "-E" : "-F"]
        if !options.matchesCase { arguments.append("-i") }
        let tail = ["-e", query, "--", "."]
        var output = await GitService.run(arguments + ["--untracked"] + tail, in: directory)
        // 128: depo değil. Bilinen bağımlılık klasörleri dışarıda bırakılır.
        if output.status == 128, output.stderr.contains("not a git repository") || output.stderr.contains("outside") {
            output = await GitService.run(arguments + ["--no-index"] + tail + [":!node_modules", ":!.build", ":!Pods"], in: directory)
        }
        // 1: sonuç yok.
        guard output.status == 0 || output.status == 1 else {
            return Result(error: options.isRegex ? String(localized: "Düzenli ifade geçersiz.") : String(localized: "Aranamadı."))
        }
        return parse(output.stdout)
    }

    /// `yol NUL satır NUL metin LF` biçimi.
    static func parse(_ output: String) -> Result {
        var result = Result()
        var count = 0
        for record in output.replacingOccurrences(of: "\r\n", with: "\n", options: .literal).split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = record.split(separator: "\0", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, let line = Int(parts[1]) else { continue }
            if count == limit {
                result.isCut = true
                break
            }
            count += 1
            let hit = Hit(line: line, text: String(parts[2].prefix(400)))
            if result.files.last?.path == String(parts[0]) {
                result.files[result.files.count - 1].hits.append(hit)
            } else {
                result.files.append(FileHits(path: String(parts[0]), hits: [hit]))
            }
        }
        return result
    }
}

/// Dosya içinde arama; sonuçlar UTF-16 aralıklarıdır.
enum TextSearch {
    static let limit = 20_000

    /// Geçersiz düzenli ifadede `nil`.
    static func ranges(of query: String, in text: String, options: ProjectSearch.Options) -> [NSRange]? {
        guard !query.isEmpty else { return [] }
        guard let expression = expression(query, options) else { return nil }
        var found: [NSRange] = []
        expression.enumerateMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) { match, _, stop in
            if let match, match.range.length > 0 { found.append(match.range) }
            if found.count >= limit { stop.pointee = true }
        }
        return found
    }

    static func expression(_ query: String, _ options: ProjectSearch.Options) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: options.isRegex ? query : NSRegularExpression.escapedPattern(for: query),
                                 options: options.matchesCase ? [.anchorsMatchLines] : [.anchorsMatchLines, .caseInsensitive])
    }

    /// Bir eşleşmenin yerine yazılacak metin; düzenli ifadede `$1` gibi gruplar açılır.
    static func replacement(for range: NSRange, in text: String, query: String, with template: String, options: ProjectSearch.Options) -> String {
        guard options.isRegex, let expression = expression(query, options),
              let match = expression.firstMatch(in: text, options: [.withTransparentBounds, .withoutAnchoringBounds], range: range), match.range == range else { return template }
        return expression.replacementString(for: match, in: text, offset: 0, template: template)
    }
}
