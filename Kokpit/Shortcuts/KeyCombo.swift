import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Bir tuş ve değiştirici tuşları. Dosyada `cmd+shift+p` gibi yazılır; ekranda `⇧⌘P` gibi gösterilir.
struct KeyCombo: Hashable, Sendable {
    struct Modifiers: OptionSet, Hashable, Sendable {
        let rawValue: Int
        static let control = Modifiers(rawValue: 1 << 0)
        static let option = Modifiers(rawValue: 1 << 1)
        static let shift = Modifiers(rawValue: 1 << 2)
        static let command = Modifiers(rawValue: 1 << 3)
    }

    /// Tek karakter (`p`, `/`, `+`) ya da adlı tuş (`space`, `return`, `f5`). Hep küçük harf. Boşsa yalnızca
    /// değiştiriciler anlamlıdır (⌘1…⌘9 gibi tuşu komutun belirlediği kısayollar).
    var key: String
    var modifiers: Modifiers

    init(_ key: String, _ modifiers: Modifiers = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    /// Adlı tuşlar: dosyadaki adı, ekrandaki işareti, menü karşılığı ve Carbon tuş kodu.
    private struct Named {
        let glyph: String
        let equivalent: KeyEquivalent
        let code: Int
    }

    private static let named: [String: Named] = {
        var keys: [String: Named] = [
            "space": Named(glyph: "Space", equivalent: .space, code: kVK_Space),
            "return": Named(glyph: "↩", equivalent: .return, code: kVK_Return),
            "tab": Named(glyph: "⇥", equivalent: .tab, code: kVK_Tab),
            "escape": Named(glyph: "⎋", equivalent: .escape, code: kVK_Escape),
            "delete": Named(glyph: "⌫", equivalent: .delete, code: kVK_Delete),
            "forwarddelete": Named(glyph: "⌦", equivalent: .deleteForward, code: kVK_ForwardDelete),
            "up": Named(glyph: "↑", equivalent: .upArrow, code: kVK_UpArrow),
            "down": Named(glyph: "↓", equivalent: .downArrow, code: kVK_DownArrow),
            "left": Named(glyph: "←", equivalent: .leftArrow, code: kVK_LeftArrow),
            "right": Named(glyph: "→", equivalent: .rightArrow, code: kVK_RightArrow),
            "home": Named(glyph: "↖", equivalent: .home, code: kVK_Home),
            "end": Named(glyph: "↘", equivalent: .end, code: kVK_End),
            "pageup": Named(glyph: "⇞", equivalent: .pageUp, code: kVK_PageUp),
            "pagedown": Named(glyph: "⇟", equivalent: .pageDown, code: kVK_PageDown),
        ]
        let functionCodes = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                             kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (index, code) in functionCodes.enumerated() {
            let scalar = UnicodeScalar(NSF1FunctionKey + index).map(Character.init) ?? " "
            keys["f\(index + 1)"] = Named(glyph: "F\(index + 1)", equivalent: KeyEquivalent(scalar), code: code)
        }
        return keys
    }()

    /// Dosyada da kabul edilen eş adlar.
    private static let aliases = ["enter": "return", "esc": "escape", "backspace": "delete", "plus": "+", "minus": "-",
                                  "comma": ",", "period": ".", "slash": "/", "backslash": "\\", "uparrow": "up",
                                  "downarrow": "down", "leftarrow": "left", "rightarrow": "right"]

    private static let modifierNames: [String: Modifiers] = [
        "cmd": .command, "command": .command, "⌘": .command,
        "shift": .shift, "⇧": .shift,
        "opt": .option, "option": .option, "alt": .option, "⌥": .option,
        "ctrl": .control, "control": .control, "⌃": .control,
    ]

    /// `cmd+shift+p`, `option+space`, `ctrl+opt+cmd+f5`, `cmd++` gibi bir metni çözer. Sırası önemsizdir; büyük-küçük
    /// harf ayrılmaz. Yalnızca değiştiriciden oluşan metin (`cmd`) tuşsuz bir kısayol verir.
    init?(parsing text: String) {
        var rest = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !rest.isEmpty else { return nil }
        var key = ""
        // Sondaki "+" tuşun kendisidir: `cmd++`.
        if rest == "+" || rest.hasSuffix("++") {
            key = "+"
            rest = String(rest.dropLast(rest == "+" ? 1 : 2))
        }
        var modifiers: Modifiers = []
        let parts = rest.isEmpty ? [] : rest.split(separator: "+", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        for part in parts {
            if let modifier = Self.modifierNames[part] {
                modifiers.insert(modifier)
                continue
            }
            guard key.isEmpty, !part.isEmpty else { return nil }
            let name = Self.aliases[part] ?? part
            guard name.count == 1 || Self.named[name] != nil else { return nil }
            key = name
        }
        guard !key.isEmpty || !modifiers.isEmpty else { return nil }
        self.init(key, modifiers)
    }

    /// Dosyaya yazılan biçim: `cmd+shift+p`.
    var text: String {
        var parts: [String] = []
        if modifiers.contains(.command) { parts.append("cmd") }
        if modifiers.contains(.shift) { parts.append("shift") }
        if modifiers.contains(.option) { parts.append("option") }
        if modifiers.contains(.control) { parts.append("ctrl") }
        if !key.isEmpty { parts.append(key == "+" ? "plus" : key) }
        return parts.joined(separator: "+")
    }

    /// Ekranda gösterilen biçim: `⇧⌘P`. Değiştiriciler macOS menülerindeki sırayla yazılır.
    var label: String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        if let named = Self.named[key] {
            result += named.glyph
        } else {
            result += key == "-" ? "−" : key.uppercased()
        }
        return result
    }

    /// Kısayol terminalde yazmayı engellemesin diye ⌘, ⌃ ya da ⌥ ile ya da bir işlev tuşuyla başlamalı.
    var isUsable: Bool {
        !modifiers.isDisjoint(with: [.command, .control, .option]) || key.hasPrefix("f") && Self.named[key] != nil
    }

    /// Kısayol komuta verilebilir mi. Terminalde yazılan tuşlar kısayol yapılmaz. macOS menüleri ⌘ı'yı (`\u{131}`) hiçbir klavyede
    /// çalıştırmaz (⌥ ile çalıştırır); sistem geneli kısayolda bu sınır yoktur.
    func canBeRecorded(for action: ShortcutAction) -> Bool {
        if action.takesModifiersOnly { return !modifiers.isDisjoint(with: [.command, .control, .option]) }
        return isUsable && (action.isSystemWide || key != "\u{131}" || modifiers.contains(.option))
    }

    var keyboardShortcut: KeyboardShortcut? { keyboardShortcut(localization: .automatic) }

    /// `.automatic`: macOS karakteri ABD klavyesindeki yerine göre seçili düzene çevirir; Türkçe Q'da ⌘. menüde ⌘ç olur.
    /// `.custom`: karakter olduğu gibi kalır.
    func keyboardShortcut(localization: KeyboardShortcut.Localization) -> KeyboardShortcut? {
        let equivalent: KeyEquivalent
        if let named = Self.named[key] {
            equivalent = named.equivalent
        } else if let character = key.first, key.count == 1 {
            equivalent = KeyEquivalent(character)
        } else {
            return nil
        }
        return KeyboardShortcut(equivalent, modifiers: eventModifiers, localization: localization)
    }

    var eventModifiers: SwiftUI.EventModifiers {
        var result: SwiftUI.EventModifiers = []
        if modifiers.contains(.command) { result.insert(.command) }
        if modifiers.contains(.shift) { result.insert(.shift) }
        if modifiers.contains(.option) { result.insert(.option) }
        if modifiers.contains(.control) { result.insert(.control) }
        return result
    }

    /// Sistem geneli kısayol için tuşun kodu, yani klavyedeki yeri: karakteri seçili düzende veren tuş. O düzende yoksa
    /// Latin düzendeki, orada da yoksa ABD klavyesindeki yeri.
    @MainActor var carbonKeyCode: UInt32? { carbonKeyCode(in: [KeyboardLayout.current, KeyboardLayout.latin].compactMap(\.self)) }

    @MainActor func carbonKeyCode(in layouts: [KeyboardLayout]) -> UInt32? {
        if let named = Self.named[key] { return UInt32(named.code) }
        for layout in layouts { if let code = layout.keyCode(for: key) { return code } }
        return Self.characterCodes[key].map(UInt32.init)
    }

    var carbonModifiers: UInt32 {
        var result = 0
        if modifiers.contains(.command) { result |= cmdKey }
        if modifiers.contains(.shift) { result |= shiftKey }
        if modifiers.contains(.option) { result |= optionKey }
        if modifiers.contains(.control) { result |= controlKey }
        return UInt32(result)
    }

    private static let characterCodes: [String: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
        "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
        "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
        "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
        "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
        "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
        ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period,
        "/": kVK_ANSI_Slash, "\\": kVK_ANSI_Backslash, "`": kVK_ANSI_Grave,
    ]

    /// Basılan tuştan kısayol. Karakter, değiştiriciler uygulanmadan alınır (⌥ ile başka harf çıkan klavyelerde de
    /// tuşun kendisi kaydedilir). Yalnızca değiştirici tuşa basıldıysa `nil`.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers: Modifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if let name = Self.named.first(where: { $0.value.code == Int(event.keyCode) })?.key {
            self.init(name, modifiers)
            return
        }
        guard let character = event.characters(byApplyingModifiers: [])?.lowercased(), character.count == 1,
              let scalar = character.unicodeScalars.first, !CharacterSet.controlCharacters.contains(scalar) else { return nil }
        self.init(character, modifiers)
    }
}
