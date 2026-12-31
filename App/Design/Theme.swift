import AppKit
import SwiftUI

/// The colors of Cropen. Light and dark are tuned separately, and there is no red among them:
/// anything that needs attention is amber.
enum Theme {
    static let windowNS = dynamic(0xF6F5F1, 0x161B1D)
    static let canvasNS = dynamic(0xE9E8E3, 0x0F1315)
    static let accentNS = dynamic(0x0F6B6E, 0x56BDB7)
    static let checkA = dynamic(0xFFFFFF, 0x1A2022)
    static let checkB = dynamic(0xEEEDE8, 0x222A2D)

    static let window = Color(nsColor: windowNS)
    static let card = color(0xFFFFFF, 0x1F2629)
    static let elevated = color(0xFFFFFF, 0x283034)
    static let raised = color(0xFFFFFF, 0x465257)
    static let text = color(0x1B2326, 0xE8EDEC)
    static let text2 = color(0x566165, 0xA3AEAF)
    static let text3 = color(0x7D878A, 0x7A8688)
    static let accent = Color(nsColor: accentNS)
    static let onAccent = color(0xFFFFFF, 0x06211F)
    static let accentSoft = color(0xDDECEA, 0x1D3B3C)
    static let amber = color(0xD9961F, 0xEDB557)
    static let amberText = color(0x855300, 0xF0BE6A)
    static let success = color(0x25754A, 0x74C795)
    static let hairline = Color(nsColor: NSColor(name: nil) { $0.isDark ? NSColor(white: 1, alpha: 0.11) : NSColor(white: 0, alpha: 0.1) })
    static let trough = Color(nsColor: NSColor(name: nil) { $0.isDark ? NSColor(white: 1, alpha: 0.08) : NSColor(white: 0, alpha: 0.07) })

    static let number = Font.system(size: 11.5, weight: .medium, design: .monospaced)

    private static func color(_ light: UInt32, _ dark: UInt32) -> Color { Color(nsColor: dynamic(light, dark)) }
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> NSColor { NSColor(name: nil) { NSColor(hex: $0.isDark ? dark : light) } }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
