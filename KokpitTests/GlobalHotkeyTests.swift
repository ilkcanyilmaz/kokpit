import Carbon.HIToolbox
import Foundation
import Testing
@testable import Kokpit

/// Kokpit'i her uygulamadan gösterip gizleyen kısayol.
@MainActor
struct GlobalHotkeyTests {
    /// Öndeyken ve penceresi görünürken gizler; arkadaysa, gizliyse ya da penceresi kapalı/küçültülmüşse öne getirir.
    @Test func kisayolOndeyseGizlerDegilseGetirir() {
        #expect(WindowVisibility.action(isActive: true, isHidden: false, hasVisibleWindow: true) == .hide)
        #expect(WindowVisibility.action(isActive: false, isHidden: false, hasVisibleWindow: true) == .show)
        #expect(WindowVisibility.action(isActive: true, isHidden: true, hasVisibleWindow: true) == .show)
        #expect(WindowVisibility.action(isActive: true, isHidden: false, hasVisibleWindow: false) == .show)
    }

    /// Kısayol, karakterin seçili klavyede durduğu tuşa kaydedilir; ABD klavyesindeki yerine değil.
    @Test func kisayolKlavyeDuzenindekiTusaKaydedilir() throws {
        func code(_ key: String, _ layout: String) throws -> Int? {
            let layout = try #require(KeyboardLayout(id: "com.apple.keylayout.\(layout)"), "\(layout)")
            return KeyCombo(key, [.option, .command]).carbonKeyCode(in: [layout]).map(Int.init)
        }
        #expect(try code(".", "US") == kVK_ANSI_Period)
        #expect(try code("p", "US") == kVK_ANSI_P)
        // Türkçe Q: ABD klavyesinin nokta tuşu "ç", I tuşu "ı" yazar.
        #expect(try code(".", "Turkish-QWERTY-PC") == kVK_ANSI_Slash)
        #expect(try code("ç", "Turkish-QWERTY-PC") == kVK_ANSI_Period)
        #expect(try code("ı", "Turkish-QWERTY-PC") == kVK_ANSI_I)
        #expect(try code("i", "Turkish-QWERTY-PC") == kVK_ANSI_Quote)
        #expect(try code("p", "Turkish-QWERTY-PC") == kVK_ANSI_P)
        // Almancada Y ile Z yer değiştirir, "ö" kaydedilebilir.
        #expect(try code("y", "German") == kVK_ANSI_Z)
        #expect(try code("ö", "German") == kVK_ANSI_Semicolon)
        // Adlı tuşlar her düzende aynı yerdedir; seçili düzende olmayan karakter ABD klavyesindeki yerine düşer.
        #expect(try code("space", "Turkish-QWERTY-PC") == kVK_Space)
        #expect(try code("p", "Russian") == kVK_ANSI_P)
        #expect(KeyCombo("ö").carbonKeyCode(in: []) == nil)
    }
}
