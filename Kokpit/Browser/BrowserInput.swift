import AppKit
import WebKit

/// Sayfaya kullanıcının eliyle yapılmış gibi ulaşan (`isTrusted`) girdiler. Olaylar doğrudan sayfanın görünümüne verilir:
/// imleç oynamaz, pencere öne gelmez, kullanıcının yazdığı yerin odağı değişmez.
extension BrowserController {
    /// CSS pikselini pencere koordinatına çevirir; panelde küçültülmüş sayfada da doğrudur.
    private func windowPoint(_ point: NSPoint) -> NSPoint { webView.convert(point, to: nil) }

    /// Tek tuş. Alana yazılabilen her karakter gönderilebilir; klavyede karşılığı olmayanın (ş, €) tuş kodu yoktur.
    func sendKey(_ key: String, shift: Bool) {
        let known = Self.keys[key], characters = known?.characters ?? key
        let isUpper = shift || (known == nil && key.count == 1 && key != key.lowercased())
        var flags: NSEvent.ModifierFlags = isUpper ? .shift : []
        if key.hasPrefix("Arrow") { flags.formUnion([.numericPad, .function]) }
        let code = known?.code ?? Self.letters[key.lowercased()] ?? 0x7F
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: webView.window?.windowNumber ?? 0, context: nil, characters: characters,
                                               charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { continue }
            KeyGuard.shared.expect(event)
            if type == .keyDown { webView.send(event) } else { webView.keyUp(with: event) }
        }
    }

    /// Metni klavye girdi yönteminin yaptığı gibi tek parça girer; sayfa gerçek `beforeinput` ve `input` olaylarını alır.
    func insert(_ text: String) {
        ((webView as NSView) as? any NSTextInputClient)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    /// Düzenleme kısayollarının işi. Tuş uygulamaya gönderilseydi Kokpit'in menüsü ve kullanıcının terminali de alabilirdi.
    func sendEdit(_ command: String) {
        let selectors = ["selectAll": #selector(NSText.selectAll(_:)), "copy": #selector(NSText.copy(_:)), "cut": #selector(NSText.cut(_:)), "paste": #selector(NSText.paste(_:))]
        guard let selector = selectors[command], webView.responds(to: selector) else { return }
        webView.perform(selector, with: nil)
    }

    private static let keys: [String: (characters: String, code: UInt16)] = [
        "Enter": ("\r", 36), "Escape": ("\u{1B}", 53), "Backspace": ("\u{7F}", 51), "Delete": ("\u{F728}", 117), " ": (" ", 49),
        "ArrowUp": ("\u{F700}", 126), "ArrowDown": ("\u{F701}", 125), "ArrowLeft": ("\u{F702}", 123), "ArrowRight": ("\u{F703}", 124),
        "Home": ("\u{F729}", 115), "End": ("\u{F72B}", 119), "PageUp": ("\u{F72C}", 116), "PageDown": ("\u{F72D}", 121),
    ]
    private static let letters: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38,
        "k": 40, "n": 45, "m": 46, ".": 47, ",": 43, "-": 27, "/": 44,
    ]

    /// Hareket, basma ve bırakma. WebKit üzerine gelmeyi yalnızca odaktaki pencerede iletir; kullanıcı başka yerde çalışırken o
    /// adım betikle yapılır, basma ve bırakma yine gerçektir.
    func tap(at point: NSPoint) async {
        if webView.window?.isKeyWindow == true, let area = webView.trackingAreas.first(where: { $0.options.contains(.mouseMoved) }), let owner = area.owner as? NSObject,
           owner.responds(to: #selector(NSResponder.mouseMoved(with:))), let event = mouseEvent(.mouseMoved, at: point) {
            MouseButtons.report(0) { _ = owner.perform(#selector(NSResponder.mouseMoved(with:)), with: event) }
        } else {
            await hover(at: point)
        }
        try? await Task.sleep(for: .milliseconds(40))
        guard let down = mouseEvent(.leftMouseDown, at: point) else { return }
        webView.send(down)
        try? await Task.sleep(for: .milliseconds(40))
        if let up = mouseEvent(.leftMouseUp, at: point) { webView.send(up) }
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

/// Sayfanın görünümü. Araçların tıklamasını kullanıcınınkinden ayırır.
final class PageView: WKWebView {
    /// Kullanıcı fareyi bu görünümde basılı tutuyor (ör. metin seçiyor).
    private(set) var isHeldByUser = false
    /// Süren basma bu sayfada başladı. Düğme basılıyken sayfa değişirse basma da bırakma da eski sayfanındır.
    private var isPressOnThisPage = false
    private var lastUserInput: ContinuousClock.Instant?
    /// Son tuşa kullanıcı değil araç bastı.
    private(set) var isLastKeyFromTool = false

    /// Kullanıcı bu sayfaya az önce tıkladı ya da yazdı; sayfanın o anki isteği onun isteği sayılır. Araçların girdisi sayılmaz.
    var wasJustUsedByUser: Bool { (isPressOnThisPage && isHeldByUser) || lastUserInput.map { ContinuousClock.now - $0 < .seconds(5) } ?? false }

    func forgetUserInput() {
        lastUserInput = nil
        isPressOnThisPage = false
    }

    override func mouseUp(with event: NSEvent) {
        if isPressOnThisPage { lastUserInput = .now }
        isPressOnThisPage = false
        super.mouseUp(with: event)
    }

    override func keyDown(with event: NSEvent) {
        lastUserInput = .now
        isLastKeyFromTool = false
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        isHeldByUser = true
        isPressOnThisPage = true
        lastUserInput = .now
        super.mouseDown(with: event)
        // Sürükle bırakta `mouseUp` buraya gelmez; düğmenin kalkması izlenir.
        Task { [weak self] in
            while NSEvent.pressedMouseButtons & 1 == 1 { try? await Task.sleep(for: .milliseconds(20)) }
            self?.isHeldByUser = false
        }
    }

    /// Aracın tuşu, basması ya da bırakması; sayfa gerçek farenin o anki durumunu değil, tıklamanınkini görür.
    func send(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            isLastKeyFromTool = true
            super.keyDown(with: event)
        case .leftMouseDown: MouseButtons.report(1) { super.mouseDown(with: event) }
        default: MouseButtons.report(0) { super.mouseUp(with: event) }
        }
    }

    /// Aynı sayfada iki basma birbirine karışır: kullanıcının seçimi kesilir, sayfa aracın `pointerdown`ını almaz. Kullanıcının
    /// bırakması kısa bir süre beklenir; hâlâ basılıysa `false`.
    func waitForUserRelease() async -> Bool {
        let end = ContinuousClock.now + .seconds(2)
        while isHeldByUser {
            guard ContinuousClock.now < end else { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }
}

/// WebKit basılı düğmeleri olaydan değil `NSEvent.pressedMouseButtons`tan okur. Kullanıcı o sırada başka bir yerde sürüklüyorsa
/// sayfa aracın bırakmasında `pointerup` yerine `pointermove` alır, sonraki tıklamada da `pointerdown`ı kaybeder. Olayda bu
/// bilgiyi taşıyacak bir alan yok; yanıt, olay WebKit'e verilirken değiştirilir.
@MainActor
enum MouseButtons {
    /// Doluyken gerçek farenin yerine bildirilen düğmeler (`NSEvent.pressedMouseButtons` biçiminde).
    static var reported: Int? { willSet { _ = isInstalled } }

    static func report(_ buttons: Int, during send: () -> Void) {
        let previous = reported
        reported = buttons
        defer { reported = previous }
        send()
    }

    private static let isInstalled: Bool = {
        let selector = #selector(getter: NSEvent.pressedMouseButtons)
        guard let method = class_getClassMethod(NSEvent.self, selector) else { return false }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Int
        let original = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        let answer: @convention(block) @Sendable (AnyObject) -> Int = { type in
            if Thread.isMainThread, let buttons = MainActor.assumeIsolated({ reported }) { return buttons }
            return original(type, selector)
        }
        method_setImplementation(method, imp_implementationWithBlock(answer))
        return true
    }()
}

/// Sayfanın işlemediği tuşu WebKit uygulamaya geri verir; tuş o an odakta ne varsa ona (kullanıcının terminaline) giderdi.
/// Araçların bastığı tuşlar burada durdurulur, kullanıcının tuşlarına dokunulmaz.
@MainActor
final class KeyGuard {
    static let shared = KeyGuard()
    /// Uygulamaya geri gelip durdurulan tuş olayları.
    private(set) var stopped = 0
    private var sent: [(time: TimeInterval, code: UInt16)] = []

    private init() {
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            MainActor.assumeIsolated { KeyGuard.shared.isOurs(event) } ? nil : event
        }
    }

    func expect(_ event: NSEvent) {
        sent.removeAll { event.timestamp - $0.time > 30 }
        sent.append((event.timestamp, event.keyCode))
    }

    private func isOurs(_ event: NSEvent) -> Bool {
        guard sent.contains(where: { $0.time == event.timestamp && $0.code == event.keyCode }) else { return false }
        stopped += 1
        return true
    }
}
