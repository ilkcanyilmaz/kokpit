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
}
