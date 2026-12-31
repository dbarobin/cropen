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
    public static func render(_ document: Document, on image: CGImage) throws -> CGImage {
        guard !document.redactions.isEmpty else { return image }
        let context = try bitmap(image.width, image.height, image.colorSpace)
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        for redaction in document.redactions {
            guard let patch = try patch(for: redaction, in: image) else { continue }
            let area = area(of: redaction, in: image)
            context.draw(patch, in: CGRect(x: area.minX, y: Double(image.height) - area.maxY, width: area.width, height: area.height))
        }
        guard let result = context.makeImage() else { throw RenderError.outOfMemory }
        return result
    }
}
