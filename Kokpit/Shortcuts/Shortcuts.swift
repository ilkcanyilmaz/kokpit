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

    func keyboardShortcut(for action: ShortcutAction) -> KeyboardShortcut? {
        combo(for: action)?.keyboardShortcut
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
        change { $0[action] = .some(combo) }
    }

    /// Kokpit'in kendi kısayoluna döner.
    func reset(_ action: ShortcutAction) {
        change { $0.removeValue(forKey: action) }
    }

    func resetAll() {
        change { $0.removeAll() }
    }

    private func change(_ update: (inout [ShortcutAction: KeyCombo?]) -> Void) {
        // Elle yapılan değişiklikler kaybolmasın: önce dosya yeniden okunur.
        reload()
        guard !fileIsBroken else { return }
        var next = overrides
        update(&next)
        guard next != overrides else { return }
        do {
            try write(next)
            overrides = next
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

    private func write(_ next: [ShortcutAction: KeyCombo?]) throws {
        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: fileURL), !data.isEmpty {
            root = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }
        var shortcuts = root["shortcuts"] as? [String: Any] ?? [:]
        var bindings: [String: Any] = [:]
        for (action, combo) in next {
            bindings[action.rawValue] = combo.map { $0.text as Any } ?? NSNull()
        }
        shortcuts["bindings"] = bindings
        root["shortcuts"] = shortcuts
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
        lastRead = data
    }

    /// Dosyayı varsayılan uygulamada açar; yoksa önce boş bir kısayol listesiyle oluşturur.
    func openFile() {
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try? write(overrides)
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
