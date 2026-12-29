import AppKit
import SwiftUI

/// Simülatörün canlı ekranı; içine sığacak en büyük boyutta ortalanır.
struct SimulatorScreen: NSViewRepresentable {
    let simulator: KPSimulator
    /// Yön değişince yeniden yerleşsin diye.
    let rotation: Int

    final class Host: NSView {
        private let simulator: KPSimulator
        private var display: NSView?
        /// Ekran görünümü yalnızca doğal boyutunda çizer; küçültmeyi bu taşıyıcının koordinatları yapar.
        private let scaler = NSView()
        private var retry: Task<Void, Never>?

        init(_ simulator: KPSimulator) {
            self.simulator = simulator
            super.init(frame: .zero)
            wantsLayer = true
            clipsToBounds = true
            addSubview(scaler)
            // Yeni açılan simülatörün ekranı birkaç saniye sonra hazır olur.
            retry = Task { [weak self] in
                for _ in 0..<60 {
                    guard let self, !Task.isCancelled else { return }
                    if let view = try? self.simulator.makeView(chrome: true) {
                        self.display = view
                        self.scaler.addSubview(view)
                        self.needsLayout = true
                        return
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        func disconnect() {
            retry?.cancel()
            guard let display else { return }
            simulator.disconnect(display)
            display.removeFromSuperview()
            self.display = nil
        }

        override func layout() {
            super.layout()
            guard let display else { return }
            let size = display.intrinsicContentSize
            guard size.width > 0, size.height > 0 else { return }
            scaler.frame = ScreenFit.rect(size, in: bounds)
            scaler.bounds = CGRect(origin: .zero, size: size)
            display.frame = scaler.bounds
        }
    }

    func makeNSView(context: Context) -> Host { Host(simulator) }
    func updateNSView(_ host: Host, context: Context) { host.needsLayout = true }
    static func dismantleNSView(_ host: Host, coordinator: ()) { host.disconnect() }
}

enum ScreenFit {
    /// `size` oranını koruyarak `bounds` içine sığan, ortalanmış dikdörtgen.
    static func rect(_ size: CGSize, in bounds: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2, width: fitted.width, height: fitted.height)
    }
}

/// Android ekranı: kareleri çizer, fareyi dokunuşa, klavyeyi tuşlara çevirir.
struct EmulatorScreen: NSViewRepresentable {
    let screen: AndroidScreen
    /// Boyut değişince yeniden yerleşsin diye.
    let size: CGSize

    final class Host: NSView {
        private let screen: AndroidScreen
        private let picture = CALayer()
        private var isScrolling = false
        private var scrollPoint = CGPoint.zero
        private var isWatching = false

        init(_ screen: AndroidScreen) {
            self.screen = screen
            super.init(frame: .zero)
            wantsLayer = true
            picture.contentsGravity = .resize
            picture.masksToBounds = true
            picture.backgroundColor = .black
            picture.borderColor = .black
            layer?.addSublayer(picture)
            draw(screen.image)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        func disconnect() {
            NotificationCenter.default.removeObserver(self)
            isWatching = false
            screen.removeViewer(self)
        }

        private func draw(_ image: CGImage?) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.contents = image
            CATransaction.commit()
        }

        // MARK: Görünürlük

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(watch), name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            watch()
        }

        override func viewDidHide() {
            super.viewDidHide()
            watch()
        }

        override func viewDidUnhide() {
            super.viewDidUnhide()
            watch()
        }

        /// Kareler yalnızca görünüm ekrandayken alınır: pencere küçültüldüğünde ya da tümüyle örtüldüğünde yayın durur.
        @objc private func watch() {
            let isSeen = window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor
            guard isSeen != isWatching else { return }
            isWatching = isSeen
            if isSeen { screen.addViewer(self) { [weak self] in self?.draw($0) } } else { screen.removeViewer(self) }
        }

        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.frame = ScreenFit.rect(screen.size, in: bounds.insetBy(dx: 4, dy: 4))
            picture.cornerRadius = min(picture.frame.width, picture.frame.height) * 0.1
            CATransaction.commit()
        }

        /// Görüntüdeki yer, sol üstten 0…1.
        private func place(_ point: CGPoint) -> CGPoint {
            let frame = picture.frame
            guard frame.width > 0, frame.height > 0 else { return .zero }
            return CGPoint(x: (point.x - frame.minX) / frame.width, y: 1 - (point.y - frame.minY) / frame.height)
        }

        private func place(of event: NSEvent) -> CGPoint { place(convert(event.locationInWindow, from: nil)) }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            screen.touch(place(of: event), isDown: true)
        }

        override func mouseDragged(with event: NSEvent) { screen.touch(place(of: event), isDown: true) }
        override func mouseUp(with event: NSEvent) { screen.touch(place(of: event), isDown: false) }
        /// Sağ tık geri tuşudur.
        override func rightMouseDown(with event: NSEvent) { screen.press("GoBack") }

        /// Kaydırma, parmağın ekranda sürüklenmesi olarak gönderilir.
        override func scrollWheel(with event: NSEvent) {
            guard event.momentumPhase.isEmpty else { return }
            if !isScrolling {
                guard event.phase == .began || event.phase.isEmpty else { return }
                isScrolling = true
                scrollPoint = convert(event.locationInWindow, from: nil)
                screen.touch(place(scrollPoint), isDown: true)
            }
            let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
            scrollPoint.x += event.scrollingDeltaX * step
            scrollPoint.y -= event.scrollingDeltaY * step
            let isOver = event.phase.isEmpty || event.phase == .ended || event.phase == .cancelled
            screen.touch(place(scrollPoint), isDown: true)
            if isOver {
                screen.touch(place(scrollPoint), isDown: false)
                isScrolling = false
            }
        }

        private static let keys: [UInt16: String] = [36: "Enter", 76: "Enter", 48: "Tab", 51: "Backspace", 117: "Delete", 53: "GoBack",
                                                     123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp"]

        override func keyDown(with event: NSEvent) {
            if let key = Self.keys[event.keyCode] { return screen.press(key) }
            guard let text = event.characters, !text.isEmpty, !event.modifierFlags.contains(.command),
                  text.unicodeScalars.allSatisfy({ $0.value >= 32 && !(0xF700...0xF8FF).contains($0.value) }) else { return super.keyDown(with: event) }
            Task { await screen.type(text) }
        }
    }

    func makeNSView(context: Context) -> Host { Host(screen) }
    func updateNSView(_ host: Host, context: Context) { host.needsLayout = true }
    static func dismantleNSView(_ host: Host, coordinator: ()) { host.disconnect() }
}
