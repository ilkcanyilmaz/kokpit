import Foundation
import Observation

/// Bir istemin gönderildiği andaki çalışma kopyası.
struct Turn: Identifiable, Equatable, Sendable {
    var id: Int
    var date: Date
    /// O andaki dosyaların git ağacı kimliği.
    var tree: String
    /// Görüntünün alındığı çalışma kopyası. Claude sonraki turda başka bir worktree'ye geçmiş olabilir.
    var root: String? = nil
}

/// Claude sekmelerinde her istemden önce alınan anlık görüntüler: "bu turda ne değişti" ve "bu turu geri al" için.
/// Yalnızca bellekte tutulur; uygulama kapanınca liste sıfırlanır.
@MainActor
@Observable
final class TurnLog {
    static let limit = 30
    private(set) var turns: [Session.ID: [Turn]] = [:]
    private var counters: [Session.ID: Int] = [:]

    func record(sessionID: Session.ID, directory: String, date: Date = Date()) async {
        guard let tree = await GitService.snapshot(in: directory) else { return }
        append(tree, for: sessionID, date: date, root: GitService.workTreeRoot(of: directory))
    }

    func append(_ tree: String, for sessionID: Session.ID, date: Date = Date(), root: String? = nil) {
        counters[sessionID, default: 0] += 1
        var list = turns[sessionID, default: []]
        list.append(Turn(id: counters[sessionID, default: 1], date: date, tree: tree, root: root))
        turns[sessionID] = Array(list.suffix(Self.limit))
    }

    /// Verilen klasörün çalışma kopyasında alınmış görüntüler.
    func turns(of sessionID: Session.ID, in directory: String) -> [Turn] {
        let root = GitService.workTreeRoot(of: directory)
        return turns[sessionID, default: []].filter { $0.root == nil || $0.root == root }
    }

    /// Verilen tur ve aynı çalışma kopyasındaki sonrakiler listeden çıkar (o tura geri dönüldüğünde).
    func truncate(_ sessionID: Session.ID, from turnID: Int) {
        let root = turns[sessionID]?.first { $0.id == turnID }?.root
        turns[sessionID]?.removeAll { $0.id >= turnID && $0.root == root }
    }

    func forget(_ sessionID: Session.ID) {
        turns[sessionID] = nil
        counters[sessionID] = nil
    }

    /// Turun karşılaştırma aralığı: kendi anlık görüntüsünden aynı çalışma kopyasındaki bir sonraki tura; son turda `to` boştur (şu an).
    func range(of turnID: Int, in sessionID: Session.ID) -> (from: String, to: String?)? {
        guard let list = turns[sessionID], let index = list.firstIndex(where: { $0.id == turnID }) else { return nil }
        return (list[index].tree, list[(index + 1)...].first { $0.root == list[index].root }?.tree)
    }
}
