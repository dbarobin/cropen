import Accelerate
import CoreGraphics
import Foundation

/// Joins screenshots of an area that scrolls down into one tall image.
///
/// Each frame is reduced to a few brightness values per row. Comparing those finds how far the content
/// moved, and which rows at the top and bottom stay in place, such as a toolbar.
public final class Stitcher {
    public enum Outcome: Equatable, Sendable {
        case added(Int)
        /// Nothing moved, or it moved back up.
        case unchanged
        /// The frame does not continue what is there. It was left out.
        case mismatch
        case full
    }

    private static let columns = 48
    private let maxHeight: Int
    private var last: [Float] = []
    private var lastImage: CGImage?
    private var strips: [CGImage] = []
    private var width = 0, rows = 0
    /// Rows that stay in place. Known once something has moved.
    private var header = 0, footer = 0
    public private(set) var height = 0

    public init(maxHeight: Int) { self.maxHeight = maxHeight }

    public func add(_ frame: CGImage, expected: Int? = nil) throws -> Outcome {
        let signature = try Self.signature(frame)
        guard let previous = lastImage else {
            width = frame.width
            rows = frame.height
            height = rows
            keep(frame, signature)
            return .added(rows)
        }
        guard frame.width == width, frame.height == rows else { return .mismatch }
        if Self.difference(last, signature, 0, 0, rows) < 0.15 { return .unchanged }

        let (top, bottom) = still(signature)
        guard let shift = shift(to: signature, top: top, bottom: bottom, expected: expected) else {
            // Moving back up is fine: the next frame that goes further down fits again.
            return self.shift(from: signature, to: last, top: top, bottom: bottom, expected: nil) != nil ? .unchanged : .mismatch
        }
        if strips.isEmpty {
            header = top
            footer = bottom
            strips.append(try copy(previous, from: 0, to: rows - footer))
        } else if bottom < footer {
            // Something that looked fixed has moved after all. Its rows were left out so far.
            strips.append(try copy(previous, from: rows - footer, to: rows - bottom))
            footer = bottom
        }
        let room = maxHeight - height
        let added = min(shift, room)
        if added > 0 {
            let start = rows - footer - shift
            strips.append(try copy(frame, from: start, to: start + added))
            height += added
        }
        keep(frame, signature)
        return shift >= room ? .full : .added(added)
    }

    public func image() throws -> CGImage? {
        guard let lastImage else { return nil }
        guard !strips.isEmpty else { return lastImage }
        var parts = strips
        if footer > 0 { parts.append(try copy(lastImage, from: rows - footer, to: rows)) }
        let total = parts.reduce(0) { $0 + $1.height }
        guard let context = Self.context(width, total, lastImage.colorSpace) else { throw CocoaError(.fileReadTooLarge) }
        var y = total
        for part in parts {
            y -= part.height
            context.draw(part, in: CGRect(x: 0, y: y, width: width, height: part.height))
        }
        return context.makeImage()
    }

    private func keep(_ frame: CGImage, _ signature: [Float]) {
        lastImage = frame
        last = signature
    }

    // MARK: Comparing

    /// The brightness of each row in a few columns, from the top.
    private static func signature(_ image: CGImage) throws -> [Float] {
        guard let context = CGContext(data: nil, width: columns, height: image.height, bitsPerComponent: 8, bytesPerRow: columns, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue), let data = context.data else { throw CocoaError(.fileReadTooLarge) }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: image.height))
        let bytes = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: columns * image.height)
        return vDSP.integerToFloatingPoint(bytes, floatingPointType: Float.self)
    }

    /// The mean squared difference of `count` rows.
    private static func difference(_ a: [Float], _ b: [Float], _ rowA: Int, _ rowB: Int, _ count: Int) -> Float {
        guard count > 0 else { return .infinity }
        var sum: Float = 0
        a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                vDSP_distancesq(a.baseAddress! + rowA * columns, 1, b.baseAddress! + rowB * columns, 1, &sum, vDSP_Length(count * columns))
            }
        }
        return sum / Float(count * columns)
    }

    /// Rows at the top and bottom that are the same in both frames.
    private func still(_ signature: [Float]) -> (Int, Int) {
        var top = 0, bottom = 0
        while top < rows, Self.difference(last, signature, top, top, 1) < 1 { top += 1 }
        while bottom < rows - top, Self.difference(last, signature, rows - 1 - bottom, rows - 1 - bottom, 1) < 1 { bottom += 1 }
        // Empty rows look still too. Only what has something in it is worth treating as fixed.
        if !hasContent(signature, 0, top) { top = 0 }
        if !hasContent(signature, rows - bottom, rows) { bottom = 0 }
        return (min(top, rows / 2), min(bottom, rows / 3))
    }

    private func hasContent(_ signature: [Float], _ from: Int, _ to: Int) -> Bool {
        guard to > from else { return false }
        let part = signature[from * Self.columns..<to * Self.columns]
        return (vDSP.maximum(part) - vDSP.minimum(part)) > 24
    }

    private func shift(to signature: [Float], top: Int, bottom: Int, expected: Int?) -> Int? { shift(from: last, to: signature, top: top, bottom: bottom, expected: expected) }

    /// How many rows the content moved up between the frames.
    private func shift(from old: [Float], to new: [Float], top: Int, bottom: Int, expected: Int?) -> Int? {
        let count = rows - top - bottom
        // Less overlap than this could match by chance.
        let overlap = max(count / 8, 24)
        guard count > overlap else { return nil }
        var costs: [(shift: Int, cost: Float)] = []
        for shift in 1...(count - overlap) { costs.append((shift, Self.difference(old, new, top + shift, top, count - shift))) }
        guard let best = costs.min(by: { $0.cost < $1.cost }), best.cost < 40 else { return nil }
        // An overlap without anything in it matches everywhere.
        guard hasContent(new, top, top + count - best.shift) else { return nil }
        let average = costs.reduce(0) { $0 + $1.cost } / Float(costs.count)
        guard best.cost < average * 0.35 else { return nil }
        // Repeated rows, such as in a table, match in several places. Prefer the distance that was scrolled.
        guard let expected else { return best.shift }
        return costs.filter { $0.cost <= best.cost + 1 }.min { abs($0.shift - expected) < abs($1.shift - expected) }?.shift
    }

    // MARK: Pixels

    private static func context(_ width: Int, _ height: Int, _ space: CGColorSpace?) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// A copy, so that the rest of the frame can be freed.
    private func copy(_ image: CGImage, from: Int, to: Int) throws -> CGImage {
        guard to > from, let part = image.cropping(to: CGRect(x: 0, y: from, width: width, height: to - from)), let context = Self.context(width, to - from, image.colorSpace) else { throw CocoaError(.fileReadTooLarge) }
        context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: to - from))
        guard let copy = context.makeImage() else { throw CocoaError(.fileReadTooLarge) }
        return copy
    }
}
