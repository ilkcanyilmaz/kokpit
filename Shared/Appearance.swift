import SwiftUI

/// Terminal, sabit araçlar ve geçici katmanlar için ortak renkler.
enum Surface {
    #if os(macOS)
    @MainActor static let terminal = Color(nsColor: TerminalPane.background)
    #else
    static let terminal = adaptive(0x10161E, 0xFAFCFD)
    #endif
    static let panelRadius: CGFloat = 10
    static let panel = adaptive(0x19212B, 0xF1F4F7)
    static let muted = adaptive(0xB0BDCD, 0x526174)
    static let raised = adaptive(0x202B37, 0xFFFFFF)
    static let line = Color.primary.opacity(0.105)
    static let accent = adaptive(0x54D8C7, 0x006A68)
    static let working = adaptive(0x80BEFF, 0x155FAB)
    static let waiting = adaptive(0xFFC16F, 0x975200)
    static let done = adaptive(0x72D9A6, 0x147349)
    static let removed = adaptive(0xFF8E85, 0xB5221C)

    static func accountColor(_ tint: String) -> Color {
        switch tint {
        case "purple": adaptive(0xC7ABFF, 0x7541AA)
        case "orange": waiting
        case "pink": adaptive(0xFF9FBE, 0xA02E65)
        case "blue": working
        case "green": done
        case "red": adaptive(0xFF7A70, 0xB5221C)
        case "yellow": adaptive(0xFFE35C, 0x806500)
        case "lime": adaptive(0xB7EC60, 0x537100)
        case "slate": adaptive(0xB0BECF, 0x526174)
        default: accent
        }
    }

    static func adaptive(_ dark: Int, _ light: Int) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
        #else
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
        #endif
    }
}

extension View {
    func card(radius: CGFloat = 10) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(Surface.raised, in: shape)
            .overlay(shape.strokeBorder(Surface.line).allowsHitTesting(false))
    }
}

/// Tek renkli SVG kaynakları Controls.xcassets içinde bulunur.
struct Glyph: View {
    let name: String
    var size: CGFloat = 16

    init(_ name: String, _ size: CGFloat = 16) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image(decorative: "kp-" + name).renderingMode(.template)
            .resizable().scaledToFit().frame(width: size, height: size)
    }
}
