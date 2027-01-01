import Foundation

/// Writes an animated GIF frame by frame. Each frame has its own colors, and only holds what changed since the one before.
final class GIFEncoder {
    private let file: FileHandle
    private let width: Int, height: Int
    /// The picture as it was meant, in RGBA, to compare the next frame with.
    private var shown: [UInt8]
    private var pending: (data: [UInt8], time: Double)?
    /// In hundredths of a second, the unit of the format. Counted from the start, so that rounding does not add up.
    private var written = 0
    private static let transparent: UInt8 = 255
    /// Compression makes still parts of a video flicker a little.
    private static let tolerance: Int32 = 6

    init(url: URL, width: Int, height: Int) throws {
        guard (1...0xFFFF).contains(width), (1...0xFFFF).contains(height) else { throw RecordingError.failed("size") }
        try Data().write(to: url)
        file = try FileHandle(forWritingTo: url)
        self.width = width
        self.height = height
        shown = []
        var header = Array("GIF89a".utf8)
        header += Self.word(width) + Self.word(height) + [0x70, 0, 0]
        header += [0x21, 0xFF, 11] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0]
        try file.write(contentsOf: header)
    }

    deinit { try? file.close() }

    private static func word(_ value: Int) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF)] }

    /// `pixels` are RGBA without gaps between the rows. A frame that looks like the last one only makes that one last longer.
    func add(_ pixels: UnsafePointer<UInt8>, at time: Double) throws {
        guard let (box, changed) = changes(pixels) else { return }
        try flush(until: time)
        pending = (encode(pixels, box, changed), time)
    }

    func finish(at time: Double) throws {
        try flush(until: time)
        try file.write(contentsOf: [0x3B])
        try file.close()
    }

    private func flush(until time: Double) throws {
        guard let frame = pending else { return }
        pending = nil
        // Browsers slow down frames that are shorter than two hundredths.
        let delay = min(max(Int((time * 100).rounded()) - written, 2), 0xFFFF)
        written += delay
        try file.write(contentsOf: [0x21, 0xF9, 4, 0b0000_0101] + Self.word(delay) + [Self.transparent, 0])
        try file.write(contentsOf: frame.data)
    }

    // MARK: What changed

    private typealias Box = (x: Int, y: Int, width: Int, height: Int)

    private func changes(_ pixels: UnsafePointer<UInt8>) -> (Box, [Bool])? {
        let count = width * height
        if shown.isEmpty {
            shown = Array(UnsafeBufferPointer(start: pixels, count: count * 4))
            let box: Box = (x: 0, y: 0, width: width, height: height)
            return (box, [Bool](repeating: true, count: count))
        }
        var changed = [Bool](repeating: false, count: count), left = width, right = -1, top = height, bottom = -1
        shown.withUnsafeMutableBufferPointer { shown in
            changed.withUnsafeMutableBufferPointer { changed in
                for y in 0..<height {
                    for x in 0..<width {
                        let index = y * width + x, at = index * 4
                        let r = abs(Int32(pixels[at]) - Int32(shown[at])), g = abs(Int32(pixels[at + 1]) - Int32(shown[at + 1])), b = abs(Int32(pixels[at + 2]) - Int32(shown[at + 2]))
                        guard max(r, g, b) > Self.tolerance else { continue }
                        changed[index] = true
                        shown[at] = pixels[at]
                        shown[at + 1] = pixels[at + 1]
                        shown[at + 2] = pixels[at + 2]
                        left = min(left, x)
                        right = max(right, x)
                        top = min(top, y)
                        bottom = y
                    }
                }
            }
        }
        guard right >= 0 else { return nil }
        let box: Box = (x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        return (box, changed)
    }

    private func encode(_ pixels: UnsafePointer<UInt8>, _ box: Box, _ changed: [Bool]) -> [UInt8] {
        var palette = Palette(pixels, width: width, box: box, changed: changed)
        var indexes = [UInt8](repeating: Self.transparent, count: box.width * box.height)
        for y in 0..<box.height {
            for x in 0..<box.width {
                let index = (y + box.y) * width + x + box.x
                guard changed[index] else { continue }
                let pixel = pixels + index * 4
                indexes[y * box.width + x] = palette.index(pixel, x + box.x, y + box.y)
            }
        }
        var data: [UInt8] = [0x2C]
        for value in [box.x, box.y, box.width, box.height] { data += Self.word(value) }
        data.append(0x87)
        data += palette.table
        LZW.compress(indexes, into: &data)
        return data
    }
}

