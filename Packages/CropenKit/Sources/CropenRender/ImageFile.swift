import CoreGraphics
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
