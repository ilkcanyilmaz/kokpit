import Foundation

/// Tasarım klasöründeki bir çerçeve (`.dc.html` dosyası).
struct DesignBoard: Identifiable, Hashable, Sendable {
    /// Dosya adı: `Main.dc.html`.
    var file: String
    /// Tam yol.
    var path: String
    var title: String
    var width: Double
    var height: Double
    var modified: Date

    var id: String { path }
}

/// Bir projenin tasarım klasörü: çerçeveler ve (varsa) `canvas.json`'daki başlık ve sıra.
struct DesignProject: Equatable, Sendable {
    var folder: String
    var title: String
    var boards: [DesignBoard]
}

/// Çerçevede tıklanarak seçilen öğe.
struct DesignSelection: Equatable, Sendable {
    /// Yalnızca düz metin içeren öğenin, dosyada doğrudan değiştirilebilen metni.
    struct EditableText: Equatable, Sendable {
        var text: String
        /// Sayfada aynı metni taşıyan öğeler arasındaki sırası.
        var index: Int
        /// Sayfada aynı metni taşıyan öğe sayısı; dosyadaki sayıyla tutmazsa metin doğrudan değiştirilmez.
        var count: Int
    }

    var tag: String
    var text: String
    var html: String
    var editable: EditableText?
}

enum DesignLibrary {
    static let boardSuffix = ".dc.html"
    private static let skipped: Set<String> = ["node_modules", "build", "Build", "DerivedData", "Pods", "dist", "vendor"]

    /// İçinde çerçeve olan klasörü bulur: önce bilinen adlar, sonra iki düzeye kadar alt klasörler.
    static func find(in directory: String, fileManager: FileManager = .default) -> String? {
        func hasBoards(_ folder: String) -> Bool {
            (try? fileManager.contentsOfDirectory(atPath: folder))?.contains { $0.hasSuffix(boardSuffix) } ?? false
        }
        for name in ["design", "designs", "tasarim", "docs/design", "project", ""] {
            let folder = name.isEmpty ? directory : directory + "/" + name
            if hasBoards(folder) { return folder }
        }
        func subfolders(_ folder: String) -> [String] {
            ((try? fileManager.contentsOfDirectory(atPath: folder)) ?? []).sorted().compactMap { name in
                guard !name.hasPrefix("."), !skipped.contains(name) else { return nil }
                var isDirectory: ObjCBool = false
                let path = folder + "/" + name
                return fileManager.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue ? path : nil
            }
        }
        let first = subfolders(directory)
        if let found = first.first(where: hasBoards) { return found }
        return first.lazy.flatMap(subfolders).first(where: hasBoards)
    }

    /// HTML'in `<title>` metni.
    static func title(ofHTML html: String) -> String? {
        guard let open = html.range(of: "<title>", options: .caseInsensitive),
              let close = html.range(of: "</title>", options: .caseInsensitive, range: open.upperBound..<html.endIndex) else { return nil }
        let title = html[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : unescape(title)
    }

    /// Klasördeki çerçeveleri okur. `canvas.json` varsa başlık, sıra ve boyutlar oradan gelir; yoksa dosya adına göre sıralanır.
    static func load(folder: String, fileManager: FileManager = .default) -> DesignProject? {
        let files = ((try? fileManager.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(boardSuffix) }.sorted()
        guard !files.isEmpty else { return nil }
        var canvas: [String: Any] = [:]
        if let data = fileManager.contents(atPath: folder + "/canvas.json"), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            canvas = object
        }
        let layout = canvas["boards"] as? [String: [String: Any]] ?? [:]
        let order = canvas["order"] as? [String] ?? []
        let ordered = order.filter(files.contains) + files.filter { !order.contains($0) }
        let boards = ordered.map { file -> DesignBoard in
            let path = folder + "/" + file
            let entry = layout[file] ?? [:]
            let html = fileManager.contents(atPath: path).flatMap { String(data: $0.prefix(4096), encoding: .utf8) } ?? ""
            let modified = (try? fileManager.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? .distantPast
            return DesignBoard(file: file, path: path,
                               title: entry["title"] as? String ?? title(ofHTML: html) ?? String(file.dropLast(boardSuffix.count)),
                               width: (entry["w"] as? NSNumber)?.doubleValue ?? 1440, height: (entry["h"] as? NSNumber)?.doubleValue ?? 900, modified: modified)
        }
        return DesignProject(folder: folder, title: canvas["title"] as? String ?? URL(filePath: folder).lastPathComponent, boards: boards)
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&")
    }

    /// Dosyada, bir öğenin bütün içeriği olan metni değiştirir. Dosyadaki eşleşme sayısı sayfadakiyle tutmuyorsa
    /// (metin dosyada başka biçimde yazılmış ya da şablondan geliyor) hangi öğenin kastedildiği kesin değildir ve `nil` döner.
    static func replaceText(in html: String, _ edit: DesignSelection.EditableText, with replacement: String) -> String? {
        let needle = ">" + escape(edit.text) + "<"
        var ranges: [Range<String.Index>] = []
        var start = html.startIndex
        while let range = html.range(of: needle, range: start..<html.endIndex) {
            ranges.append(range)
            // Kapanış `<` bir sonraki eşleşmenin açılışı olamaz ama `>` olabilir: bir karakter geriden sürdür.
            start = html.index(before: range.upperBound)
        }
        guard edit.count > 0, ranges.count == edit.count, ranges.indices.contains(edit.index) else { return nil }
        var result = html
        result.replaceSubrange(ranges[edit.index], with: ">" + escape(replacement) + "<")
        return result
    }

    /// Çerçeveyi (ve varsa seçili öğeyi) düzenlemesi için Claude'a yazılacak istem.
    static func prompt(board: DesignBoard, selection: DesignSelection?, request: String) -> String {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = [String(localized: "\(board.path) tasarım dosyasında (\"\(board.title)\" çerçevesi) şu değişikliği yap: \(request)")]
        if let selection {
            lines.append(selection.text.isEmpty
                ? String(localized: "Değişiklik şu öğeyle ilgili (<\(selection.tag)>):")
                : String(localized: "Değişiklik şu öğeyle ilgili (<\(selection.tag)>, metni: \"\(selection.text)\"):"))
            lines.append(selection.html)
        }
        lines.append(String(localized: "Dosya tek başına duran bir HTML çerçevesidir: <x-dc> içindeki işaretlemeyi ve satır içi stilleri düzenle, dosyanın geri kalan yapısını ve öbür çerçeveleri değiştirme. Bitince neyi değiştirdiğini bir iki cümleyle yaz."))
        return lines.joined(separator: "\n")
    }
}
