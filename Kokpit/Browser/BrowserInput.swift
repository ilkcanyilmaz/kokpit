import AppKit
import WebKit

/// Sayfaya kullanıcının eliyle yapılmış gibi ulaşan (`isTrusted`) girdiler. Olaylar doğrudan sayfanın görünümüne verilir:
/// imleç oynamaz, pencere öne gelmez, kullanıcının yazdığı yerin odağı değişmez.
extension BrowserController {
    /// CSS pikselini pencere koordinatına çevirir; panelde küçültülmüş sayfada da doğrudur.
    private func windowPoint(_ point: NSPoint) -> NSPoint { webView.convert(point, to: nil) }

    /// Hareket, basma ve bırakma. WebKit üzerine gelmeyi yalnızca odaktaki pencerede iletir; kullanıcı başka yerde çalışırken o
    /// adım betikle yapılır, basma ve bırakma yine gerçektir.
    func tap(at point: NSPoint) async {
        if webView.window?.isKeyWindow == true, let area = webView.trackingAreas.first(where: { $0.options.contains(.mouseMoved) }), let owner = area.owner as? NSObject,
           owner.responds(to: #selector(NSResponder.mouseMoved(with:))), let event = mouseEvent(.mouseMoved, at: point) {
            owner.perform(#selector(NSResponder.mouseMoved(with:)), with: event)
        } else {
            await hover(at: point)
        }
        try? await Task.sleep(for: .milliseconds(40))
        guard let down = mouseEvent(.leftMouseDown, at: point) else { return }
        webView.mouseDown(with: down)
        try? await Task.sleep(for: .milliseconds(40))
        if let up = mouseEvent(.leftMouseUp, at: point) { webView.mouseUp(with: up) }
    }

    private func mouseEvent(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent? {
        NSEvent.mouseEvent(with: type, location: windowPoint(point), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: webView.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: type == .mouseMoved ? 0 : 1,
                           pressure: type == .leftMouseDown ? 1 : 0)
    }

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
