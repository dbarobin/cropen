import CoreGraphics

/// The geometry of dragging out an area. Points are from the top left of the display.
public struct AreaSelection: Equatable, Sendable {
    public let bounds: CGSize
    /// Pixels per point.
    public let scale: Double
    private var anchor: CGPoint
    private var corner: CGPoint
    /// Width divided by height while the shape is locked.
    private var ratio: Double?

    public init(at point: CGPoint, bounds: CGSize, scale: Double) {
        self.bounds = bounds
        self.scale = scale
        anchor = .zero
        corner = .zero
        anchor = snap(point)
        corner = anchor
    }

    private func snap(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (min(max(point.x, 0), bounds.width) * scale).rounded() / scale,
                y: (min(max(point.y, 0), bounds.height) * scale).rounded() / scale)
    }

    public var rect: CGRect {
        CGRect(x: min(anchor.x, corner.x), y: min(anchor.y, corner.y), width: abs(corner.x - anchor.x), height: abs(corner.y - anchor.y))
    }

    /// The size in image pixels.
    public var pixelSize: (width: Int, height: Int) { (Int((rect.width * scale).rounded()), Int((rect.height * scale).rounded())) }

    public mutating func drag(to point: CGPoint) {
        guard let ratio, ratio > 0 else { corner = snap(point); return }
        let right = point.x >= anchor.x, down = point.y >= anchor.y
        let roomX = right ? bounds.width - anchor.x : anchor.x, roomY = down ? bounds.height - anchor.y : anchor.y
        var width = max(abs(point.x - anchor.x), abs(point.y - anchor.y) * ratio)
        width = min(width, roomX, roomY * ratio)
        corner = snap(CGPoint(x: anchor.x + (right ? width : -width), y: anchor.y + (down ? width : -width) / ratio))
    }

    /// Moves the whole area and keeps it on the display.
    public mutating func move(by delta: CGVector) {
        let rect = rect
        let dx = min(max(delta.dx, -rect.minX), bounds.width - rect.maxX), dy = min(max(delta.dy, -rect.minY), bounds.height - rect.maxY)
        let size = CGVector(dx: corner.x - anchor.x, dy: corner.y - anchor.y)
        anchor = snap(CGPoint(x: anchor.x + dx, y: anchor.y + dy))
        corner = CGPoint(x: anchor.x + size.dx, y: anchor.y + size.dy)
    }

    /// Keeps the current shape, or a square when there is none yet.
    public mutating func lockShape(_ locked: Bool) {
        guard locked else { ratio = nil; return }
        guard ratio == nil else { return }
        ratio = rect.width >= 8 && rect.height >= 8 ? rect.width / rect.height : 1
    }
}
