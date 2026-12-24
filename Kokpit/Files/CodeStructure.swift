import Foundation

/// Metnin satır başları (UTF-16). Her tuş vuruşunda bütün dosya yeniden taranmasın diye yalnızca değişen yer güncellenir.
struct LineMap: Equatable, Sendable {
    private(set) var starts: [Int] = [0]
    private(set) var length = 0

    init(_ text: NSString = "") {
        length = text.length
        starts += Self.breaks(in: text, NSRange(location: 0, length: text.length))
    }

    /// Verilen aralıktaki satır sonlarından sonra başlayan satırlar.
    private static func breaks(in text: NSString, _ range: NSRange) -> [Int] {
        var found: [Int] = []
        var buffer = [unichar](repeating: 0, count: 16_384)
        var position = range.location
        while position < NSMaxRange(range) {
            let count = min(buffer.count, NSMaxRange(range) - position)
            text.getCharacters(&buffer, range: NSRange(location: position, length: count))
            for offset in 0..<count where buffer[offset] == 10 { found.append(position + offset + 1) }
            position += count
        }
        return found
    }

    var count: Int { starts.count }

    /// - edited: değişiklikten sonraki aralık. - delta: uzunluk farkı (`NSTextStorage`ın bildirdiği gibi).
    mutating func edit(_ edited: NSRange, delta: Int, in text: NSString) {
        let oldEnd = NSMaxRange(edited) - delta
        let first = firstStart(after: edited.location), last = firstStart(after: oldEnd)
        let added = Self.breaks(in: text, edited)
        if delta != 0 { for index in last..<starts.count { starts[index] += delta } }
        starts.replaceSubrange(first..<last, with: added)
        length = text.length
    }

    private func firstStart(after offset: Int) -> Int {
        var low = 0, high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] <= offset { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// Konumun satırı, 0'dan başlar.
    func line(at offset: Int) -> Int { max(firstStart(after: offset) - 1, 0) }

    /// Satırın aralığı, satır sonu hariç.
    func range(of line: Int) -> NSRange {
        let start = starts[line], end = line + 1 < starts.count ? starts[line + 1] - 1 : length
        return NSRange(location: start, length: max(end - start, 0))
    }
}

/// Girintiye göre katlama: bir satırın altındaki daha içeride duran satırlar onun bölümüdür.
enum CodeFolding {
    /// Satırın girintisi; boş satırda `nil`.
    static func indent(of line: Int, in map: LineMap, _ text: NSString) -> Int? {
        let range = map.range(of: line)
        var width = 0
        for offset in range.location..<NSMaxRange(range) {
            switch text.character(at: offset) {
            case 32: width += 1
            case 9: width += 4
            case 13: return nil
            default: return width
            }
        }
        return nil
    }

    static func isFoldable(_ line: Int, in map: LineMap, _ text: NSString) -> Bool {
        guard let own = indent(of: line, in: map, text) else { return false }
        var next = line + 1
        // Uzun boşluklarda bütün dosya taranmasın.
        while next < min(map.count, line + 40) {
            if let inner = indent(of: next, in: map, text) { return inner > own }
            next += 1
        }
        return false
    }

    /// Katlanınca gizlenen satırlar; başlık satırı ve kapanış satırı görünür kalır.
    static func region(from line: Int, in map: LineMap, _ text: NSString) -> ClosedRange<Int>? {
        guard isFoldable(line, in: map, text), let own = indent(of: line, in: map, text) else { return nil }
        var last = line, next = line + 1
        while next < map.count {
            if let inner = indent(of: next, in: map, text) {
                if inner <= own { break }
                last = next
            }
            next += 1
        }
        return last > line ? (line + 1)...last : nil
    }
}

/// İki metin arasında değişen satırlar.
struct LineHunk: Equatable, Sendable, Identifiable {
    enum Kind: Sendable { case added, modified, removed }

    /// Satır aralıkları 0'dan başlar; `removed`da `new` boştur ve silinen yerin konumunu gösterir.
    var old: Range<Int>
    var new: Range<Int>

