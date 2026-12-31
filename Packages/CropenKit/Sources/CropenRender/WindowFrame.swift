import CoreGraphics
import CropenCore

/// Puts a captured window on its background.
public enum WindowFrame {
    public static func compose(_ window: CGImage, scale: Double, backdrop: WindowBackdrop, padding: Double, shadow: Bool,
                               wallpaper: CGImage?, color: InkColor = InkColor(hex: 0xDDE5E3)) throws -> CGImage {
        guard backdrop != .trimmed else { return window }
        // A transparent image only needs room for the shadow.
        let blur = 28 * scale, drop = 12 * scale
        let margin = backdrop == .transparent ? (shadow ? blur + drop : 0) : (padding * scale).rounded()
        guard margin > 0 || backdrop != .transparent else { return window }
        let width = Double(window.width) + margin * 2, height = Double(window.height) + margin * 2
        let context = try Renderer.bitmap(Int(width), Int(height), window.colorSpace)
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        context.interpolationQuality = .high

        switch backdrop {
        case .wallpaper:
            if let wallpaper {
                // Fill, and cut what is too much from both sides.
                let factor = max(width / Double(wallpaper.width), height / Double(wallpaper.height))
                let size = CGSize(width: Double(wallpaper.width) * factor, height: Double(wallpaper.height) * factor)
                context.draw(wallpaper, in: CGRect(x: (width - size.width) / 2, y: (height - size.height) / 2, width: size.width, height: size.height))
            } else {
                context.setFillColor(color.cgColor)
                context.fill(full)
            }
        case .solid:
            context.setFillColor(color.cgColor)
            context.fill(full)
        case .transparent, .trimmed: break
        }
        if shadow {
            context.setShadow(offset: CGSize(width: 0, height: -drop), blur: blur, color: CGColor(gray: 0, alpha: 0.42))
        }
        context.draw(window, in: full.insetBy(dx: margin, dy: margin))
        guard let result = context.makeImage() else { throw RenderError.outOfMemory }
        return result
    }
}
