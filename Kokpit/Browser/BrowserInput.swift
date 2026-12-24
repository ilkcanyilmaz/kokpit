import AppKit
import WebKit

/// Sayfaya kullanıcının eliyle yapılmış gibi ulaşan (`isTrusted`) girdiler. Olaylar doğrudan sayfanın görünümüne verilir:
/// imleç oynamaz, pencere öne gelmez, kullanıcının yazdığı yerin odağı değişmez.
extension BrowserController {
    /// CSS pikselini pencere koordinatına çevirir; panelde küçültülmüş sayfada da doğrudur.
    private func windowPoint(_ point: NSPoint) -> NSPoint { webView.convert(point, to: nil) }

    func sendWheel(_ direction: String, amount: Double, at point: NSPoint) {
        let steps = Int32(min(amount, 20_000)), vertical = direction == "down" ? -steps : direction == "up" ? steps : 0
        let horizontal = direction == "right" ? -steps : direction == "left" ? steps : 0
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: vertical, wheel2: horizontal, wheel3: 0) else { return }
        // Penceresi olmayan olayda konum olduğu gibi okunur; WebKit onu pencere koordinatı sayar. CGEvent'te y ekranın üstündendir.
        let location = windowPoint(point)
        event.location = CGPoint(x: location.x, y: (NSScreen.screens.first?.frame.height ?? 0) - location.y)
        if let event = NSEvent(cgEvent: event) { webView.scrollWheel(with: event) }
    }
}