    var id: Int { new.lowerBound &* 1_000_003 &+ old.lowerBound }
    var kind: Kind { old.isEmpty ? .added : new.isEmpty ? .removed : .modified }

    static func lines(_ text: String) -> [String] {
        // Karışık satır sonlu metinde "\r\n" tek karakter sayıldığı için bayt üzerinden bölünür.
        text.utf8.split(separator: 10, omittingEmptySubsequences: false).map { String(Substring($0)) }
    }

    /// Bundan çok satır farklıysa ayrıntı aranmaz, tek bölüm döner.
    private static let limit = 12_000

    static func between(_ old: [String], _ new: [String]) -> [LineHunk] {
        var top = 0
        while top < old.count, top < new.count, old[top] == new[top] { top += 1 }
        var bottom = 0
        while bottom < old.count - top, bottom < new.count - top, old[old.count - 1 - bottom] == new[new.count - 1 - bottom] { bottom += 1 }
        let oldPart = old[top..<(old.count - bottom)], newPart = new[top..<(new.count - bottom)]
        if oldPart.isEmpty, newPart.isEmpty { return [] }
        if oldPart.isEmpty || newPart.isEmpty || oldPart.count + newPart.count > limit {
            return [LineHunk(old: oldPart.startIndex..<oldPart.endIndex, new: newPart.startIndex..<newPart.endIndex)]
        }
        // Satırlar sayıya çevrilir; karşılaştırma metin uzunluğundan etkilenmez.
        var numbers: [String: Int] = [:]
        func number(_ line: String) -> Int {
            if let known = numbers[line] { return known }
            numbers[line] = numbers.count
            return numbers.count - 1
        }
        let a = oldPart.map(number), b = newPart.map(number)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in b.difference(from: a) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var hunks: [LineHunk] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            let startOld = i, startNew = j
            while true {
                if i < a.count, removed.contains(i) { i += 1 } else if j < b.count, inserted.contains(j) { j += 1 } else { break }
            }
            if i > startOld || j > startNew {
                hunks.append(LineHunk(old: (top + startOld)..<(top + i), new: (top + startNew)..<(top + j)))
            } else {
                i += 1
                j += 1
            }
        }
        return hunks
    }
}

/// Dosyanın anahattı: türler, fonksiyonlar, bölümler. Satır başındaki bildirimleri tanıyan kalıplarla bulunur.
enum CodeOutline {
    struct Entry: Equatable, Sendable, Identifiable {
        enum Kind: Sendable { case type, function, section }
        /// 0'dan başlar.
        var line: Int
        var level: Int
        var title: String
        var kind: Kind
        var id: Int { line }
    }

    private struct Pattern: @unchecked Sendable {
        /// Kurulduktan sonra değişmez; `NSRegularExpression` birden çok iş parçacığında kullanılabilir.
        let expression: NSRegularExpression
        let kind: Entry.Kind

        init(_ pattern: String, _ kind: Entry.Kind, _ options: NSRegularExpression.Options = []) {
            // Kalıplar sabittir; bozuk olan ilk testte ortaya çıkar.
            expression = try! NSRegularExpression(pattern: pattern, options: options.union(.anchorsMatchLines))
            self.kind = kind
        }
    }

