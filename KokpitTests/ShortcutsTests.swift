import AppKit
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

    /// Ayarlardan bir kısayol değiştirmek, dosyadaki anlaşılmayan ve bilinmeyen satırları silmez.
    @Test func anlasilmayanSatirlarKorunur() throws {
        let url = temporaryFile()
        try write(#"{"shortcuts": {"bindings": {"find": "cmd+shft+f", "gelecekKomut": "cmd+j", "toggleGit": "cmd+option+y", "save": 5}}}"#, to: url)
        let shortcuts = Shortcuts(fileURL: url)
        shortcuts.set(KeyCombo("p", [.command, .shift]), for: .relaunch)
        var bindings = try bindings(in: url)
        #expect(bindings["find"] as? String == "cmd+shft+f" && bindings["save"] as? Int == 5)
        #expect(bindings["gelecekKomut"] as? String == "cmd+j")
        #expect(bindings["relaunch"] as? String == "cmd+shift+p" && bindings["toggleGit"] as? String == "cmd+option+y")
        // Uyarılar da kalır; düzeltilen satırınki gider.
        #expect(shortcuts.problems.count == 3)
        shortcuts.set(KeyCombo("f", [.command, .shift]), for: .find)
        #expect(shortcuts.problems.count == 2)

        // Tümünü sıfırlamak yalnızca Kokpit'in bildiği komutları siler.
        shortcuts.resetAll()
        bindings = try self.bindings(in: url)
        #expect(bindings.keys.sorted() == ["gelecekKomut"])
        #expect(shortcuts.overrides.isEmpty)
    }

    /// Ayar dosyası başka yerdeki bir dosyaya bağlantıysa bağlantı kalır, asıl dosya yazılır; henüz olmayan dosya oluşturulur.
    @Test func baglantiOlanDosyaBaglantiKalir() throws {
        let url = temporaryFile()
        let folder = url.deletingLastPathComponent()
        let real = folder.appending(path: "depo/kokpit.json")
        try write(#"{"theme": "dark"}"#, to: real)
        try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: "depo/kokpit.json")
        let shortcuts = Shortcuts(fileURL: url)
        shortcuts.set(nil, for: .newTask)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: url.path) == "depo/kokpit.json")
        #expect(try bindings(in: real)["newTask"] is NSNull)

        let dangling = folder.appending(path: "bos.json")
        try FileManager.default.createSymbolicLink(atPath: dangling.path, withDestinationPath: folder.appending(path: "yeni/ayar.json").path)
        let extensions = Extensions(directory: folder.appending(path: "extensions"), configURL: dangling)
        extensions.setEnabled(true, for: "ornek")
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: dangling.path)) != nil)
        #expect(Extensions.parse(try Data(contentsOf: folder.appending(path: "yeni/ayar.json"))).enabled == ["ornek"])
    }

    /// Kullanıcının seçtiği kısayol yazdığı karakterle çalışır; Kokpit'in kendi kısayollarını macOS klavyeye uydurur.
    @Test func secilenKisayolKlavyeyeCevrilmez() throws {
        let shortcuts = Shortcuts(fileURL: temporaryFile())
        func localization(_ action: ShortcutAction) throws -> String {
            try String(describing: #require(shortcuts.keyboardShortcut(for: action)).localization)
        }
        #expect(String(describing: KeyboardShortcut.Localization.custom) != String(describing: KeyboardShortcut.Localization.automatic))
        #expect(try localization(.toggleComment) == String(describing: KeyboardShortcut.Localization.automatic))
        shortcuts.set(KeyCombo("."), for: .toggleGit)
        #expect(try localization(.toggleGit) == String(describing: KeyboardShortcut.Localization.custom))
        #expect(shortcuts.keyboardShortcut(for: .toggleGit)?.key == ".")
    }

    /// macOS menüleri ⌘ı'yı çalıştırmaz: kayıtta kabul edilmez. ⌥ ile ve sistem geneli kısayolda çalışır.
    @Test func calismayanKisayolKaydedilmez() {
        #expect(!KeyCombo("ı").canBeRecorded(for: .toggleGit))
        #expect(!KeyCombo("ı", [.command, .shift]).canBeRecorded(for: .toggleGit))
        #expect(KeyCombo("ı", [.command, .option]).canBeRecorded(for: .toggleGit))
        #expect(KeyCombo("ı").canBeRecorded(for: .showHideKokpit))
        #expect(KeyCombo(".").canBeRecorded(for: .toggleGit) && !KeyCombo("p", [.shift]).canBeRecorded(for: .toggleGit))
        #expect(KeyCombo("5").canBeRecorded(for: .switchAccountByNumber) && !KeyCombo("5", [.shift]).canBeRecorded(for: .switchAccountByNumber))
    }

    /// Kayıt yalnızca başladığı pencerenin tuşunu alır; başka pencerede yazılan tuş oraya gider ve kaydı bitirir.
    @Test func kayitBaskaPencereninTusunuAlmaz() throws {
        func window() -> NSWindow {
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            return window
        }
        func press(_ character: String, _ code: Int, _ flags: NSEvent.ModifierFlags, in window: NSWindow) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                                          context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: UInt16(code)))
        }
        let settings = window(), main = window()
        let shortcuts = Shortcuts(fileURL: temporaryFile())
        let recorder = ShortcutRecorder(shortcuts: shortcuts)
        defer { recorder.stop() }

        recorder.start(.toggleGit, in: settings)
        #expect(recorder.action == .toggleGit && shortcuts.isRecording)
        let paste = try press("v", kVK_ANSI_V, .command, in: main)
        #expect(recorder.handle(paste) === paste)
        #expect(recorder.action == nil && !shortcuts.isRecording && !shortcuts.isCustomized(.toggleGit))

        // Ayarlar penceresi odağı kaybedince de biter.
        recorder.start(.toggleGit, in: settings)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: settings)
        #expect(recorder.action == nil && !shortcuts.isRecording)

        // Kendi penceresindeki tuş kaydedilir ve başka yere gitmez.
        recorder.start(.toggleGit, in: settings)
        #expect(recorder.handle(try press("", kVK_F5, .command, in: settings)) == nil)
        #expect(shortcuts.combo(for: .toggleGit) == KeyCombo("f5") && recorder.action == nil)
        recorder.start(.toggleGit, in: settings)
        #expect(recorder.handle(try press("\u{1B}", kVK_Escape, [], in: settings)) == nil)
        #expect(recorder.action == nil && shortcuts.combo(for: .toggleGit) == KeyCombo("f5"))
    }
}
