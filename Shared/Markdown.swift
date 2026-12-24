import Foundation

/// Yanıt metninin blokları: başlık, paragraf, liste, kod, tablo, alıntı, çizgi. Satır içi biçim (kalın, kod, bağlantı)
/// çizerken yorumlanır.
enum MarkdownBlock: Equatable, Sendable {
    struct ListItem: Equatable, Sendable {
        /// İç içe liste düzeyi, 0'dan başlar.
        var level: Int
        /// "•" ya da "1." gibi.
        var marker: String
        var text: String
    }

    case heading(level: Int, text: String)
    case paragraph(String)
    case list([ListItem])
    case code(language: String?, text: String)
    case table(header: [String], rows: [[String]])
    case quote(String)
    case rule
}

enum Markdown {
    private static func closes(_ line: String, _ fence: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix(fence) && trimmed.allSatisfy { $0 == fence.first }
    }

    /// Başladığı satırla birlikte blok; satırlar 0'dan başlar.
    struct Located: Equatable, Sendable {
        var line: Int
        var block: MarkdownBlock
    }

    static func parse(_ text: String) -> [MarkdownBlock] { locate(text).map(\.block) }

    static func locate(_ text: String) -> [Located] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [Located] = []
        var paragraph: [String] = []
        var paragraphStart = 0
        func flush() {
            guard !paragraph.isEmpty else { return }
            let joined = paragraph.joined(separator: "\n")
            paragraph = []
            // Çizgi karakterleriyle çizilmiş tablo ve şemalar eş aralıklı yazıyla hizalı kalır.
            blocks.append(Located(line: paragraphStart, block: joined.contains(where: { "│┌└├┤┬┴┼─═║╔╚".contains($0) }) ? .code(language: nil, text: joined) : .paragraph(joined)))
        }
        var index = 0
        while index < lines.count {
            let start = index
            let line = lines[index], trimmed = line.trimmingCharacters(in: .whitespaces)
            // Çit, açıldığı uzunlukta ya da daha uzun kapanır. Açıklamasında ters tırnak olan satır (```ls```) çit değildir.
            let mark = trimmed.first, fence = String(trimmed.prefix { $0 == mark })
            if mark == "`" || mark == "~", fence.count >= 3, mark == "~" || !trimmed.dropFirst(fence.count).contains("`") {
                flush()
                let language = trimmed.dropFirst(fence.count).trimmingCharacters(in: .whitespaces)
                var body: [String] = []
                index += 1
                while index < lines.count, !closes(lines[index], fence) {
                    body.append(lines[index])
                    index += 1
                }
                index += 1
                blocks.append(Located(line: start, block: .code(language: language.isEmpty ? nil : language, text: body.joined(separator: "\n"))))
                continue
            }
            if trimmed.isEmpty {
                flush()
            } else if let heading = heading(trimmed) {
                flush()
                blocks.append(Located(line: start, block: heading))
            } else if isRule(trimmed) {
                flush()
                blocks.append(Located(line: start, block: .rule))
            } else if trimmed.contains("|"), index + 1 < lines.count, isTableSeparator(lines[index + 1]) {
                flush()
                let header = cells(trimmed)
                var rows: [[String]] = []
                index += 2
                while index < lines.count, lines[index].contains("|"), !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                    var row = cells(lines[index])
                    if row.count < header.count { row += Array(repeating: "", count: header.count - row.count) }
                    rows.append(Array(row.prefix(header.count)))
                    index += 1
                }
                blocks.append(Located(line: start, block: .table(header: header, rows: rows)))
                continue
            } else if trimmed.hasPrefix(">") {
                flush()
                var body: [String] = []
                while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    body.append(lines[index].trimmingCharacters(in: .whitespaces).dropFirst().trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                blocks.append(Located(line: start, block: .quote(body.joined(separator: "\n"))))
                continue
            } else if listItem(line) != nil {
                flush()
                var items: [MarkdownBlock.ListItem] = []
                while index < lines.count {
                    if let item = listItem(lines[index]) {
                        items.append(item)
                    } else if lines[index].hasPrefix("  "), !lines[index].trimmingCharacters(in: .whitespaces).isEmpty, !items.isEmpty {
                        // Girintili devam satırı son maddeye aittir.
                        items[items.count - 1].text += "\n" + lines[index].trimmingCharacters(in: .whitespaces)
                    } else if lines[index].trimmingCharacters(in: .whitespaces).isEmpty, index + 1 < lines.count, listItem(lines[index + 1]) != nil {
                        // Maddeler arasındaki boş satır listeyi bölmez.
                    } else {
                        break
                    }
                    index += 1
                }
                blocks.append(Located(line: start, block: .list(items)))
                continue
            } else {
                if paragraph.isEmpty { paragraphStart = index }
                paragraph.append(trimmed)
            }
            index += 1
        }
        flush()
        return blocks
    }

    private static func heading(_ line: String) -> MarkdownBlock? {
        let hashes = line.prefix { $0 == "#" }
        guard (1...6).contains(hashes.count), line.dropFirst(hashes.count).hasPrefix(" ") else { return nil }
        let text = line.dropFirst(hashes.count).trimmingCharacters(in: CharacterSet(charactersIn: " #"))
        return text.isEmpty ? nil : .heading(level: hashes.count, text: text)
    }

    private static func isRule(_ line: String) -> Bool {
        let compact = line.filter { $0 != " " }
        return compact.count >= 3 && (compact.allSatisfy { $0 == "-" } || compact.allSatisfy { $0 == "*" } || compact.allSatisfy { $0 == "_" })
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let parts = cells(line)
        return line.contains("-") && !parts.isEmpty && parts.allSatisfy { part in
            let core = part.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return !core.isEmpty && core.allSatisfy { $0 == "-" }
        }
    }

    /// Tablo satırını hücrelere böler; `\|` hücre içinde dik çizgidir.
    static func cells(_ line: String) -> [String] {
        var body = line.trimmingCharacters(in: .whitespaces)
        if body.hasPrefix("|") { body.removeFirst() }
        if body.hasSuffix("|"), !body.hasSuffix("\\|") { body.removeLast() }
        var result: [String] = []
        var current = ""
        var escaped = false
        for character in body {
            if escaped {
                current.append(character == "|" ? "|" : "\\\(character)")
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "|" {
                result.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
        }
        if escaped { current.append("\\") }
        result.append(current.trimmingCharacters(in: .whitespaces))
        return result
    }

    private static func listItem(_ line: String) -> MarkdownBlock.ListItem? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let rest = line.drop { $0 == " " || $0 == "\t" }
        for bullet in ["- ", "* ", "+ "] where rest.hasPrefix(bullet) {
            var text = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
            var marker = "•"
            // Görev listesi.
            if text.hasPrefix("[ ] ") { marker = "☐"; text = String(text.dropFirst(4)) }
            else if text.lowercased().hasPrefix("[x] ") { marker = "☑"; text = String(text.dropFirst(4)) }
            return text.isEmpty ? nil : .init(level: indent / 2, marker: marker, text: text)
        }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        let after = rest.dropFirst(digits.count)
        guard (1...3).contains(digits.count), after.hasPrefix(". ") || after.hasPrefix(") ") else { return nil }
        let text = after.dropFirst(2).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : .init(level: indent / 2, marker: "\(digits).", text: text)
    }

    /// Satır içi biçim: kalın, eğik, kod, üstü çizili, bağlantı.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