/// Up to 255 colors that fit the changed part of a frame.
private struct Palette {
    private struct Entry { var r: Int32, g: Int32, b: Int32, count: Int64 }
    private var colors: [(r: Int32, g: Int32, b: Int32)] = []
    /// The nearest color for each of 32 × 32 × 32 shades, found when first needed.
    private var nearest = [Int16](repeating: -1, count: 32_768)
    /// 256 colors with three bytes each.
    private(set) var table = [UInt8](repeating: 0, count: 768)
    private static let pattern: [Int32] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]

    private static func shade(_ r: Int32, _ g: Int32, _ b: Int32) -> Int { Int(r >> 3) << 10 | Int(g >> 3) << 5 | Int(b >> 3) }

    init(_ pixels: UnsafePointer<UInt8>, width: Int, box: (x: Int, y: Int, width: Int, height: Int), changed: [Bool]) {
        var sums = [(r: Int64, g: Int64, b: Int64, count: Int64)](repeating: (0, 0, 0, 0), count: 32_768)
        sums.withUnsafeMutableBufferPointer { sums in
            changed.withUnsafeBufferPointer { changed in
                for y in box.y..<box.y + box.height {
                    for x in box.x..<box.x + box.width where changed[y * width + x] {
                        let at = pixels + (y * width + x) * 4, shade = Self.shade(Int32(at[0]), Int32(at[1]), Int32(at[2]))
                        sums[shade].r += Int64(at[0])
                        sums[shade].g += Int64(at[1])
                        sums[shade].b += Int64(at[2])
                        sums[shade].count += 1
                    }
                }
            }
        }
        let entries = sums.filter { $0.count > 0 }.map { Entry(r: Int32($0.r / $0.count), g: Int32($0.g / $0.count), b: Int32($0.b / $0.count), count: $0.count) }
        for group in Self.split(entries) {
            let count = group.reduce(0) { $0 + $1.count }
            func average(_ channel: KeyPath<Entry, Int32>) -> Int32 { Int32(group.reduce(0) { $0 + Int64($1[keyPath: channel]) * $1.count } / count) }
            colors.append((average(\.r), average(\.g), average(\.b)))
        }
        for (index, color) in colors.enumerated() {
            table[index * 3] = UInt8(color.r)
            table[index * 3 + 1] = UInt8(color.g)
            table[index * 3 + 2] = UInt8(color.b)
        }
    }

    /// Median cut: halves the group that spreads the most until there are enough of them.
    private static func split(_ entries: [Entry]) -> [[Entry]] {
        typealias Group = (entries: [Entry], channel: KeyPath<Entry, Int32>, score: Double)
        func measure(_ entries: [Entry]) -> Group {
            var best: (KeyPath<Entry, Int32>, Int32) = (\.r, 0)
            for channel in [\Entry.r, \.g, \.b] as [KeyPath<Entry, Int32>] {
                let values = entries.map { $0[keyPath: channel] }, spread = (values.max() ?? 0) - (values.min() ?? 0)
                if spread > best.1 { best = (channel, spread) }
            }
            // Large areas matter more, but rare colors such as an icon keep a chance.
            return (entries, best.0, Double(best.1) * Double(entries.reduce(0) { $0 + $1.count }).squareRoot())
        }
        guard entries.count > 255 else { return entries.map { [$0] } }
        var groups = [measure(entries)]
        while groups.count < 255, let index = groups.indices.max(by: { groups[$0].score < groups[$1].score }), groups[index].score > 0 {
            let group = groups.remove(at: index), sorted = group.entries.sorted { $0[keyPath: group.channel] < $1[keyPath: group.channel] }
            let half = sorted.reduce(0) { $0 + $1.count } / 2
            var count: Int64 = 0, middle = 0
            while middle < sorted.count - 1, count + sorted[middle].count <= half || middle == 0 { count += sorted[middle].count; middle += 1 }
            groups.append(measure(Array(sorted[..<middle])))
            groups.append(measure(Array(sorted[middle...])))
        }
        return groups.map(\.entries)
    }

    private mutating func find(_ r: Int32, _ g: Int32, _ b: Int32) -> Int {
        let shade = Self.shade(r, g, b)
        if nearest[shade] >= 0 { return Int(nearest[shade]) }
        var best = 0, distance = Int32.max
        for (index, color) in colors.enumerated() {
            let (x, y, z) = (color.r - r, color.g - g, color.b - b), value = x * x * 2 + y * y * 4 + z * z
            if value < distance { (best, distance) = (index, value) }
        }
        nearest[shade] = Int16(best)
        return best
    }

    /// Flat colors stay flat. Where the color does not fit, a fixed pattern of two others stands in, which does not shimmer between frames.
    mutating func index(_ pixel: UnsafePointer<UInt8>, _ x: Int, _ y: Int) -> UInt8 {
        let r = Int32(pixel[0]), g = Int32(pixel[1]), b = Int32(pixel[2]), plain = find(r, g, b), color = colors[plain]
        if abs(color.r - r) + abs(color.g - g) + abs(color.b - b) <= 9 { return UInt8(plain) }
        let shift = Self.pattern[(y & 3) * 4 + (x & 3)] - 7
        return UInt8(find(min(max(r + shift, 0), 255), min(max(g + shift, 0), 255), min(max(b + shift, 0), 255)))
    }
}

