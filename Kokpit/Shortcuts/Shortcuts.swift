import AppKit
import SwiftUI

/// Komutların kısayolları. Kullanıcının değiştirdikleri `~/.config/kokpit/kokpit.json` dosyasının
/// `shortcuts.bindings` alanında durur; dosya elle de düzenlenebilir:
///
///     { "shortcuts": { "bindings": { "relaunch": "cmd+shift+p", "showHideKokpit": "option+space", "toggleGit": null } } }
///
/// Dosyada yazmayan komut Kokpit'in kendi kısayolunu kullanır; `null` (ya da `""`, `"none"`) kısayolu kaldırır. Dosyanın
/// başka alanlarına dokunulmaz. Kokpit öne geldikçe dosya yeniden okunur.
@MainActor
@Observable
final class Shortcuts {
    /// Görünümlerin kısayol metinleri için ortak kopya; uygulama bunu kullanır.
    static let shared = Shortcuts(fileURL: defaultFileURL)

    /// `$XDG_CONFIG_HOME/kokpit/kokpit.json`, yoksa `~/.config/kokpit/kokpit.json`.
    nonisolated static var defaultFileURL: URL {
        let environment = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 }
        let base = environment.map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config", directoryHint: .isDirectory)
        return base.appending(path: "kokpit/kokpit.json")
    }

    /// Kısayol olmayan değerler.
    nonisolated private static let unboundWords: Set<String> = ["", "none", "clear", "unbound", "disabled"]

    let fileURL: URL
    /// Dosyada yazan kısayollar. Değeri `nil` olan komutun kısayolu kaldırılmıştır.
    private(set) var overrides: [ShortcutAction: KeyCombo?] = [:]
    /// Dosya okunurken görülen sorunlar: bozuk JSON, bilinmeyen komut, çözülemeyen kısayol.
    private(set) var problems: [String] = []
    /// Ayarlarda yeni kısayol kaydediliyor. Bu sırada sistem geneli kısayol bırakılır ki basılan tuş kaydediciye gelsin.
    var isRecording = false {
        didSet { if isRecording != oldValue { onChange?() } }
    }
    /// Kısayollar değişince (sistem geneli kısayolu yeniden kaydetmek için).
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var fileIsBroken = false
    @ObservationIgnored private var lastRead: Data?
    @ObservationIgnored private var hasRead = false

    init(fileURL: URL) {
        self.fileURL = fileURL
        reload()
    }

    // MARK: Okuma

    func combo(for action: ShortcutAction) -> KeyCombo? {
        if let override = overrides[action] { return override }
        return action.defaultCombo
    }

    /// Kullanıcının seçtiği kısayol yazdığı karakterle çalışır; Kokpit'in kendi kısayollarını macOS klavyeye uydurur.
    func keyboardShortcut(for action: ShortcutAction) -> KeyboardShortcut? {
        combo(for: action)?.keyboardShortcut(localization: isCustomized(action) ? .custom : .automatic)
    }

    /// ⌘1…⌘9 gibi tuşu komutun belirlediği kısayollar için, `key` tuşuyla.
    func keyboardShortcut(for action: ShortcutAction, key: String) -> KeyboardShortcut? {
        guard let combo = combo(for: action) else { return nil }
        return KeyCombo(key, combo.modifiers).keyboardShortcut
    }

    /// Ekranda gösterilen kısayol: `⇧⌘P`. Kısayolu yoksa `nil`.
    func label(for action: ShortcutAction) -> String? {
        guard let combo = combo(for: action) else { return nil }
        if action.takesModifiersOnly {
            return "\(KeyCombo("1", combo.modifiers).label) … \(KeyCombo("9", combo.modifiers).label)"
        }
        return combo.label
    }

    /// Kısayol ipucu; kısayolu yoksa boş.
    func hint(for action: ShortcutAction) -> String { label(for: action) ?? "" }

    /// "Başlık (⌘T)"; kısayolu yoksa yalnızca başlık.
    func titled(_ title: String, _ action: ShortcutAction) -> String {
        label(for: action).map { "\(title) (\($0))" } ?? title
    }

    /// "Başlık  ⌘P" (düğme metni); kısayolu yoksa yalnızca başlık.
    func spaced(_ title: String, _ action: ShortcutAction) -> String {
        label(for: action).map { "\(title)  \($0)" } ?? title
    }

    func isCustomized(_ action: ShortcutAction) -> Bool { overrides[action] != nil }

    /// Aynı kısayolu kullanan öteki komutlar.
    func conflicts(of action: ShortcutAction) -> [ShortcutAction] {
        guard let combo = combo(for: action), !action.takesModifiersOnly else { return [] }
        return ShortcutAction.allCases.filter { $0 != action && !$0.takesModifiersOnly && self.combo(for: $0) == combo }
    }

    // MARK: Değiştirme

    /// `nil`: kısayolu kaldırır.
    func set(_ combo: KeyCombo?, for action: ShortcutAction) {
        var combo = combo
        if action.takesModifiersOnly, let modifiers = combo?.modifiers { combo = KeyCombo("", modifiers) }
        change([action: combo.map { $0.text as Any } ?? NSNull()])
    }

    /// Kokpit'in kendi kısayoluna döner.
    func reset(_ action: ShortcutAction) {
        change([action: nil])
    }

    /// Bilinmeyen komutların satırları (daha yeni bir Kokpit'in yazdıkları gibi) dosyada kalır.
    func resetAll() {
        change(Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, nil) }))
    }

    /// Verilen komutların dosyadaki değerini değiştirir; `nil` satırı siler.
    private func change(_ changes: [ShortcutAction: Any?]) {
        // Elle yapılan değişiklikler kaybolmasın: önce dosya yeniden okunur.
        reload()
        guard !fileIsBroken else { return }
        do {
            guard let data = try write(changes) else { return }
            lastRead = data
            let (parsed, found, _) = Self.parse(data)
            problems = found
            guard parsed != overrides else { return }
            overrides = parsed
            onChange?()
        } catch {
            problems = [String(localized: "Kısayol dosyası yazılamadı: \(error.localizedDescription)")]
        }
    }

    /// Eski "⇧⌘P ile yeniden başlat" ayarı açıksa kısayol dosyaya yazılır ve ayar kapatılır. Dosyada zaten bir
    /// `relaunch` değeri varsa o geçerlidir.
    func migrateRelaunch(from store: WorkspaceStore) {
        guard store.preferences.relaunchShortcut else { return }
        if !isCustomized(.relaunch) { set(KeyCombo("p", [.command, .shift]), for: .relaunch) }
        if isCustomized(.relaunch) { store.preferences.relaunchShortcut = false }
    }

    // MARK: Dosya

    /// Dosyayı yeniden okur; değişmediyse bir şey yapmaz.
    func reload() {
        let data = try? Data(contentsOf: fileURL)
        guard !hasRead || data != lastRead else { return }
        hasRead = true
        lastRead = data
        let (parsed, found, broken) = Self.parse(data)
        fileIsBroken = broken
        problems = found
        if parsed != overrides {
            overrides = parsed
            onChange?()
        }
    }

    /// Dosyanın içeriğinden kısayollar, sorunlar ve dosyanın bozuk olup olmadığı.
    nonisolated static func parse(_ data: Data?) -> (overrides: [ShortcutAction: KeyCombo?], problems: [String], broken: Bool) {
        guard let data, !data.isEmpty else { return ([:], [], false) }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ([:], [String(localized: "Kısayol dosyası okunamadı: geçerli bir JSON değil. Düzeltilene kadar Kokpit kendi kısayollarını kullanır ve dosyaya yazmaz.")], true)
        }
        guard let shortcuts = root["shortcuts"] as? [String: Any], let bindings = shortcuts["bindings"] as? [String: Any] else {
            return ([:], [], false)
        }
        var overrides: [ShortcutAction: KeyCombo?] = [:]
        var problems: [String] = []
        for (name, value) in bindings.sorted(by: { $0.key < $1.key }) {
            guard let action = ShortcutAction(rawValue: name) else {
                problems.append(String(localized: "Bilinmeyen komut: \(name)"))
                continue
            }
            if value is NSNull {
                overrides[action] = .some(nil)
            } else if let text = value as? String {
                if unboundWords.contains(text.trimmingCharacters(in: .whitespaces).lowercased()) {
                    overrides[action] = .some(nil)
                } else if var combo = KeyCombo(parsing: text), combo.isUsable || action.takesModifiersOnly && !combo.modifiers.isEmpty {
                    if action.takesModifiersOnly { combo.key = "" }
                    overrides[action] = .some(combo)
                } else {
                    problems.append(String(localized: "\(name): “\(text)” kısayol olarak anlaşılmadı"))
                }
            } else {
                problems.append(String(localized: "\(name): kısayol metin olarak yazılmalı"))
            }
        }
        return (overrides, problems, false)
    }

    /// Dosyada yalnızca verilen satırları değiştirir; öteki satırlar, anlaşılmayanlar da olduğu gibi kalır. Yazılan içeriği,
    /// değişen bir şey yoksa `nil` döner.
    private func write(_ changes: [ShortcutAction: Any?]) throws -> Data? {
        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: fileURL), !data.isEmpty {
            root = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }
        var shortcuts = root["shortcuts"] as? [String: Any] ?? [:]
        let existing = shortcuts["bindings"] as? [String: Any] ?? [:]
        var bindings = existing
        for (action, value) in changes { bindings[action.rawValue] = value }
        guard !(bindings as NSDictionary).isEqual(to: existing) else { return nil }
        shortcuts["bindings"] = bindings
        root["shortcuts"] = shortcuts
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try Self.save(data, to: fileURL)
        return data
    }

    /// Ayar dosyasını yazar. Dosya bir bağlantıysa (ayarlarını git deposunda tutanlar gibi) bağlantının kendisi değil
    /// gösterdiği dosya yazılır.
    nonisolated static func save(_ data: Data, to url: URL) throws {
        var target = url.resolvingSymlinksInPath()
        // Gösterdiği dosya henüz yoksa bağlantı çözülmeden kalır.
        for _ in 0..<8 {
            guard let next = try? FileManager.default.destinationOfSymbolicLink(atPath: target.path(percentEncoded: false)) else { break }
            target = URL(filePath: next, relativeTo: target.deletingLastPathComponent()).standardizedFileURL
        }
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target, options: .atomic)
    }

    /// Dosyayı varsayılan uygulamada açar; yoksa önce boş bir kısayol listesiyle oluşturur.
    func openFile() {
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try? Self.save(Data("{\n  \"shortcuts\" : {\n    \"bindings\" : {\n\n    }\n  }\n}".utf8), to: fileURL)
        }
        NSWorkspace.shared.open(fileURL)
    }

    func revealFile() {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        } else {
            NSWorkspace.shared.open(fileURL.deletingLastPathComponent().deletingLastPathComponent())
        }
    }
}