    // Her kalıpta 1. grup girinti, `name` grubu addır.
    private static let modifiers = #"(?:(?:@[\w.]+(?:\([^)\n]*\))?|public|private(?:\(set\))?|protected|internal|fileprivate|open|static|final|abstract|async|export|default|override|sealed|data|inline|suspend|const|unsafe|pub(?:\([^)\n]*\))?|extern|virtual|mutating|nonisolated|indirect|partial|readonly|inner|companion|annotation|value|actual|expect|infix|operator|tailrec|external|declare|implicit|lazy|class|convenience|required|local|distributed|case)[ \t]+)*"#
    private static let types = Pattern("^([ \\t]*)" + modifiers + #"(?:class|struct|enum(?: class)?|protocol|extension|actor|interface|trait|impl(?:<[^>\n]*>)?|object|record|module|namespace|union|mixin|contract|service|message|defmodule)[ \t]+(?<name>[\p{L}_$][\w$.]*(?:[ \t]+for[ \t]+[\w.]+)?)"#, .type)
    private static let functions = Pattern("^([ \\t]*)" + modifiers + #"(?:func|fun|function\*?|def|defp|defmacro|fn|sub|rpc)[ \t]+(?:\([^)\n]*\)[ \t]*|<[^>\n]*>[ \t]*)?(?<name>[\p{L}_$][\w$.:]*[?!]?)"#, .function)
    private static let swiftInit = Pattern("^([ \\t]*)" + modifiers + #"(?<name>init[?!]?|deinit|subscript)(?=[ \t]*[(<{])"#, .function)
    private static let marks = Pattern(#"^([ \t]*)//[ \t]*MARK:[ \t]*-?[ \t]*(?<name>\S[^\n]*)"#, .section)
    private static let arrows = Pattern(#"^([ \t]*)(?:export[ \t]+)?(?:default[ \t]+)?(?:const|let|var)[ \t]+(?<name>[\w$]+)[ \t]*(?::[^=\n]+)?=[ \t]*(?:async[ \t]*)?(?:function\b|\([^\n]*\)[ \t]*(?::[^=\n]+)?=>|[\w$]+[ \t]*=>)"#, .function)
    private static let aliases = Pattern(#"^([ \t]*)(?:export[ \t]+)?(?:declare[ \t]+)?type[ \t]+(?<name>[\p{Lu}][\w$]*)"#, .type)
    private static let methods = Pattern(#"^([ \t]+)(?:(?:static|async|get|set|public|private|protected|readonly|override)[ \t]+)*(?!(?:if|for|while|switch|catch|function|return|with)\b)(?<name>[#\w$]+)\([^\n]*\)[ \t]*(?::[^{\n]+)?\{[ \t]*$"#, .function)
    private static let typed = Pattern(#"^([ \t]*)(?!(?:return|else|new|throw|if|for|while|switch|case|await|yield|using|goto|delete|assert|import|package|do|try)\b)(?:[\w<>\[\],.?&*:~@]+[ \t]+)+[*&]*(?!(?:if|for|while|switch|catch)\b)(?<name>[~\w:]+)[ \t]*\([^;={}\n]*(?:\)[^;=\n]*\{?)?[ \t]*$"#, .function)
    private static let selectors = Pattern(#"^([ \t]*)(?<name>[^\s{}/][^{}\n]*?)[ \t]*\{"#, .section)
    private static let sections = Pattern(#"^()\[+(?<name>[^\]\n]+)\]+"#, .section)
    private static let yamlKeys = Pattern(#"^( {0,2})(?<name>[\w./"'-]+):(?=\s|$)"#, .section)
    private static let jsonKeys = Pattern(#"^( {2}| {4}|\t{1,2})"(?<name>[^"\n]+)"[ \t]*:"#, .section)
    private static let tables = Pattern(#"^([ \t]*)create[ \t]+(?:or[ \t]+replace[ \t]+)?(?:unique[ \t]+)?(?:table|view|materialized view|function|procedure|index|trigger|type)[ \t]+(?:if[ \t]+not[ \t]+exists[ \t]+)?(?<name>[\w."`]+)"#, .type, .caseInsensitive)
    private static let targets = Pattern(#"^()(?<name>[\w./%-]+)[ \t]*:(?!=)"#, .function)
    private static let blocks = Pattern(#"^()(?<name>(?:resource|data|variable|module|output|provider|locals|terraform)\b[^{\n]*?)[ \t]*\{"#, .section)
    private static let texSections = Pattern(#"^()\\(?:part|chapter|(?:sub)*section)\*?\{(?<name>[^}\n]+)\}"#, .section)
    private static let assigned = Pattern(#"^()(?<name>[\w.]+)[ \t]*(?:<-|=)[ \t]*function\b"#, .function)

    private static func patterns(for id: String) -> [Pattern] {
        switch id {
        case "swift": [types, functions, swiftInit, marks]
        case "js", "jsx", "ts", "tsx": [types, functions, arrows, aliases, methods]
        case "java", "cs", "dart", "c", "cpp", "objc", "groovy", "solidity": [types, functions, typed]
        case "kotlin", "scala", "go", "rust", "zig", "php", "python", "ruby", "perl", "elixir", "julia", "proto", "bash", "powershell", "graphql": [types, functions]
        case "lua", "r": [functions, assigned]
        case "css", "scss": [selectors]
        case "toml", "ini": [sections]
        case "yaml": [yamlKeys]
        case "json": [jsonKeys]
        case "sql": [tables]
        case "make": [targets]
        case "terraform": [blocks]
        case "tex": [texSections]
        default: []
        }
    }

    private static let goTypes = Pattern(#"^()type[ \t]+(?<name>\w+)[ \t]+(?:struct|interface|func|\w)"#, .type)
    /// Çok büyük dosyada (üretilmiş kod, veri) anahat kullanışsız uzar.
    static let limit = 3_000

    static func supports(_ language: String?) -> Bool { language.map { !patterns(for: $0).isEmpty } ?? false }

    static func entries(of text: String, language: String?) -> [Entry] {
        guard let language else { return [] }
        let patterns = patterns(for: language) + (language == "go" ? [goTypes] : [])
        guard !patterns.isEmpty else { return [] }
        let string = text as NSString, map = LineMap(string)
        var found: [Int: (indent: Int, title: String, kind: Entry.Kind)] = [:]
        for pattern in patterns {
            for match in pattern.expression.matches(in: text, range: NSRange(location: 0, length: string.length)) {
                let name = match.range(withName: "name")
                guard name.location != NSNotFound else { continue }
                let line = map.line(at: name.location)
                guard found[line] == nil else { continue }
                let indent = string.substring(with: match.range(at: 1)).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
                found[line] = (indent, string.substring(with: name).trimmingCharacters(in: .whitespaces), pattern.kind)
            }
        }
        var open: [Int] = []
        return found.sorted { $0.key < $1.key }.prefix(limit).map { line, item in
            while let last = open.last, last >= item.indent { open.removeLast() }
            defer { open.append(item.indent) }
            return Entry(line: line, level: min(open.count, 5), title: item.title, kind: item.kind)
        }
    }
}

extension DiffPage {
    /// Bellekteki iki metnin farkı; değişen yerlerin çevresinde üçer satır gösterilir.
    static func between(_ old: [String], _ new: [String], path: String) -> DiffPage {
        let context = 3
        var lines: [DiffLine] = []
        func add(_ kind: DiffLine.Kind, _ text: String) { lines.append(DiffLine(id: lines.count, kind: kind, text: text)) }
        var groups: [[LineHunk]] = []
        for hunk in LineHunk.between(old, new) {
            if let last = groups.last?.last, hunk.new.lowerBound - last.new.upperBound <= context * 2 {
                groups[groups.count - 1].append(hunk)
            } else {
                groups.append([hunk])
            }
        }
        for group in groups {
            guard let first = group.first, let last = group.last else { continue }
            let before = min(context, first.new.lowerBound), after = min(context, new.count - last.new.upperBound)
            let oldRange = (first.old.lowerBound - before)..<(last.old.upperBound + after), newRange = (first.new.lowerBound - before)..<(last.new.upperBound + after)
            add(.hunk, "@@ -\(oldRange.lowerBound + (oldRange.isEmpty ? 0 : 1)),\(oldRange.count) +\(newRange.lowerBound + (newRange.isEmpty ? 0 : 1)),\(newRange.count) @@")
            var position = newRange.lowerBound
            for hunk in group {
                for line in new[position..<hunk.new.lowerBound] { add(.context, line) }
                for line in old[hunk.old] { add(.removed, line) }
                for line in new[hunk.new] { add(.added, line) }
                position = hunk.new.upperBound
            }
            for line in new[position..<newRange.upperBound] { add(.context, line) }
        }
        return DiffPage(path: path, sections: DiffSection.build(from: lines))
    }
}
