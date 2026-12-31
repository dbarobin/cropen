import CoreGraphics
import CropenCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Reads and writes image files.
public enum ImageFile {
    /// PNG data with the color profile and the density, and no other metadata.
    public static func png(_ image: CGImage, scale: Double) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw RenderError.encoding }
        let density = 72 * scale
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyDPIWidth: density, kCGImagePropertyDPIHeight: density] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.encoding }
        return data as Data
    }

    public static func jpeg(_ image: CGImage, scale: Double, quality: Double = 0.9) throws -> Data {
        // JPEG has no transparency, and turns it black without this.
        let context = try Renderer.bitmap(image.width, image.height, image.colorSpace)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        let area = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.fill(area)
        context.draw(image, in: area)
        let data = NSMutableData(), density = 72 * scale
        guard let flat = context.makeImage(), let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw RenderError.encoding }
        CGImageDestinationAddImage(destination, flat, [kCGImagePropertyDPIWidth: density, kCGImagePropertyDPIHeight: density, kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.encoding }
        return data as Data
    }

    /// `auto` takes JPEG when that is much smaller, which means the image is mostly a photo.
    public static func encode(_ image: CGImage, scale: Double, format: ImageFormat) throws -> (data: Data, extension: String) {
        if format == .jpeg { return (try jpeg(image, scale: scale), "jpg") }
        let png = try png(image, scale: scale)
        guard format == .auto, png.count > 400_000, !hasTransparency(image) else { return (png, "png") }
        let jpeg = try jpeg(image, scale: scale)
        return jpeg.count * 2 < png.count ? (jpeg, "jpg") : (png, "png")
    }

    public static func hasTransparency(_ image: CGImage) -> Bool {
        guard ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo),
              let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue),
              let data = context.data else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        return UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: 64 * 64).contains { $0 < 250 }
    }

    /// The part inside a border of one color, or `nil` when there is no such border.
    public static func contentBounds(_ image: CGImage) -> CGRect? {
        let width = image.width, height = image.height
        guard let context = try? Renderer.bitmap(width, height, Renderer.sRGB) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let row = context.bytesPerRow, bytes = data.assumingMemoryBound(to: UInt8.self)
        func isBorder(_ x: Int, _ y: Int) -> Bool {
            let pixel = bytes + y * row + x * 4
            return (0..<4).allSatisfy { abs(Int(pixel[$0]) - Int(bytes[$0])) <= 6 }
        }
        func isEmpty(row y: Int) -> Bool { (0..<width).allSatisfy { isBorder($0, y) } }
        guard let top = (0..<height).first(where: { !isEmpty(row: $0) }), let bottom = (0..<height).last(where: { !isEmpty(row: $0) }) else { return nil }
        func isEmpty(column x: Int) -> Bool { (top...bottom).allSatisfy { isBorder(x, $0) } }
        guard let left = (0..<width).first(where: { !isEmpty(column: $0) }), let right = (0..<width).last(where: { !isEmpty(column: $0) }) else { return nil }
        let rect = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        return rect.size == CGSize(width: width, height: height) ? nil : rect
    }

    /// The color of one pixel, or `nil` outside of the image.
    public static func color(_ image: CGImage, x: Int, y: Int) -> InkColor? {
        guard x >= 0, y >= 0, x < image.width, y < image.height, let pixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let context = try? Renderer.bitmap(1, 1, Renderer.sRGB), let data = context.data else { return nil }
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        return InkColor(hex: UInt32(bytes[0]) << 16 | UInt32(bytes[1]) << 8 | UInt32(bytes[2]))
    }

    /// Smaller by `factor`, or in another color space, or both.
    public static func convert(_ image: CGImage, factor: Double = 1, toSRGB: Bool = false) throws -> CGImage {
        guard factor != 1 || toSRGB else { return image }
        let width = max(Int((Double(image.width) * factor).rounded()), 1), height = max(Int((Double(image.height) * factor).rounded()), 1)
        let context = try Renderer.bitmap(width, height, toSRGB ? Renderer.sRGB : image.colorSpace)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else { throw RenderError.outOfMemory }
        return result
    }

    /// Fits into a square with sides of `side` pixels.
    public static func thumbnail(_ image: CGImage, side: Double) throws -> CGImage {
        try convert(image, factor: min(side / Double(max(image.width, image.height)), 1))
    }

    /// The first image, turned upright, with its pixels per point when the file says so.
    public static func read(_ data: Data) -> (image: CGImage, scale: Double?)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        let density = (properties[kCGImagePropertyDPIWidth] as? Double).map { $0 / 72 }
        let scale = density.flatMap { [1, 2, 3].contains($0.rounded()) && abs($0 - $0.rounded()) < 0.05 ? $0.rounded() : nil }
        let isUpright = (properties[kCGImagePropertyOrientation] as? UInt32 ?? 1) == 1
        if isUpright { return CGImageSourceCreateImageAtIndex(source, 0, nil).map { ($0, scale) } }
        let side = max(properties[kCGImagePropertyPixelWidth] as? Int ?? 0, properties[kCGImagePropertyPixelHeight] as? Int ?? 0)
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { ($0, scale) }
    }
}
