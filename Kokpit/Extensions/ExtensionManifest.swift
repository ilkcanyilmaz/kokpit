import Foundation

/// Bir eklentinin tanımı: eklenti klasöründeki `extension.json`.
///
///     {
///       "id": "ornek",
///       "name": "Örnek",
///       "description": "Ne yaptığı",
///       "symbol": "puzzlepiece.extension",
///       "run": ["./ornek", "--kokpit"]
///     }
///
/// `run` başlatılacak program ve argümanlarıdır. Program tam yol, `~/` ile başlayan yol ya da eklenti klasörüne göre yol
/// olabilir; yalnızca adı yazılırsa PATH ve Homebrew klasörlerinde aranır. Program eklenti klasöründe çalışır.
struct ExtensionManifest: Sendable, Equatable, Identifiable {
    var id: String
    var name: String
    var description: String?
    var symbol: String?
    var run: [String]
    /// Eklenti klasörü.
    var directory: URL

    static let fileName = "extension.json"

    private struct File: Decodable {
        var id: String?
        var name: String?
        var description: String?
        var symbol: String?
        var run: [String]?
    }

    /// Klasördeki tanımı okur; sorun varsa kullanıcıya gösterilecek açıklamayı döner.
    static func load(from directory: URL) -> Result<ExtensionManifest, Problem> {
        let url = directory.appending(path: fileName)
        guard let data = try? Data(contentsOf: url) else { return .failure(.missing) }
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { return .failure(.unreadable) }
        let id = (file.id ?? directory.lastPathComponent).trimmingCharacters(in: .whitespaces)
        guard isValid(id: id) else { return .failure(.badID(id)) }
        guard let run = file.run, let program = run.first, !program.trimmingCharacters(in: .whitespaces).isEmpty else { return .failure(.noProgram) }
        let name = file.name.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } ?? id
        return .success(ExtensionManifest(id: id, name: name, description: file.description, symbol: file.symbol, run: run, directory: directory))
    }

    /// Harf, rakam, nokta, tire ve alt çizgi; ayar dosyasında ve komut kimliklerinde güvenle kullanılır.
    static func isValid(id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }
    }

    enum Problem: Error, Equatable, Sendable {
        case missing, unreadable, noProgram
        case badID(String)
        case duplicate(String)

        var message: String {
            switch self {
            case .missing: String(localized: "extension.json bulunamadı")
            case .unreadable: String(localized: "extension.json geçerli bir JSON değil")
            case .noProgram: String(localized: "extension.json içinde “run” ile başlatılacak program yazılmalı")
            case .badID(let id): String(localized: "Geçersiz kimlik “\(id)”: yalnızca harf, rakam, nokta, tire ve alt çizgi kullanılabilir")
            case .duplicate(let id): String(localized: "“\(id)” kimliği başka bir eklentide de var")
            }
        }
    }

    /// Başlatılacak programın yolu; bulunamazsa `nil`.
    func executable(searchPath: [String], home: URL = FileManager.default.homeDirectoryForCurrentUser,
                    isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> URL? {
        guard let program = run.first else { return nil }
        if program.hasPrefix("/") { return URL(filePath: program) }
        if program == "~" || program.hasPrefix("~/") { return home.appending(path: String(program.dropFirst(2))) }
        if program.contains("/") { return directory.appending(path: program).standardizedFileURL }
        return searchPath.lazy.map { URL(filePath: $0).appending(path: program) }.first { isExecutable($0.path) }
    }

    /// Programın arandığı klasörler: Finder'dan açılan uygulamanın PATH'i kısadır, Homebrew klasörleri eklenir.
    static func searchPath(from environment: [String: String]) -> [String] {
        let inherited = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>()
        return (inherited + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// Eklenti klasöründe bulunan bir alt klasör: tanımı okunabildiyse `manifest`, okunamadıysa `problem` doludur.
struct InstalledExtension: Sendable, Equatable, Identifiable {
    var folder: String
    var manifest: ExtensionManifest?
    var problem: ExtensionManifest.Problem?

    var id: String { manifest?.id ?? "folder:" + folder }
    var name: String { manifest?.name ?? folder }

    /// Kökteki alt klasörler, ada göre sıralı. Gizli klasörler atlanır; aynı kimlik ikinci kez görülürse sorun sayılır.
    static func discover(in root: URL) -> [InstalledExtension] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        var found: [InstalledExtension] = []
        var ids = Set<String>()
        for folder in folders.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            switch ExtensionManifest.load(from: folder) {
            case .success(let manifest):
                if ids.insert(manifest.id).inserted {
                    found.append(InstalledExtension(folder: folder.lastPathComponent, manifest: manifest))
                } else {
                    found.append(InstalledExtension(folder: folder.lastPathComponent, problem: .duplicate(manifest.id)))
                }
            case .failure(let problem):
                found.append(InstalledExtension(folder: folder.lastPathComponent, problem: problem))
            }
        }
        return found
    }
}
