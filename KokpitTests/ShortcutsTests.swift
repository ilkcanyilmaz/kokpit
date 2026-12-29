import Carbon.HIToolbox
import Foundation
import SwiftUI
import Testing
@testable import Kokpit

/// Değiştirilebilen kısayollar ve kısayol dosyası.
@MainActor
struct ShortcutsTests {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/kokpit.json")
    }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func bindings(in url: URL) throws -> [String: Any] {
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let shortcuts = try #require(root["shortcuts"] as? [String: Any])
        return try #require(shortcuts["bindings"] as? [String: Any])
    }

    /// Dosyadaki metin sırasından ve büyük harften bağımsız çözülür; ekranda macOS menülerindeki gibi yazılır.
    @Test func kisayolMetniCozulurVeYazilir() throws {
        let relaunch = try #require(KeyCombo(parsing: "Shift+CMD+p"))
        #expect(relaunch == KeyCombo("p", [.command, .shift]))
        #expect(relaunch.label == "⇧⌘P")
        #expect(relaunch.text == "cmd+shift+p")
        #expect(KeyCombo(parsing: relaunch.text) == relaunch)

        let space = try #require(KeyCombo(parsing: "option+space"))
        #expect(space.label == "⌥Space")
        #expect(space.carbonKeyCode == UInt32(kVK_Space))
        #expect(space.carbonModifiers == UInt32(optionKey))

        #expect(KeyCombo(parsing: "cmd++") == KeyCombo("+"))
        #expect(KeyCombo(parsing: "cmd+plus") == KeyCombo("+"))
        #expect(KeyCombo(parsing: "⌃+⌥+cmd+F5") == KeyCombo("f5", [.control, .option, .command]))
        #expect(KeyCombo(parsing: "cmd+enter") == KeyCombo("return"))
        #expect(KeyCombo("return", [.command, .shift]).label == "⇧⌘↩")
        #expect(KeyCombo("-").label == "⌘−")
        #expect(KeyCombo(parsing: "cmd+foo") == nil)
        #expect(KeyCombo(parsing: "cmd+p+q") == nil)
        #expect(KeyCombo(parsing: "cmd+") == nil)
        #expect(KeyCombo(parsing: "") == nil)
    }

    /// Terminalde yazılan tuşlar kısayol olamaz: ⌘, ⌃ ya da ⌥ gerekir; işlev tuşları tek başına olabilir.
    @Test func kisayolDegistiriciIster() {
        #expect(!KeyCombo("p", []).isUsable)
        #expect(!KeyCombo("p", [.shift]).isUsable)
        #expect(KeyCombo("p", [.option]).isUsable)
        #expect(KeyCombo("f5", []).isUsable)
        #expect(KeyCombo("p").keyboardShortcut == KeyboardShortcut("p", modifiers: .command))
    }

    /// Dosya yoksa Kokpit'in kendi kısayolları geçerlidir; yeniden başlat ve göster-gizle kısayolsuz başlar.
    @Test func dosyaYoksaVarsayilanlarGecerli() {
        let shortcuts = Shortcuts(fileURL: temporaryFile())
        #expect(shortcuts.combo(for: .newClaudeTab) == KeyCombo("t"))
        #expect(shortcuts.label(for: .newTerminalTab) == "⌥⌘T")
        #expect(shortcuts.combo(for: .relaunch) == nil)
        #expect(shortcuts.combo(for: .showHideKokpit) == nil)
        #expect(shortcuts.hint(for: .relaunch).isEmpty)
        #expect(shortcuts.problems.isEmpty)
        #expect(shortcuts.label(for: .switchAccountByNumber) == "⌘1 … ⌘9")
    }

    /// Varsayılan kısayollar birbiriyle çakışmaz.
    @Test func varsayilanKisayollarCakismaz() {
        let shortcuts = Shortcuts(fileURL: temporaryFile())
        for action in ShortcutAction.allCases {
            #expect(shortcuts.conflicts(of: action).isEmpty, "\(action)")
        }
    }

    /// Dosyadaki kısayol varsayılanın yerine geçer, `null` kısayolu kaldırır; anlaşılmayan satırlar bildirilir.
    @Test func dosyadakiKisayollarOkunur() throws {
        let url = temporaryFile()
        try write(#"""
        {"theme": "dark", "shortcuts": {"bindings": {
            "relaunch": "cmd+shift+p", "toggleGit": null, "toggleDesign": "none",
            "switchAccountByNumber": "ctrl+cmd", "notACommand": "cmd+x", "find": "zzz", "save": "s"
        }}}
        """#, to: url)
        let shortcuts = Shortcuts(fileURL: url)
        #expect(shortcuts.combo(for: .relaunch) == KeyCombo("p", [.command, .shift]))
        #expect(shortcuts.combo(for: .toggleGit) == nil)
        #expect(shortcuts.combo(for: .toggleDesign) == nil)
        #expect(shortcuts.label(for: .switchAccountByNumber) == "⌃⌘1 … ⌃⌘9")
        #expect(shortcuts.keyboardShortcut(for: .switchAccountByNumber, key: "3") == KeyboardShortcut("3", modifiers: [.command, .control]))
        // Anlaşılmayan değerlerde varsayılan kalır.
        #expect(shortcuts.combo(for: .find) == KeyCombo("f"))
        #expect(shortcuts.combo(for: .save) == KeyCombo("s"))
        #expect(shortcuts.problems.count == 3)
        #expect(shortcuts.isCustomized(.toggleGit) && !shortcuts.isCustomized(.find))
    }

    /// Ayarlardan yapılan değişiklik dosyaya yazılır; dosyanın başka alanları korunur.
    @Test func degisiklikDosyayaYazilirVeBaskaAlanlarKorunur() throws {
        let url = temporaryFile()
        try write(#"{"theme": "dark", "shortcuts": {"showHints": true, "bindings": {"toggleGit": null}}}"#, to: url)
        let shortcuts = Shortcuts(fileURL: url)
        var changes = 0
        shortcuts.onChange = { changes += 1 }
        shortcuts.set(KeyCombo("space", [.option]), for: .showHideKokpit)
        shortcuts.set(nil, for: .newTask)
        #expect(changes == 2)
        var bindings = try bindings(in: url)
        #expect(bindings["showHideKokpit"] as? String == "option+space")
        #expect(bindings["newTask"] is NSNull)
        #expect(bindings["toggleGit"] is NSNull)
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(root["theme"] as? String == "dark")
        #expect((root["shortcuts"] as? [String: Any])?["showHints"] as? Bool == true)

        shortcuts.reset(.toggleGit)
        bindings = try self.bindings(in: url)
        #expect(bindings["toggleGit"] == nil)
        #expect(shortcuts.combo(for: .toggleGit) == KeyCombo("y"))

        // Yeniden açılınca aynı kısayollar gelir.
        let reopened = Shortcuts(fileURL: url)
        #expect(reopened.combo(for: .showHideKokpit) == KeyCombo("space", [.option]))
        #expect(reopened.combo(for: .newTask) == nil)
    }

    /// Elle yapılan değişiklik yeniden okununca görülür; ayarlardan yapılan değişiklik onu silmez.
    @Test func elleDuzenlenenDosyaYenidenOkunur() throws {
        let url = temporaryFile()
        let shortcuts = Shortcuts(fileURL: url)
        try write(#"{"shortcuts": {"bindings": {"relaunch": "cmd+shift+r"}}}"#, to: url)
        shortcuts.reload()
        #expect(shortcuts.combo(for: .relaunch) == KeyCombo("r", [.command, .shift]))
        try write(#"{"shortcuts": {"bindings": {"relaunch": "cmd+shift+r", "toggleFiles": "cmd+option+e"}}}"#, to: url)
        shortcuts.set(KeyCombo("k", [.command, .option]), for: .commandPalette)
        let bindings = try bindings(in: url)
        #expect(bindings["toggleFiles"] as? String == "cmd+option+e")
        #expect(bindings["commandPalette"] as? String == "cmd+option+k")
    }

    /// Bozuk dosya kullanıcının metnini kaybetmesin diye üzerine yazılmaz.
    @Test func bozukDosyayaYazilmaz() throws {
        let url = temporaryFile()
        let text = #"{"shortcuts": {"bindings": {"relaunch": "cmd+shift+p",}}"#
        try write(text, to: url)
        let shortcuts = Shortcuts(fileURL: url)
        #expect(shortcuts.problems.count == 1)
        #expect(shortcuts.combo(for: .relaunch) == nil)
        shortcuts.set(KeyCombo("p", [.command, .shift]), for: .relaunch)
        #expect(try String(contentsOf: url, encoding: .utf8) == text)
    }

    /// Aynı kısayol iki komuta verilirse ikisinde de görülür.
    @Test func cakisanKisayolBulunur() {
        let shortcuts = Shortcuts(fileURL: temporaryFile())
        shortcuts.set(KeyCombo("k"), for: .toggleGit)
        #expect(shortcuts.conflicts(of: .commandPalette) == [.toggleGit])
        #expect(shortcuts.conflicts(of: .toggleGit) == [.commandPalette])
    }

    /// Eski "⇧⌘P ile yeniden başlat" ayarı açıksa kısayol dosyaya taşınır ve ayar kapanır.
    @Test func eskiYenidenBaslatmaAyariTasinir() throws {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json"))
        store.preferences.relaunchShortcut = true
        let url = temporaryFile()
        let shortcuts = Shortcuts(fileURL: url)
        shortcuts.migrateRelaunch(from: store)
        #expect(shortcuts.combo(for: .relaunch) == KeyCombo("p", [.command, .shift]))
        #expect(store.preferences.relaunchShortcut == false)
        #expect(try bindings(in: url)["relaunch"] as? String == "cmd+shift+p")

        // Dosyada zaten bir değer varsa o kalır.
        let other = temporaryFile()
        try write(#"{"shortcuts": {"bindings": {"relaunch": null}}}"#, to: other)
        store.preferences.relaunchShortcut = true
        let kept = Shortcuts(fileURL: other)
        kept.migrateRelaunch(from: store)
        #expect(kept.combo(for: .relaunch) == nil)
        #expect(store.preferences.relaunchShortcut == false)
    }
}
