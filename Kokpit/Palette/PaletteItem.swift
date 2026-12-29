import Foundation

struct PaletteItem: Identifiable, Equatable, Sendable {
    enum Group: Int, Sendable {
        case sessions, history, commands, prompts, search

        var title: String {
            switch self {
            case .sessions: String(localized: "Açık oturumlar")
            case .history: String(localized: "Geçmiş konuşmalar")
            case .commands: String(localized: "Komutlar")
            case .prompts: String(localized: "Kayıtlı istemler")
            case .search: String(localized: "Konuşmalarda geçenler (bütün projeler)")
            }
        }
    }

    enum Action: Equatable, Sendable {
        case reveal(Session.ID)
        case resume(conversationID: String, account: Account.ID)
        /// Başka bir klasörde yapılmış konuşma; klasör proje değilse eklenir.
        case resumeAt(path: String, conversationID: String, account: Account.ID)
        case newSession(Session.Kind)
        case overview
        case addProject
        case setAccount(Account.ID)
        case settings
        case insertPrompt(String)
        case toggleSideTab(SideTab)
        case quickOpen
        case newWorktree
        case toggleSideSession
        case relaunch
        /// Bir eklentinin komutu.
        case extensionCommand(extension: String, command: String)
    }

    var id: String
    var group: Group
    var title: String
    var subtitle: String = ""
    var hint: String = ""
    var date: Date?
    var action: Action

    /// Sorgudaki her sözcük başlıkta ya da alt başlıkta geçmeli; büyük/küçük harf ve aksan fark etmez.
    static func filter(_ items: [PaletteItem], query: String) -> [PaletteItem] {
        let words = fold(query).split(separator: " ")
        guard !words.isEmpty else { return items }
        return items.filter { item in
            let haystack = fold(item.title + " " + item.subtitle)
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    /// Aramada karşılaştırılan biçim: küçük harf, aksansız, noktasız ı da i sayılır.
    static func fold(_ text: String) -> String {
        text.replacingOccurrences(of: "ı", with: "i").replacingOccurrences(of: "İ", with: "i")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }
}
