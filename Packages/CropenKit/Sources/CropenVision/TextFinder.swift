import CoreGraphics
import CoreText
import CropenCore
import Foundation
import os
import Vision

public struct SensitiveArea: Equatable, Sendable {
    public let kind: SensitiveKind
    /// In image pixels from the top left.
    public let rect: CGRect
}

public struct FoundText: Equatable, Sendable {
    public let text: String
    /// Whether it comes from a QR code or a barcode.
    public let isCode: Bool

    /// Web and mail addresses in the text.
    public var links: [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url).filter { ["http", "https", "mailto"].contains($0.scheme?.lowercased()) }
    }
}

/// Recognizes text on this Mac. Nothing leaves it.
public enum TextFinder {
    /// The first recognition of a new build makes macOS compile the models, which takes about half a
    /// minute. Later launches use the result, so this runs once in a process of its own.
    public static func prepare() throws {
        let context = CGContext(data: nil, width: 640, height: 120, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 120))
        let text = NSAttributedString(string: "Cropen 文字识别 0123", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateUIFontForLanguage(.system, 48, nil)!,
        ])
        context.textPosition = CGPoint(x: 24, y: 40)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        let image = context.makeImage()!
        let succeeded = OSAllocatedUnfairLock(initialState: true)
        DispatchQueue.concurrentPerform(iterations: passes.count) { index in
            if (try? recognize(image, passes[index])) == nil { succeeded.withLock { $0 = false } }
        }
        guard succeeded.withLock({ $0 }) else { throw CocoaError(.featureUnsupported) }
    }

    /// The Chinese model also reads English, but confuses letters and digits in keys and addresses.
    /// The English one gets those right, so both look for sensitive text.
    private static let passes = [["en-US"], ["zh-Hans", "en-US"]]

    private static func recognize(_ image: CGImage, _ languages: [String], corrects: Bool = false) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages
        // Correction turns keys and addresses into words.
        request.usesLanguageCorrection = corrects
        try VNImageRequestHandler(cgImage: image).perform([request])
        return request.results ?? []
    }

    /// Large images are read in overlapping tiles, because recognition shrinks them and loses small text.
    static func tiles(width: Int, height: Int, side: Int = 2600, overlap: Int = 200) -> [CGRect] {
        func starts(_ length: Int) -> [Int] {
            guard length > side else { return [0] }
            let count = Int((Double(length - overlap) / Double(side - overlap)).rounded(.up))
            return (0..<count).map { min($0 * (side - overlap), length - side) }
        }
        return starts(height).flatMap { y in
            starts(width).map { x in CGRect(x: x, y: y, width: min(side, width), height: min(side, height)) }
        }
    }

    /// The text of an image, or the contents of the QR codes and barcodes in it.
    public static func text(in image: CGImage, language: TextLanguage, keepsLineBreaks: Bool) async throws -> FoundText {
        try await Task.detached(priority: .userInitiated) {
            let codes = VNDetectBarcodesRequest()
            try? VNImageRequestHandler(cgImage: image).perform([codes])
            let contents = (codes.results ?? []).compactMap(\.payloadStringValue)
            if !contents.isEmpty { return FoundText(text: contents.joined(separator: "\n"), isCode: true) }

            func lines(_ languages: [String]) throws -> [String] { try recognize(image, languages, corrects: true).compactMap { $0.topCandidates(1).first?.string } }
            let found: [String]
            switch language {
            case .english: found = try lines(["en-US"])
            case .chinese: found = try lines(["zh-Hans", "en-US"])
            case .automatic:
                // The English model reads Latin text better, but makes nonsense of Chinese.
                let mixed = try recognize(image, ["zh-Hans", "en-US"], corrects: true), english = try recognize(image, ["en-US"], corrects: true)
                func text(_ line: VNRecognizedTextObservation) -> String { line.topCandidates(1).first?.string ?? "" }
                func hasChinese(_ line: VNRecognizedTextObservation) -> Bool { text(line).unicodeScalars.contains(where: isChinese) }
                if !mixed.contains(where: hasChinese) { found = english.map(text) } else {
                    // Take the lines without Chinese from the English model, where both saw the same line.
                    found = mixed.map { line in
                        guard !hasChinese(line) else { return text(line) }
                        let box = line.boundingBox
                        let same = english.first {
                            let common = $0.boundingBox.intersection(box)
                            return !common.isNull && common.width * common.height > 0.6 * max(box.width * box.height, $0.boundingBox.width * $0.boundingBox.height)
                        }
                        return same.map(text) ?? text(line)
                    }
                }
            }
            return FoundText(text: keepsLineBreaks ? found.joined(separator: "\n") : join(found), isCode: false)
        }.value
    }

    private static func isChinese(_ scalar: Unicode.Scalar) -> Bool { (0x3400...0x9FFF).contains(scalar.value) }

    /// One paragraph. Chinese needs no space where a line ended.
    static func join(_ lines: [String]) -> String {
        lines.reduce(into: "") { result, line in
            if let end = result.unicodeScalars.last, let start = line.unicodeScalars.first {
                let isWide = { (scalar: Unicode.Scalar) in isChinese(scalar) || (0x3000...0x303F).contains(scalar.value) || (0xFF00...0xFFEF).contains(scalar.value) }
                if !isWide(end) || !isWide(start) { result += " " }
            }
            result += line
        }
    }

    public static func sensitiveAreas(in image: CGImage) async throws -> [SensitiveArea] {
        try await Task.detached(priority: .userInitiated) {
            var areas: [SensitiveArea] = []
            for tile in tiles(width: image.width, height: image.height) {
                try Task.checkCancellation()
                guard let part = image.cropping(to: tile) else { continue }
                for area in try passes.flatMap({ try find(in: part, $0) }) {
                    let moved = SensitiveArea(kind: area.kind, rect: area.rect.offsetBy(dx: tile.minX, dy: tile.minY))
                    // Both passes, and the overlap of tiles, find the same text. Keep one area that covers it.
                    if let index = areas.firstIndex(where: { isSame($0.rect, moved.rect) }) {
                        areas[index] = SensitiveArea(kind: areas[index].kind, rect: areas[index].rect.union(moved.rect))
                    } else {
                        areas.append(moved)
                    }
                }
            }
            return areas
        }.value
    }

    private static func isSame(_ a: CGRect, _ b: CGRect) -> Bool {
        let shared = a.intersection(b)
        return !shared.isNull && shared.height > min(a.height, b.height) * 0.5 && shared.width > min(a.width, b.width) * 0.4
    }

    private static func find(in image: CGImage, _ languages: [String]) throws -> [SensitiveArea] {
        let size = CGSize(width: image.width, height: image.height)
        let lines = try recognize(image, languages).compactMap { line in line.topCandidates(1).first.map { (box: pixels(line.boundingBox, size), text: $0) } }
            .sorted { $0.box.minY < $1.box.minY }
        var areas: [SensitiveArea] = []
        for (index, line) in lines.enumerated() {
            let string = line.text.string
            for match in SensitiveRules.matches(in: string, isCertain: line.text.confidence >= 0.8) {
                areas.append(SensitiveArea(kind: match.kind, rect: box(of: match.range, in: line.text, line.box, size)))
                // A secret that reaches the end of its line may go on in the next one.
                guard match.kind == .secret, match.range.upperBound == string.endIndex,
                      let next = lines.dropFirst(index + 1).first(where: { $0.box.minY > line.box.midY && abs($0.box.minX - line.box.minX) < line.box.height * 2 }),
                      next.box.minY - line.box.maxY < line.box.height,
                      SensitiveRules.matches(in: next.text.string).isEmpty,
                      line.box.width > size.width * 0.5, let range = SensitiveRules.continuation(in: next.text.string) else { continue }
                areas.append(SensitiveArea(kind: .secret, rect: box(of: range, in: next.text, next.box, size)))
            }
        }
        return areas
    }

    private static func pixels(_ box: CGRect, _ size: CGSize) -> CGRect {
        CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height, width: box.width * size.width, height: box.height * size.height)
    }

    private static func box(of range: Range<String.Index>, in text: VNRecognizedText, _ line: CGRect, _ size: CGSize) -> CGRect {
        guard let found = try? text.boundingBox(for: range) else { return line }
        let box = pixels(found.boundingBox, size)
        // Character positions are estimates, so leave a margin.
        return box.insetBy(dx: -box.height * 0.25, dy: -box.height * 0.12)
    }
}
