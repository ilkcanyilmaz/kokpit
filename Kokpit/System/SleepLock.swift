import Foundation
import Observation

/// Mac'in uykusunu tamamen kapatan sistem ayarı: `pmset -a disablesleep 1`. Açıkken Mac boşta kalınca da kapak
/// kapanınca da uyumaz; ekran yine kararabilir. Ayar sistemindir: ⌃⌥⌘U kısayolu (Uyku Kilidi servisi) ya da
/// başka bir araç değiştirse de Kokpit birkaç saniyede görür, çünkü durum `pmset -g` çıktısından düzenli okunur.
///
/// Değiştirmek yönetici yetkisi ister. Önce `sudo -n` denenir (Uyku Kilidi kurulumu yalnızca bu iki komuta parolasız
/// izin verir); olmazsa macOS'un kendi yönetici parolası penceresi açılır.
@MainActor @Observable
final class SleepLock {
    struct Tools: Sendable {
        var pmset = "/usr/bin/pmset"
        var sudo = "/usr/bin/sudo"
        var osascript = "/usr/bin/osascript"
    }

    /// `true`: Mac hiç uyumaz. `nil`: henüz okunmadı ya da okunamadı.
    private(set) var isOn: Bool?
    private(set) var isChanging = false
    /// Son değiştirme denemesi başarısızsa nedeni; kullanıcıya gösterilir.
    var failure: String?

    static let interval: Duration = .seconds(3)
    private let tools: Tools
    private var loop: Task<Void, Never>?

    init(tools: Tools = Tools()) {
        self.tools = tools
    }

    /// Durumu düzenli okur. Kısayolla yapılan değişiklik en geç `interval` sonra görünür.
    func start() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    func refresh() async {
        let pmset = tools.pmset
        let output = await Task.detached { Self.run(pmset, ["-g"]) }.value
        // Değiştirme sürerken eski değer yazılıp düğme geri sıçramasın.
        guard !isChanging else { return }
        isOn = output.flatMap { Self.parse($0.output) }
    }

    /// Ayarı `on` yapar. İptal ya da hata olursa ayar olduğu gibi kalır ve `failure` dolar; aynı metin, telefona Türkçe
    /// gönderilebilsin diye çevrilmeden döner.
    /// `allowsPrompt` yanlışsa (telefondan gelen istek) yalnızca parolasız izin denenir: Mac'in başında kimse
    /// yokken ekranda parola penceresi açılıp beklemesin.
    @discardableResult
    func set(_ on: Bool, allowsPrompt: Bool = true) async -> LocalizedStringResource? {
        guard !isChanging else { return "Ayar şu an değiştiriliyor; biraz sonra yeniden dene." }
        isChanging = true
        failure = nil
        let tools = tools
        let value = on ? "1" : "0"
        var outcome = await Task.detached { () -> LocalizedStringResource? in
            if let direct = Self.run(tools.sudo, ["-n", tools.pmset, "-a", "disablesleep", value]), direct.status == 0 { return nil }
            guard allowsPrompt else { return "Mac'te bu ayar için parolasız izin tanımlı değil. Ayarı Mac'ten değiştir; macOS parolanı sorar." }
            let prompt = String(localized: "Kokpit, Mac'in uyku ayarını değiştirmek istiyor.")
            let script = "do shell script \"\(tools.pmset) -a disablesleep \(value)\" with prompt \"\(prompt)\" with administrator privileges"
            guard let prompted = Self.run(tools.osascript, ["-e", script]) else { return "Yönetici yetkisi istenemedi." }
            if prompted.status == 0 { return nil }
            // -128: kullanıcı parola penceresini kapattı.
            return prompted.error.contains("-128") ? "İptal edildi; ayar değişmedi." : "Ayar değiştirilemedi: \(prompted.error.trimmingCharacters(in: .whitespacesAndNewlines))"
        }.value
        isChanging = false
        await refresh()
        if outcome == nil, isOn != on { outcome = "Komut çalıştı ama ayar değişmedi görünüyor." }
        failure = outcome.map { String(localized: $0) }
        return outcome
    }

    /// Mac'i hemen uyutur (`pmset sleepnow`; yönetici yetkisi istemez). "Hep uyanık" açıkken sistem uyumaz.
    nonisolated static func sleepNow(pmset: String = Tools().pmset) {
        Task.detached { _ = run(pmset, ["sleepnow"]) }
    }

    /// `pmset -g` çıktısındaki "SleepDisabled 0/1" satırı.
    nonisolated static func parse(_ output: String) -> Bool? {
        for line in output.split(separator: "\n") {
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.first == "SleepDisabled", parts.count >= 2 { return parts[1] == "1" }
        }
        return nil
    }

    private nonisolated static func run(_ path: String, _ arguments: [String]) -> (status: Int32, output: String, error: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        do { try process.run() } catch { return nil }
        let output = out.fileHandleForReading.readDataToEndOfFile()
        let error = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self), String(decoding: error, as: UTF8.self))
    }
}