/// The compression of GIF, with codes that grow from 9 to 12 bits.
private enum LZW {
    static func compress(_ indexes: [UInt8], into data: inout [UInt8]) {
        let clear = 256, end = 257, slots = 8192
        data.append(8)
        var block: [UInt8] = [], bits: UInt32 = 0, used = 0, size = 9, next = 258
        block.reserveCapacity(255)
        func emit(_ code: Int) {
            bits |= UInt32(code) << UInt32(used)
            used += size
            while used >= 8 { push(UInt8(bits & 0xFF)); bits >>= 8; used -= 8 }
        }
        func push(_ byte: UInt8) {
            block.append(byte)
            if block.count == 255 { data.append(255); data += block; block.removeAll(keepingCapacity: true) }
        }
        // Finds the code for a known sequence and one more pixel.
        var keys = [Int32](repeating: -1, count: slots), codes = [Int32](repeating: 0, count: slots)
        emit(clear)
        guard let first = indexes.first else { return }
        var prefix = Int(first)
        keys.withUnsafeMutableBufferPointer { keys in
            codes.withUnsafeMutableBufferPointer { codes in
                indexes.withUnsafeBufferPointer { indexes in
                    for position in 1..<max(indexes.count, 1) {
                        let pixel = Int(indexes[position]), key = Int32(prefix << 8 | pixel)
                        var slot = (Int(key) &* 0x9E37_79B1 >> 12) & (slots - 1)
                        while keys[slot] != -1, keys[slot] != key { slot = (slot + 1) & (slots - 1) }
                        if keys[slot] == key { prefix = Int(codes[slot]); continue }
                        emit(prefix)
                        if next < 4096 {
                            keys[slot] = key
                            codes[slot] = Int32(next)
                            if next == 1 << size { size += 1 }
                            next += 1
                        } else {
                            emit(clear)
                            keys.update(repeating: -1)
                            size = 9
                            next = 258
                        }
                        prefix = pixel
                    }
                }
            }
        }
        emit(prefix)
        // The reader adds one more entry here, which can make the codes grow.
        if next == 1 << size, size < 12 { size += 1 }
        emit(end)
        if used > 0 { push(UInt8(bits & 0xFF)) }
        if !block.isEmpty { data.append(UInt8(block.count)); data += block }
        data.append(0)
    }
}
