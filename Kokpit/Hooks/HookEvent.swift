import Foundation

/// Claude Code hook'unun olay dosyasına yazdığı tek satır: `oturum <TAB> olay [<TAB> json]`.
struct HookEvent: Equatable, Sendable {
    enum Name: String, CaseIterable, Sendable {
        case sessionStart = "SessionStart"
        case userPromptSubmit = "UserPromptSubmit"
        case preToolUse = "PreToolUse"
        case postToolUse = "PostToolUse"
        case notification = "Notification"
        case stop = "Stop"
        /// Tur API ya da limit hatasıyla durdu; bu durumda `Stop` gelmez.
        case stopFailure = "StopFailure"
        case sessionEnd = "SessionEnd"

        /// Yalnızca bildirimde Claude Code'un gönderdiği veri okunur; diğerlerinde olayın adı yeter.
        var carriesPayload: Bool { self == .notification || self == .sessionStart }
        /// Claude'un o anki klasörü de yazılır: bir tur sırasında başka bir worktree'ye geçebilir.
        var carriesDirectory: Bool { self == .userPromptSubmit || self == .postToolUse || self == .stop }
    }

    var sessionID: Session.ID
    var name: Name
    var notificationType: String?
    var message: String?
    /// Claude Code'un o anki konuşma kimliği; /clear ya da /resume sonrasında değişir.
    var claudeSessionID: String?
    /// Konuşmanın neden başladığı: `startup`, `resume`, `clear`, `compact`.
    var source: String?
    /// Claude'un olay sırasında çalıştığı klasör. Alt ajanın olayında yoktur: o kendi worktree'sinde çalışıyor olabilir.
    var directory: String?

    static func parse(_ line: some StringProtocol) -> HookEvent? {
        let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 2, let id = UUID(uuidString: String(parts[0])), let name = Name(rawValue: String(parts[1])) else { return nil }
        var event = HookEvent(sessionID: id, name: name)
        if parts.count == 3, name.carriesDirectory { event.directory = absolute(String(parts[2])) }
        if parts.count == 3, name.carriesPayload, let payload = try? JSONSerialization.jsonObject(with: Data(parts[2].utf8)) as? [String: Any] {
            event.notificationType = payload["notification_type"] as? String
            event.message = payload["message"] as? String
            event.source = payload["source"] as? String
            if name == .sessionStart { event.directory = (payload["cwd"] as? String).flatMap(absolute) }
            // Kimlik komut satırına gider; yalnızca UUID biçimindeki değer kabul edilir.
            event.claudeSessionID = (payload["session_id"] as? String).flatMap { UUID(uuidString: $0) != nil ? $0.lowercased() : nil }
        }
        return event
    }

    private static func absolute(_ path: String) -> String? { path.hasPrefix("/") ? path : nil }
}

enum SessionStatus: Equatable, Sendable {
    case idle
    case working
    /// Claude kullanıcıdan izin ya da yanıt bekliyor; metin Claude Code'un bildirimidir.
    case waiting(String?)
    /// Tur bitti ve kullanıcı henüz bakmadı.
    case done

    /// Sekmeleri gizli bir projenin tek simgeyle gösterilen durumu: bekleyen, çalışandan; çalışan, bitenden önce gelir.
    static func summary(of statuses: [SessionStatus]) -> SessionStatus {
        if let waiting = statuses.first(where: { if case .waiting = $0 { true } else { false } }) { return waiting }
        if statuses.contains(.working) { return .working }
        return statuses.contains(.done) ? .done : .idle
    }

    var needsAttention: Bool {
        switch self {
        case .waiting, .done: true
        case .idle, .working: false
        }
    }

    func applying(_ event: HookEvent) -> SessionStatus {
        switch event.name {
        case .sessionStart, .sessionEnd:
            return .idle
        case .userPromptSubmit, .preToolUse, .postToolUse:
            return .working
        case .stop, .stopFailure:
            return .done
        case .notification:
            // Boşta bekleme bildirimi tur bittikten sonra gelir; "bitti" durumunu ezmemeli.
            // Bilgi bildirimleri kullanıcıdan bir şey istemez.
            if ["auth_success", "elicitation_complete", "elicitation_response"].contains(event.notificationType) { return self }
            let isIdlePrompt = event.notificationType == "idle_prompt"
                || (event.message?.localizedCaseInsensitiveContains("waiting for your input") ?? false)
            // "Çalışıyor" görünen sekmede gelmişse turun bittiği olay kaçırılmıştır.
            if isIdlePrompt { return self == .working ? .done : self }
            return .waiting(event.message)
        }
    }
}
