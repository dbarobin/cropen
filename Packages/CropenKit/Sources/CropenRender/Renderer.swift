import CoreGraphics
import CoreImage
import CropenCore
import Foundation

public enum RenderError: Error { case outOfMemory, encoding }

/// Draws redactions. The canvas and every export use the same patches, so what you see is what you share.
public enum Renderer {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    static func bitmap(_ width: Int, _ height: Int, _ space: CGColorSpace?) throws -> CGContext {
        let usable = space.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? sRGB
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: usable,
                                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw RenderError.outOfMemory }
        return context
    }

    /// The part of the image a redaction covers, in whole pixels.
    public static func area(of redaction: Redaction, in image: CGImage) -> CGRect {
        let area = redaction.rect.standardized.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return area.isNull ? .zero : area
    }

    /// The pixels that replace `area(of:in:)`. Uses nothing from outside the area.
    public static func patch(for redaction: Redaction, in image: CGImage) throws -> CGImage? {
        let area = area(of: redaction, in: image)
        guard area.width >= 1, area.height >= 1 else { return nil }
        if case .blackout(let color) = redaction.style {
            // One pixel is enough: it is stretched over the area.
            let context = try bitmap(1, 1, sRGB)
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            return context.makeImage()
        }
        guard let source = image.cropping(to: area) else { return nil }
        switch redaction.style {
        case .blackout: return nil
        case .pixelate(let block): return try pixelate(source, block: max(block, 2))
        case .blur(let radius):
            let input = CIImage(cgImage: source)
            let output = input.clampedToExtent().applyingGaussianBlur(sigma: max(radius, 1)).cropped(to: input.extent)
            return context.createCGImage(output, from: input.extent, format: .RGBA8, colorSpace: image.colorSpace ?? sRGB)
        }
    }

    /// Averages each block, then enlarges the averages without smoothing.
    private static func pixelate(_ source: CGImage, block: Double) throws -> CGImage? {
        let width = Double(source.width), height = Double(source.height)
        let columns = Int((width / block).rounded(.up)), rows = Int((height / block).rounded(.up))
        let small = try bitmap(columns, rows, source.colorSpace)
        small.interpolationQuality = .high
        small.draw(source, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        guard let averages = small.makeImage() else { return nil }
        let large = try bitmap(source.width, source.height, source.colorSpace)
        large.interpolationQuality = .none
        large.draw(averages, in: CGRect(x: 0, y: 0, width: width, height: height))
        return large.makeImage()
    }

    /// The finished image. It contains no trace of what the redactions cover.
    public static func render(_ document: Document, on image: CGImage, scale: Double = 1, wallpaper: CGImage? = nil) throws -> CGImage {
        guard !document.isUntouched else { return image }
        let layout = Layout(document, image: CGSize(width: image.width, height: image.height), scale: scale)
        let context = try bitmap(Int(layout.outer.width), Int(layout.outer.height), image.colorSpace)
        context.interpolationQuality = .none
        // From here on, positions are image pixels from the top left.
        context.translateBy(x: 0, y: layout.outer.height)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -layout.outer.minX, y: -layout.outer.minY)

        let card = CGPath(roundedRect: layout.canvas, cornerWidth: layout.radius, cornerHeight: layout.radius, transform: nil)
        context.saveGState()
        if let backdrop = document.backdrop {
            fill(backdrop.fill, layout.outer, wallpaper, in: context)
            if backdrop.shadow > 0 {
                context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 40 * scale * backdrop.shadow, color: CGColor(gray: 0, alpha: 0.7 * backdrop.shadow))
            }
        }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.addPath(card)
        context.clip()
        draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height), context)
        for redaction in document.redactions {
            if let patch = try patch(for: redaction, in: image) { draw(patch, in: area(of: redaction, in: image), context) }
        }
        Ink.drawHighlights(document.annotations, in: context, multiplied: true)
        context.endTransparencyLayer()
        context.restoreGState()

        if document.backdrop?.hasBorder == true {
            context.addPath(card)
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
            context.setLineWidth(scale)
            context.strokePath()
        }
        Ink.drawSpotlights(document.annotations, over: card, in: context)
        if !document.growsToFit {
            context.addPath(card)
            context.clip()
        }
        Ink.draw(document.annotations, in: context)
        guard let result = context.makeImage() else { throw RenderError.outOfMemory }
        return result
    }

    /// Draws upright in a context whose origin is at the top left.
    static func draw(_ image: CGImage, in rect: CGRect, _ context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    /// A small picture of a background, to be stretched to `size`.
    public static func preview(_ fill: Backdrop.Fill, size: CGSize, wallpaper: CGImage?) -> CGImage? {
        let factor = min(1024 / max(size.width, size.height), 1), width = max(Int(size.width * factor), 1), height = max(Int(size.height * factor), 1)
        guard let context = try? bitmap(width, height, sRGB) else { return nil }
        context.translateBy(x: 0, y: Double(height))
        context.scaleBy(x: 1, y: -1)
        Self.fill(fill, CGRect(x: 0, y: 0, width: width, height: height), wallpaper, in: context)
        return context.makeImage()
    }

    static func fill(_ fill: Backdrop.Fill, _ rect: CGRect, _ wallpaper: CGImage?, in context: CGContext) {
        switch fill {
        case .solid(let color):
            context.setFillColor(color.cgColor)
            context.fill(rect)
        case .gradient(let colors):
            guard let gradient = CGGradient(colorsSpace: sRGB, colors: colors.map(\.cgColor) as CFArray, locations: nil) else { return }
            context.drawLinearGradient(gradient, start: rect.origin, end: CGPoint(x: rect.maxX, y: rect.maxY), options: [])
        case .wallpaper:
            guard let wallpaper else { return Self.fill(Backdrop.fills[0], rect, nil, in: context) }
            context.saveGState()
            context.clip(to: rect)
            context.interpolationQuality = .high
            draw(wallpaper, in: cover(rect, CGSize(width: wallpaper.width, height: wallpaper.height)), context)
            context.restoreGState()
        }
    }

    /// Where a picture goes to fill `rect` without gaps.
    public static func cover(_ rect: CGRect, _ size: CGSize) -> CGRect {
        let factor = max(rect.width / size.width, rect.height / size.height)
        return CGRect(x: rect.midX - size.width * factor / 2, y: rect.midY - size.height * factor / 2, width: size.width * factor, height: size.height * factor)
    }
}

/// Where the parts of a document are, in image pixels.
public struct Layout: Equatable, Sendable {
    /// The image after cropping, and after growing for annotations.
    public let canvas: CGRect
    /// The canvas and the backdrop around it: what is exported.
    public let outer: CGRect
    public let radius: Double

    public init(_ document: Document, image: CGSize, scale: Double) {
        var canvas = (document.crop ?? CGRect(origin: .zero, size: image)).integral
        if document.growsToFit {
            for annotation in document.annotations where annotation.growsCanvas { canvas = canvas.union(annotation.bounds.insetBy(dx: -annotation.style.width, dy: -annotation.style.width).integral) }
        }
        self.canvas = canvas
        let padding = ((document.backdrop?.padding ?? 0) * scale).rounded()
        outer = canvas.insetBy(dx: -padding, dy: -padding)
        radius = min((document.backdrop?.cornerRadius ?? 0) * scale, min(canvas.width, canvas.height) / 2)
    }
}
