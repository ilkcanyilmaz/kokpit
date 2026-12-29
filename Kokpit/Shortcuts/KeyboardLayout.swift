import AppKit
import Carbon.HIToolbox

/// Bir klavye düzeninde hangi tuşun hangi karakteri verdiği. Sistem geneli kısayol tuşun yerine göre kaydedilir; aynı
/// karakter Türkçe Q, Türkçe F ve ABD klavyelerinde başka tuşlardadır.
@MainActor
struct KeyboardLayout {
    private let data: Data

    private init?(_ source: TISInputSource?) {
        guard let source, let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
    }

    /// `com.apple.keylayout.Turkish-QWERTY-PC` gibi; etkin olması gerekmez.
    init?(id: String) {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        self.init((TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])?.first)
    }

    /// Kullanıcının seçili düzeni.
    static var current: KeyboardLayout? { KeyboardLayout(TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()) }
    /// Kiril gibi Latin harfi olmayan bir düzen seçiliyken kısayolların kullandığı düzen.
    static var latin: KeyboardLayout? { KeyboardLayout(TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()) }

    /// Karakteri değiştirici olmadan veren tuş; yoksa `nil`. Sayı takımı sayılmaz.
    func keyCode(for character: String) -> UInt32? {
        let wanted = character.lowercased()
        // ABD klavyesindeki tuşlar 0…50 arasındadır; sonrası sayı takımı, işlev ve ok tuşlarıdır.
        return (0...UInt32(kVK_ANSI_Grave)).first { self.character(at: $0) == wanted }
    }

    private func character(at code: UInt32) -> String? {
        data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var deadKeys: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                        OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters)
            guard status == noErr, length > 0 else { return nil }
            return String(utf16CodeUnits: characters, count: length).lowercased()
        }
    }
}
