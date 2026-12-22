import AppKit
import SwiftUI

/// Sürekli dönen sistem simgesi. Dönüş Core Animation'da, uygulamanın dışında çalışır. SwiftUI'nin
/// `symbolEffect(.rotate)` etkisi her karede pencerenin görünüm ağacını yeniden düzenleyip çizdiriyor ve Claude
/// çalıştığı sürece uygulamayı meşgul ediyordu.
struct SpinningSymbol: NSViewRepresentable {
    let name: String
    let pointSize: CGFloat
    let color: Color
    var spins = true

    func makeNSView(context: Context) -> SpinnerView { SpinnerView() }

    func updateNSView(_ view: SpinnerView, context: Context) {
        view.configure(name: name, pointSize: pointSize, color: NSColor(color), spins: spins)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SpinnerView, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }
}

final class SpinnerView: NSView {
    static let animationKey = "kokpit.spin"
    /// Bir tam tur süresi.
    static let period: CFTimeInterval = 1

    private let symbolLayer = CALayer()
    private var image: NSImage?
    private var color = NSColor.labelColor
    private var configuration: (name: String, pointSize: CGFloat)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(symbolLayer)
        symbolLayer.contentsGravity = .center
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { image?.size ?? .zero }
    override func isAccessibilityElement() -> Bool { false }

    var isSpinning: Bool { symbolLayer.animation(forKey: Self.animationKey) != nil }

    func configure(name: String, pointSize: CGFloat, color: NSColor, spins: Bool) {
        if configuration?.name != name || configuration?.pointSize != pointSize {
            configuration = (name, pointSize)
            image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: pointSize, weight: .bold))
            invalidateIntrinsicContentSize()
            needsLayout = true
        }
        self.color = color
        refreshContents()
        setSpinning(spins)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        symbolLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        symbolLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshContents()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshContents()
    }

    /// Renk, görünümün o anki temasında (koyu ya da açık) çözülüp simgeye işlenir.
    private func refreshContents() {
        guard let image else { return }
        var resolved = color
        effectiveAppearance.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB) ?? color
        }
        let tinted = image.withSymbolConfiguration(.init(paletteColors: [resolved])) ?? image
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        symbolLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        symbolLayer.contents = tinted.layerContents(forContentsScale: symbolLayer.contentsScale)
        CATransaction.commit()
    }

    private func setSpinning(_ spins: Bool) {
        guard spins != isSpinning else { return }
        guard spins else {
            symbolLayer.removeAnimation(forKey: Self.animationKey)
            return
        }
        let animation = CABasicAnimation(keyPath: "transform.rotation.z")
        animation.fromValue = 0
        // Saat yönünde: AppKit katman koordinatlarında y yukarı bakar, pozitif açı saat yönünün tersidir.
        animation.toValue = -2 * Double.pi
        animation.duration = Self.period
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        symbolLayer.add(animation, forKey: Self.animationKey)
    }
}
