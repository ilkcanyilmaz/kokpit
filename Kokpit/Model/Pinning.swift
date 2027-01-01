import Foundation

/// Kenar çubuğunda sırası değişebilen ve sabitlenebilen satır: proje ya da sekme.
protocol Pinnable: Identifiable {
    /// `nil`: sabitlenmemiş.
    var isPinned: Bool? { get set }
}

extension Project: Pinnable {}
extension Session: Pinnable {}

/// Sabitlenenler dizinin başında durur; taşıma bir öğeyi kendi grubunun dışına çıkaramaz.
extension Array where Element: Pinnable {
    private var pinnedCount: Int { prefix { $0.isPinned == true }.count }

    /// `offset`, listenin bildirdiği gibi, öğeler yerinden oynamadan önceki araya karşılık gelir.
    mutating func moveRows(_ source: IndexSet, to offset: Int) {
        // Öteki grubun içine bırakılan satır, kendi grubunun en yakın ucuna yerleşir.
        for pinned in [true, false] {
            let rows = source.filter { indices.contains($0) && (self[$0].isPinned == true) == pinned }
            guard !rows.isEmpty else { continue }
            let target = pinned ? Swift.min(offset, pinnedCount) : Swift.min(Swift.max(offset, pinnedCount), count)
            let moved = rows.map { self[$0] }, before = rows.count { $0 < target }
            for row in rows.reversed() { remove(at: row) }
            insert(contentsOf: moved, at: target - before)
        }
    }

    /// Yeni sabitlenen, sabitlenenlerin sonuna; sabitlemesi kalkan, sabitlenmemişlerin başına geçer.
    mutating func setPinned(_ pinned: Bool, id: Element.ID) {
        guard let index = firstIndex(where: { $0.id == id }), (self[index].isPinned == true) != pinned else { return }
        var element = remove(at: index)
        element.isPinned = pinned ? true : nil
        insert(element, at: pinnedCount)
    }

    /// Bir adım yukarı (-1) ya da aşağı (+1) gidince gelinecek yer; kendi grubunun ucundaysa `nil`.
    private func neighbor(of id: Element.ID, step: Int) -> (from: Int, to: Int)? {
        guard let index = firstIndex(where: { $0.id == id }), indices.contains(index + step),
              (self[index].isPinned == true) == (self[index + step].isPinned == true) else { return nil }
        return (index, index + step)
    }

    func canStep(_ id: Element.ID, by step: Int) -> Bool { neighbor(of: id, step: step) != nil }

    mutating func step(_ id: Element.ID, by step: Int) {
        guard let (from, to) = neighbor(of: id, step: step) else { return }
        swapAt(from, to)
    }
}
