import Foundation

/// Markdown dosyasının önizlemesi: bloklar, görseller ve anahat. Sohbet yanıtlarının ayrıştırıcısını kullanır; dosyalarda
/// geçen üst bilgi, HTML ve altı çizili başlıkları önce onun anladığı biçime çevirir.
struct MarkdownPage: Equatable, Sendable {
    struct Picture: Equatable, Sendable {
        var alt: String
        var source: String
        var link: String?
    }

    struct Item: Equatable, Sendable, Identifiable {
        enum Content: Equatable, Sendable {
            case block(MarkdownBlock)
            case pictures([Picture])
            /// Dosya başındaki YAML bölümü.
            case frontMatter(String)
        }
        /// Sıra numarası.
        var id: Int
        /// Kaynakta başladığı satır, 0'dan başlar.
        var line: Int
        var content: Content
    }

    var items: [Item] = []
    var outline: [CodeOutline.Entry] = []
    var words = 0

    init() {}

    init(_ text: String) {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n", options: .literal).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var found: [(line: Int, content: Item.Content)] = []
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            found.append((0, .frontMatter(lines[1..<end].joined(separator: "\n"))))
            for index in 0...end { lines[index] = "" }
        }
        Self.normalize(&lines)
        for located in Markdown.locate(lines.joined(separator: "\n")) {
            switch located.block {
            case .paragraph(let text):
                for part in Self.split(text) { found.append((located.line, part)) }
            case .heading(let level, let text): found.append((located.line, .block(.heading(level: level, text: Self.clean(text)))))
            case .quote(let text): found.append((located.line, .block(.quote(Self.clean(text)))))
            case .list(let items):
                found.append((located.line, .block(.list(items.map { .init(level: $0.level, marker: $0.marker, text: Self.clean($0.text)) }))))
            case .table(let header, let rows):
                found.append((located.line, .block(.table(header: header.map(Self.clean), rows: rows.map { $0.map(Self.clean) }))))
            case .code, .rule: found.append((located.line, .block(located.block)))
            }
        }
        items = found.enumerated().map { Item(id: $0.offset, line: $0.element.line, content: $0.element.content) }
        var top = 6
        for item in items { if case .block(.heading(let level, _)) = item.content { top = min(top, level) } }
        outline = items.compactMap { item in
            guard case .block(.heading(let level, let text)) = item.content else { return nil }
            return CodeOutline.Entry(line: item.line, level: level - top, title: String(Markdown.inline(text).characters), kind: .section)
        }
        words = text.split { $0.isWhitespace }.count { $0.contains { $0.isLetter || $0.isNumber } }
    }

    /// Satırın içinde bulunduğu öğe.
    func item(at line: Int) -> Item? { items.last { $0.line <= line } ?? items.first }

    /// Öğenin ait olduğu bölümün başlık satırı.
    func section(at line: Int) -> CodeOutline.Entry? { outline.last { $0.line <= line } }

    /// Başlığın GitHub'daki bağlantı adı: `#ilk-çalıştırma`.
    static func slug(_ title: String) -> String {
        String(title.lowercased().compactMap { $0 == " " ? "-" : $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : nil })
    }

    func entry(for fragment: String) -> CodeOutline.Entry? {
        let wanted = fragment.lowercased()
        return outline.first { Self.slug($0.title) == wanted }
    }

    // MARK: Hazırlık

    private static let heading = try? NSRegularExpression(pattern: #"^\s*<h([1-6])[^>]*>(.*?)</h\1>\s*$"#, options: .caseInsensitive)

    /// Satır sayısını değiştirmeden HTML yorumlarını siler, altı çizili ve HTML başlıkları `#` biçimine çevirir.
    private static func normalize(_ lines: inout [String]) {
        var fence: String?
        var inComment = false
        for index in lines.indices {
            var line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open), trimmed.allSatisfy({ $0 == open.first }) { fence = nil }
                continue
            }
            if !inComment, let first = trimmed.first, first == "`" || first == "~" {
                let mark = String(trimmed.prefix { $0 == first })
                if mark.count >= 3, first == "~" || !trimmed.dropFirst(mark.count).contains("`") { fence = mark; continue }
            }
            if inComment || line.contains("<!--") {
                var kept = "", rest = Substring(line)
                while !rest.isEmpty {
                    if inComment {
                        guard let end = rest.range(of: "-->") else { break }
                        rest = rest[end.upperBound...]
                        inComment = false
                    } else if let start = rest.range(of: "<!--") {
                        kept += rest[..<start.lowerBound]
                        rest = rest[start.upperBound...]
                        inComment = true
                    } else {
                        kept += rest
                        break
                    }
                }
                line = kept
                lines[index] = kept
            }
            if let match = heading?.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
                let level = Int((line as NSString).substring(with: match.range(at: 1))) ?? 1
                lines[index] = String(repeating: "#", count: level) + " " + (line as NSString).substring(with: match.range(at: 2))
                continue
            }
            let rule = line.trimmingCharacters(in: .whitespaces)
            guard index > 0, rule.count >= 2, rule.allSatisfy({ $0 == "=" }) || rule.allSatisfy({ $0 == "-" }) else { continue }
            let title = lines[index - 1].trimmingCharacters(in: .whitespaces)
            // Üst satır düz bir paragraf satırıysa bu bir başlıktır.
            guard let first = title.first, !"#>|-*+`~<".contains(first), !title.contains("|"), !(first.isNumber && title.contains(". ")),
                  index == 1 || lines[index - 2].trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            lines[index - 1] = (rule.first == "=" ? "# " : "## ") + title
            lines[index] = ""
        }
    }

    // MARK: Görseller ve HTML

    private static let picture = try? NSRegularExpression(
        pattern: #"\[!\[([^\]]*)\]\(\s*<?([^)\s>]+)>?[^)]*\)\]\(([^)\s]+)[^)]*\)|!\[([^\]]*)\]\(\s*<?([^)\s>]+)>?[^)]*\)|<img\b[^>]*>"#, options: .caseInsensitive)
    private static let tag = try? NSRegularExpression(
        pattern: #"</?(?:p|div|span|a|br|hr|h[1-6]|details|summary|kbd|sub|sup|b|i|u|s|strong|em|center|table|thead|tbody|tr|td|th|picture|source|ul|ol|li|blockquote|section|video|small|img)\b[^>]*>"#, options: .caseInsensitive)

    private static func attribute(_ name: String, in tag: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: "\\b\(name)\\s*=\\s*[\"']([^\"']*)[\"']", options: .caseInsensitive),
              let match = expression.firstMatch(in: tag, range: NSRange(location: 0, length: (tag as NSString).length)) else { return nil }
        return (tag as NSString).substring(with: match.range(at: 1))
    }

    /// Paragrafı metin ve görsel parçalarına ayırır.
    private static func split(_ text: String) -> [Item.Content] {
        let string = text as NSString
        var parts: [Item.Content] = []
        var pictures: [Picture] = []
        func flushPictures() {
            if !pictures.isEmpty { parts.append(.pictures(pictures)) }
            pictures = []
        }
        func add(_ range: NSRange) {
            let piece = clean(string.substring(with: range)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !piece.isEmpty else { return }
            flushPictures()
            parts.append(.block(.paragraph(piece)))
        }
        var position = 0
        for match in picture?.matches(in: text, range: NSRange(location: 0, length: string.length)) ?? [] {
            // Kod olarak yazılmış örnek görsel değildir.
            let before = string.substring(to: match.range.location)
            if before.count(where: { $0 == "`" }) % 2 == 1 { continue }
            add(NSRange(location: position, length: match.range.location - position))
            func group(_ index: Int) -> String? { match.range(at: index).location == NSNotFound ? nil : string.substring(with: match.range(at: index)) }
            if let source = group(2) {
                pictures.append(Picture(alt: group(1) ?? "", source: source, link: group(3)))
            } else if let source = group(5) {
                pictures.append(Picture(alt: group(4) ?? "", source: source))
            } else {
                let tag = string.substring(with: match.range)
                if let source = attribute("src", in: tag) { pictures.append(Picture(alt: attribute("alt", in: tag) ?? "", source: source)) }
            }
            position = NSMaxRange(match.range)
        }
        add(NSRange(location: position, length: string.length - position))
        flushPictures()
        return parts
    }

    /// Ters tırnak dışındaki HTML etiketlerini atar, `<br>`yi satır sonu yapar, görseli açıklamasına indirir.
    private static func clean(_ text: String) -> String {
        guard text.contains("<") || text.contains("![") || text.contains("&") else { return text }
        return text.split(separator: "`", omittingEmptySubsequences: false).enumerated().map { index, piece in
            guard index % 2 == 0 else { return String(piece) }
            var part = piece.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
            part = part.replacingOccurrences(of: #"!\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            part = tag?.stringByReplacingMatches(in: part, range: NSRange(location: 0, length: (part as NSString).length), withTemplate: "") ?? part
            return part.replacingOccurrences(of: "&nbsp;", with: " ")
        }.joined(separator: "`")
    }
}
