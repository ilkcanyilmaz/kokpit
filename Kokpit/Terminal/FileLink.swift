import AppKit

/// Terminal çıktısındaki bir dosya yolu: `src/a.swift:42`, `./a.swift:42:7`, `~/x.txt`, `file:///…`.
struct FileLink: Equatable, Sendable {
    var path: String
    var line: Int?

    /// Yolu çözer; yalnızca gerçekten var olan bir dosyaysa döner. Göreli yol sekmenin klasörüne göre çözülür.
    static func resolve(_ link: String, directory: String, home: String = NSHomeDirectory(),
                        exists: (String) -> Bool = { path in
                            var isDirectory: ObjCBool = false
                            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
                        }) -> FileLink? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if let found = exact(text, directory: directory, home: home, exists: exists) { return found }
        let stripped = withoutTrailingPunctuation(text)
        guard stripped != text, !stripped.isEmpty else { return nil }
        return exact(stripped, directory: directory, home: home, exists: exists)
    }

    /// Cümle sonundaki noktalama yola karışmış olabilir: "… Kokpit.app." ya da "(src/a.swift)".
    static func withoutTrailingPunctuation(_ text: String) -> String {
        String(text.reversed().drop { ".,;!?)]}'\"`»".contains($0) }.reversed())
    }

    /// Klasörü olmayan dosya adı ve satırı: `FileLink.swift:42` → ("FileLink.swift", 42). Uzantısı olmayan sözcükler
    /// (`main`, `ve`) dosya adı sayılmaz.
    static func bareName(_ word: String) -> (name: String, line: Int?)? {
        var parts = withoutTrailingPunctuation(word.trimmingCharacters(in: .whitespacesAndNewlines))
            .split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        var numbers: [Int] = []
        while parts.count > 1, numbers.count < 2, let last = parts.last, let number = Int(last), number >= 0 {
            numbers.append(number)
            parts.removeLast()
        }
        guard parts.count == 1, let name = parts.first, !name.contains("/"),
              name.wholeMatch(of: /[\w\-+@]+(\.[\w\-+@]+)*\.[A-Za-z][\w]{0,9}/) != nil else { return nil }
        return (name, numbers.last.flatMap { $0 > 0 ? $0 : nil })
    }

    /// Klasörde bu adı taşıyan dosyalar, klasöre göre en kısa yoldan başlayarak. Gizli klasörler, paketler ve bağımlılık
    /// ya da derleme klasörleri atlanır; çok büyük klasörde `budget` kadar öğeye bakılır.
    static func find(named name: String, in directory: String, limit: Int = 8, budget: Int = 300_000) -> [String] {
        let skipped: Set<String> = ["node_modules", "build", "DerivedData", "Pods", "dist", "target", "venv", "__pycache__", "Carthage"]
        guard !directory.isEmpty, let walker = FileManager.default.enumerator(
            at: URL(filePath: directory), includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [String] = []
        var seen = 0
        while let url = walker.nextObject() as? URL, seen < budget {
            seen += 1
            let fileName = url.lastPathComponent
            if skipped.contains(fileName) {
                walker.skipDescendants()
                continue
            }
            guard fileName == name, (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true else { continue }
            found.append(url.standardizedFileURL.path(percentEncoded: false))
        }
        return Array(found.sorted { ($0.count, $0) < ($1.count, $1) }.prefix(limit))
    }

    /// Var olan bir klasörün yolu (uygulama paketi gibi klasör görünen dosyalar dahil); yoksa nil.
    static func folder(_ link: String, directory: String, home: String = NSHomeDirectory()) -> String? {
        resolve(link, directory: directory, home: home) { path in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        }?.path
    }

    private static func exact(_ link: String, directory: String, home: String, exists: (String) -> Bool) -> FileLink? {
        var text = link
        if text.lowercased().hasPrefix("file://") {
            guard let url = URL(string: text), url.isFileURL else { return nil }
            text = url.path(percentEncoded: false)
        } else if text.contains("://") {
            return nil
        }
        guard !text.isEmpty else { return nil }
        // Sondaki `:satır` ve `:satır:sütun` ayrılır; yalnızca rakamsa.
        var line: Int?
        var parts = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        var numbers: [Int] = []
        while parts.count > 1, numbers.count < 2, let last = parts.last, let number = Int(last), number >= 0 {
            numbers.append(number)
            parts.removeLast()
        }
        // Sonda boş parça kalırsa ("a.swift:") o da atılır.
        if parts.count > 1, parts.last == "" { parts.removeLast() }
        line = numbers.last
        var path = parts.joined(separator: ":")
        if path == "~" || path.hasPrefix("~/") {
            path = home + path.dropFirst(1)
        } else if !path.hasPrefix("/") {
            path = directory + "/" + path
        }
        path = URL(filePath: path).standardizedFileURL.path(percentEncoded: false)
        return exists(path) ? FileLink(path: path, line: line.flatMap { $0 > 0 ? $0 : nil }) : nil
    }

    /// Dosyayı seçili editörde, biliniyorsa satırında açar. Editör açılamazsa sistemin varsayılan uygulamasına düşer.
    @MainActor
    func open(with editor: Editor) {
        let file = URL(filePath: path)
        switch editor {
        case .system:
            NSWorkspace.shared.open(file)
        case .xcode:
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/xed")
            process.arguments = (line.map { ["--line", "\($0)"] } ?? []) + [path]
            if (try? process.run()) == nil { NSWorkspace.shared.open(file) }
        case .vscode, .cursor, .zed:
            if let url = editorURL(scheme: editor.rawValue), NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
                NSWorkspace.shared.open(url)
            } else {
                NSWorkspace.shared.open(file)
            }
        }
    }

    /// Dosyayı sistemin bu tür için seçtiği uygulamanın adı (resim için Önizleme); bulunamazsa nil.
    @MainActor
    var defaultAppName: String? {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(filePath: path)) else { return nil }
        return FileManager.default.displayName(atPath: app.path(percentEncoded: false)).replacing(/\.app$/, with: "")
    }

    /// Klasöre göre yol, satır numarasıyla (`src/a.swift:42`); dosya klasörün içinde değilse nil.
    func relativePath(to directory: String) -> String? {
        guard !directory.isEmpty else { return nil }
        let base = URL(filePath: directory).standardizedFileURL.path(percentEncoded: false)
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard path.hasPrefix(prefix), path.count > prefix.count else { return nil }
        return String(path.dropFirst(prefix.count)) + (line.map { ":\($0)" } ?? "")
    }

    /// `vscode://file/<yol>:<satır>` biçimi; Cursor ve Zed aynı biçimi kullanır.
    func editorURL(scheme: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "file"
        components.path = path + (line.map { ":\($0)" } ?? "")
        return components.url
    }
}
