import Foundation

/// Farkın satır numaralı bir satırı.
struct DiffRow: Identifiable, Equatable, Sendable {
    var id: Int
    var kind: DiffLine.Kind
    var text: String
    var old: Int?
    var new: Int?
    /// Satırın karşılığına göre değişen parçası (karakter aralığı); satırın çoğu değiştiyse boş kalır.
    var highlight: Range<Int>?
}

/// Farkın birbirine komşu satırlardan oluşan bir bölümü (git'in "hunk"ı).
struct DiffSection: Identifiable, Equatable, Sendable {
    var id: Int
    /// Git'in bölüm için bulduğu işlev ya da tür satırı; yoksa boş.
    var title: String
    var rows: [DiffRow]
    /// Bölümden önce gizlenen değişmemiş satırlar: yeni dosyadaki aralık ve eski dosyadaki ilk satır.
    var hidden: Range<Int>
    var hiddenOld: Int

    /// Bölümün kapladığı satırlar; dosya silindiyse eski numaralar.
    var lineRange: ClosedRange<Int>? {
        let numbers = rows.contains { $0.new != nil } ? rows.compactMap(\.new) : rows.compactMap(\.old)
        guard let first = numbers.first, let last = numbers.last else { return nil }
        return first...last
    }

    /// Yan yana görünümün bir satırı; karşılığı olmayan taraf boştur.
    struct Pair: Identifiable, Equatable, Sendable {
        var id: Int
        var left: DiffRow?
        var right: DiffRow?
    }

    var pairs: [Pair] { Self.pairs(rows) }

    static func pairs(_ rows: [DiffRow]) -> [Pair] {
        var pairs: [Pair] = []
        var index = 0
        while index < rows.count {
            guard rows[index].kind == .removed || rows[index].kind == .added else {
                pairs.append(Pair(id: rows[index].id, left: rows[index], right: rows[index]))
                index += 1
                continue
            }
            let (removed, added, end) = block(in: rows, from: index)
            for offset in 0..<max(removed.count, added.count) {
                let left = offset < removed.count ? rows[removed.lowerBound + offset] : nil
                let right = offset < added.count ? rows[added.lowerBound + offset] : nil
                pairs.append(Pair(id: (left ?? right)?.id ?? index, left: left, right: right))
            }
            index = end
        }
        return pairs
    }

    /// `start`'taki silinen satırlar ve hemen ardından eklenenler.
    private static func block(in rows: [DiffRow], from start: Int) -> (removed: Range<Int>, added: Range<Int>, end: Int) {
        var middle = start
        while middle < rows.count, rows[middle].kind == .removed { middle += 1 }
        var end = middle
        while end < rows.count, rows[end].kind == .added { end += 1 }
        return (start..<middle, middle..<end, end)
    }

    static func build(from lines: [DiffLine]) -> [DiffSection] {
        var sections: [DiffSection] = []
        var old = 1, new = 1
        // İzlenmeyen dosyanın farkında başlık yoktur; bütün satırlar tek bölümdür.
        for line in lines where line.kind != .header {
            if line.kind == .hunk {
                let header = parseHeader(line.text)
                // Yalnızca eklenen ya da silinen bölümde git, satırdan bir öncekinin numarasını verir.
                let newStart = header.newCount == 0 ? header.new + 1 : header.new
                let oldStart = header.oldCount == 0 ? header.old + 1 : header.old
                sections.append(DiffSection(id: line.id, title: header.title, rows: [], hidden: new..<max(new, newStart), hiddenOld: old))
                (old, new) = (oldStart, newStart)
                continue
            }
            if sections.isEmpty { sections.append(DiffSection(id: -1, title: "", rows: [], hidden: 1..<1, hiddenOld: 1)) }
            var row = DiffRow(id: line.id, kind: line.kind, text: line.text)
            if line.kind != .added { row.old = old; old += 1 }
            if line.kind != .removed { row.new = new; new += 1 }
            sections[sections.count - 1].rows.append(row)
        }
        for index in sections.indices {
            markChanges(in: &sections[index].rows)
            if let title = declaration(in: sections[index]) { sections[index].title = title }
        }
        return sections
    }

    /// Git bölümün ilk satırından önceki tanımı verir; değişen tanım bölümün içinde başlıyorsa başlık yanlış yeri gösterir.
    /// Değişiklikten önceki satırlarda git'in kuralıyla (girintisiz, harfle başlayan) son tanım aranır.
    private static func declaration(in section: DiffSection) -> String? {
        guard section.lineRange?.lowerBound != 1 else { return nil }
        let line = section.rows.prefix { $0.kind == .context }.last { row in
            row.text.first.map { $0.isLetter || $0 == "_" || $0 == "$" || $0 == "." } ?? false
        }
        return line.map { clean($0.text) }
    }

    private static func clean(_ title: String) -> String {
        let title = title.trimmingCharacters(in: .whitespaces)
        return title.hasSuffix("{") ? title.dropLast().trimmingCharacters(in: .whitespaces) : title
    }

    /// "@@ -8,8 +9,11 @@ func ad() {" → başlangıçlar, satır sayıları ve başlık.
    static func parseHeader(_ text: String) -> (old: Int, oldCount: Int, new: Int, newCount: Int, title: String) {
        let parts = text.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
        func numbers(_ index: Int) -> (Int, Int) {
            guard parts.indices.contains(index) else { return (1, 1) }
            let values = parts[index].dropFirst().split(separator: ",").compactMap { Int($0) }
            return (values.first ?? 1, values.count > 1 ? values[1] : 1)
        }
        let old = numbers(1), new = numbers(2)
        return (old.0, old.1, new.0, new.1, parts.count > 4 ? clean(String(parts[4])) : "")
    }

    private static func markChanges(in rows: inout [DiffRow]) {
        var index = 0
        while index < rows.count {
            guard rows[index].kind == .removed || rows[index].kind == .added else {
                index += 1
                continue
            }
            let (removed, added, end) = block(in: rows, from: index)
            for (left, right) in zip(removed, added) {
                if let change = changedParts(rows[left].text, rows[right].text) {
                    rows[left].highlight = change.old.isEmpty ? nil : change.old
                    rows[right].highlight = change.new.isEmpty ? nil : change.new
                }
            }
            index = end
        }
    }

    /// İki satırın ortak başı ve sonu dışında kalan parçalar. Satırlar birbirine benzemiyorsa `nil`: her yeri vurgulamak bir şey anlatmaz.
    static func changedParts(_ old: String, _ new: String) -> (old: Range<Int>, new: Range<Int>)? {
        let a = Array(old), b = Array(new)
        guard a != b, a.count <= 2_000, b.count <= 2_000 else { return nil }
        let limit = min(a.count, b.count)
        var prefix = 0
        while prefix < limit, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < limit - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }
        // Girinti benzerlik sayılmaz.
        let indent = min(a.prefix { $0.isWhitespace }.count, prefix)
        let longest = max(a.count, b.count) - indent
        guard longest > 0, (prefix - indent + suffix) * 3 >= longest else { return nil }
        return (prefix..<(a.count - suffix), prefix..<(b.count - suffix))
    }
}

/// Seçili dosyanın gösterime hazır farkı.
struct DiffPage: Equatable, Sendable {
    var path: String
    var sections: [DiffSection]
}
