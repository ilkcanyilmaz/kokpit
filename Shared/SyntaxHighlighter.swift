import SwiftUI

/// Kod bloklarını renklendirir: yorum, dize, sayı, anahtar sözcük, tür adı. Tanımadığı dilde metni olduğu gibi bırakır.
enum SyntaxHighlighter {
    enum Kind: Equatable, Sendable { case plain, comment, string, number, keyword, type, variable, added, removed, meta }

    struct Token: Equatable, Sendable {
        var kind: Kind
        var text: String
    }

    /// Kodu renk türlerine böler. Kuralları `CodeGrammar` tutar; tanınmayan dilde tek düz parça döner.
    static func tokens(_ code: String, language: String?) -> [Token] {
        guard let language, !language.isEmpty else { return [Token(kind: .plain, text: code)] }
        if ["diff", "patch"].contains(language.lowercased()) { return diff(code) }
        guard let grammar = CodeGrammar.named(language) else { return [Token(kind: .plain, text: code)] }
        let units = Array(code.utf16)
        var tokens: [Token] = []
        // Yan yana aynı türden parçalar ancak düz metinse ya da satırı aşan bir yorumun devamıysa birleşir.
        var joins = false
        func emit(_ kind: Kind, _ range: Range<Int>) {
            guard !range.isEmpty else { return }
            let text = String(decoding: units[range], as: UTF16.self)
            if let last = tokens.last, last.kind == kind, kind == .plain || joins {
                tokens[tokens.count - 1].text += text
            } else {
                tokens.append(Token(kind: kind, text: text))
            }
        }
        var state = grammar.initial
        var start = 0
        while start <= units.count {
            let end = units[start...].firstIndex(of: 10) ?? units.count
            var spans: [CodeGrammar.Span] = []
            state = grammar.scan(Array(units[start..<end]), from: state, into: &spans)
            var position = start
            for span in spans {
                emit(.plain, position..<(start + span.range.lowerBound))
                emit(span.kind, (start + span.range.lowerBound)..<(start + span.range.upperBound))
                joins = false
                position = start + span.range.upperBound
            }
            emit(.plain, position..<end)
            if end < units.count {
                switch state {
                case .comment: joins = true; emit(.comment, end..<(end + 1))
                case .quote: joins = true; emit(.string, end..<(end + 1))
                default: emit(.plain, end..<(end + 1))
                }
            }
            start = end + 1
        }
        return tokens
    }

    private static func diff(_ code: String) -> [Token] {
        let lines = code.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.enumerated().map { offset, line in
            let kind: Kind = line.hasPrefix("@@") || line.hasPrefix("diff ") || line.hasPrefix("index ") || line.hasPrefix("+++") || line.hasPrefix("---") ? .meta
                : line.hasPrefix("+") ? .added : line.hasPrefix("-") ? .removed : .plain
            return Token(kind: kind, text: String(line) + (offset < lines.count - 1 ? "\n" : ""))
        }
    }

    /// Yalnızca sistem renkleri kullanılır; açık ve koyu görünümde kendiliğinden uyum sağlarlar.
    static func color(for kind: Kind) -> Color? {
        switch kind {
        case .plain: nil
        case .comment, .meta: .secondary
        case .string: .orange
        case .number: .purple
        case .keyword: .pink
        case .type: .teal
        case .variable: .cyan
        case .added: .green
        case .removed: .red
        }
    }

    @MainActor private static var cache: [Int: AttributedString] = [:]

    /// Renklendirilmiş metin. Çok uzun kod renklendirilmez; sonuçlar bellekte tutulur.
    @MainActor static func highlight(_ code: String, language: String?) -> AttributedString {
        guard let language, code.count <= 20_000 else { return AttributedString(code) }
        var hasher = Hasher()
        hasher.combine(language)
        hasher.combine(code)
        let key = hasher.finalize()
        if let cached = cache[key] { return cached }
        var result = AttributedString()
        for token in tokens(code, language: language) {
            var part = AttributedString(token.text)
            if let color = color(for: token.kind) { part.foregroundColor = color }
            result.append(part)
        }
        if cache.count > 400 { cache.removeAll() }
        cache[key] = result
        return result
    }
}
