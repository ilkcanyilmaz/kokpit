import Foundation

/// Sekmede başlatılan sürecin ortamı ve komutu.
enum ProcessEnvironment {
    /// Devralınan ortamdan Claude Code'un oturum ve kimlik değişkenlerini çıkarır; bunlar kalırsa CLI,
    /// uygulamayı başlatan sürecin hesabına bağlanır. Hesabı yalnızca `configDir` belirler.
    static func make(from base: [String: String], configDir: String?, sessionID: Session.ID? = nil, hook: HookContext? = nil,
                     promptSuggestions: Bool = false, terminalImages: Bool = false) -> [String: String] {
        var env = base.filter { key, _ in !(key.hasPrefix("CLAUDE") || key.hasPrefix("KOKPIT_") || key == "ANTHROPIC_BASE_URL") }
        if let configDir { env["CLAUDE_CONFIG_DIR"] = configDir }
        if let sessionID, let hook {
            env["KOKPIT_SESSION"] = sessionID.uuidString
            env["KOKPIT_EVENT_FILE"] = hook.eventFilePath
        }
        // Claude Code bu değişken olmadan öneri üretmeyebiliyor (ölçüldü); yalnızca tercih açıkken verilir.
        if promptSuggestions { env[promptSuggestionKey] = "1" }
        // Claude Code, terminali XTVERSION yanıtındaki adla tanır; SwiftTerm'in Kitty grafik desteğini bilmez ve
        // resim sorgusuna olumlu yanıt alsa da resim çizmez (ölçüldü). Bu değişkenle çizer; Claude sekmelerine hep verilir.
        if terminalImages { env[terminalImagesKey] = "1" }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "Kokpit"
        // Finder'dan açılan uygulamada LANG yoktur; onsuz kabuk UTF-8 dışı çalışır.
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        return env
    }

    static let promptSuggestionKey = "CLAUDE_CODE_ENABLE_PROMPT_SUGGESTION"
    static let terminalImagesKey = "CLAUDE_CODE_FORCE_TERMINAL_IMAGES"

    static func shell(from env: [String: String]) -> String {
        if let shell = env["SHELL"], shell.hasPrefix("/") { return shell }
        return "/bin/zsh"
    }

    /// Claude sekmesi `claude` çalıştırır; çıkınca aynı klasörde kabuk kalır.
    /// `command`, kabukta tanımlı aynı adlı işlevi atlar: hesabı kabuk işlevi değil sekme seçer.
    /// Etkileşimli kabuk, PATH `.zshrc` içinde kurulduğu için kullanılır.
    static func arguments(for kind: Session.Kind, shell: String, settingsPath: String? = nil, launch: ClaudeLaunch = .plain, mcpConfigPath: String? = nil,
                          prompt: String? = nil) -> [String] {
        switch kind {
        case .shell:
            return ["-l", "-i"]
        case .claude:
            // Süren konuşma ayarlarını başlarken almıştır; `attach` seçenek kabul etmez.
            if case .attach(let job) = launch { return ["-l", "-i", "-c", "command claude attach \(quoted(job)); exec \(quoted(shell)) -l -i"] }
            let settings = settingsPath.map { " --settings \(quoted($0))" } ?? ""
            let conversation = switch launch {
            case .fresh(let id): " --session-id \(quoted(id))"
            case .resume(let id): " --resume \(quoted(id))"
            case .plain, .attach: ""
            }
            let mcp = mcpConfigPath.map { " --mcp-config \(quoted($0))" } ?? ""
            // İstem tek bir argüman olarak geçer; "-" ile başlarsa seçenek sanılmasın diye başına boşluk konur.
            let first = prompt.map { " \(quoted($0.hasPrefix("-") ? " " + $0 : $0))" } ?? ""
            return ["-l", "-i", "-c", "command claude\(settings)\(mcp)\(conversation)\(first); exec \(quoted(shell)) -l -i"]
        }
    }

    private static func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
