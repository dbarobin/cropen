import CoreGraphics
import CoreText
import CropenCore
import Foundation

/// Moving, resizing and hitting annotations.
extension Annotation {
    public var bounds: CGRect {
        switch shape {
        case .arrow(let a, let b), .line(let a, let b), .ruler(let a, let b): CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        case .rectangle(let rect, _), .ellipse(let rect), .spotlight(let rect): rect
        case .text(let text, let origin, let size, let plate): TextLayout(text, size: size, hasPlate: plate).frame(at: origin)
        case .step(_, let center, let radius): CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        case .highlight(let points), .freehand(let points): Self.box(points)
        }
    }

    private static func box(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        return points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    /// A spotlight darkens the rest of the image, and a highlight marks something in it.
    var growsCanvas: Bool {
        switch shape {
        case .spotlight, .highlight: false
        default: true
        }
    }

    /// The ends of a line, or `nil` for shapes that are resized by their frame.
    public var ends: (CGPoint, CGPoint)? {
        switch shape {
        case .arrow(let a, let b), .line(let a, let b), .ruler(let a, let b): (a, b)
        default: nil
        }
    }

    /// Text and steps keep their proportions, so they only have corners to pull.
    public var keepsProportions: Bool {
        switch shape {
        case .text, .step: true
        default: false
        }
    }

    public mutating func setEnds(_ a: CGPoint, _ b: CGPoint) {
        switch shape {
        case .arrow: shape = .arrow(from: a, to: b)
        case .line: shape = .line(from: a, to: b)
        case .ruler: shape = .ruler(from: a, to: b)
        default: break
        }
    }

    public mutating func move(by d: CGVector) {
        func moved(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + d.dx, y: p.y + d.dy) }
        switch shape {
        case .arrow(let a, let b), .line(let a, let b), .ruler(let a, let b): setEnds(moved(a), moved(b))
        case .rectangle(let rect, let radius): shape = .rectangle(rect.offsetBy(dx: d.dx, dy: d.dy), radius: radius)
        case .ellipse(let rect): shape = .ellipse(rect.offsetBy(dx: d.dx, dy: d.dy))
        case .spotlight(let rect): shape = .spotlight(rect.offsetBy(dx: d.dx, dy: d.dy))
        case .text(let text, let origin, let size, let plate): shape = .text(text, origin: moved(origin), size: size, plate: plate)
        case .step(let number, let center, let radius): shape = .step(number, center: moved(center), radius: radius)
        case .highlight(let points): shape = .highlight(points.map(moved))
        case .freehand(let points): shape = .freehand(points.map(moved))
        }
    }

    /// Fits what was in `old` into `new`.
    public mutating func resize(from old: CGRect, to new: CGRect) {
        func moved(_ p: CGPoint) -> CGPoint {
            CGPoint(x: new.minX + (old.width > 0 ? (p.x - old.minX) / old.width * new.width : 0), y: new.minY + (old.height > 0 ? (p.y - old.minY) / old.height * new.height : 0))
        }
        switch shape {
        case .arrow(let a, let b), .line(let a, let b), .ruler(let a, let b): setEnds(moved(a), moved(b))
        case .rectangle(_, let radius): shape = .rectangle(new, radius: radius)
        case .ellipse: shape = .ellipse(new)
        case .spotlight: shape = .spotlight(new)
        case .text(let text, _, let size, let plate): shape = .text(text, origin: new.origin, size: max(size * new.height / max(old.height, 1), 8), plate: plate)
        case .step(let number, _, _): shape = .step(number, center: CGPoint(x: new.midX, y: new.midY), radius: max(min(new.width, new.height) / 2, 6))
        case .highlight(let points): shape = .highlight(points.map(moved))
        case .freehand(let points): shape = .freehand(points.map(moved))
        }
    }

    /// Whether a click at `point` means this annotation. `slack` makes thin lines easy to hit.
    public func isHit(_ point: CGPoint, slack: Double) -> Bool {
        func nearLine(_ path: CGPath, _ width: Double) -> Bool {
            path.copy(strokingWithWidth: width + slack * 2, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(point)
        }
        switch shape {
        case .text, .step: return bounds.insetBy(dx: -slack, dy: -slack).contains(point)
        case .spotlight(let rect): return nearLine(CGPath(rect: rect, transform: nil), slack) || rect.contains(point)
        case .rectangle(let rect, _), .ellipse(let rect):
            // Between an outer and an inner outline. Stroking the path fails when the shape is smaller than the slack.
            func outline(_ distance: Double) -> CGPath? {
                let rect = rect.insetBy(dx: -distance, dy: -distance)
                guard !rect.isNull, rect.width > 0, rect.height > 0 else { return nil }
                if case .ellipse = shape { return CGPath(ellipseIn: rect, transform: nil) }
                return CGPath(rect: rect, transform: nil)
            }
            let reach = style.width / 2 + slack
            guard outline(reach)?.contains(point) == true else { return false }
            return style.isFilled || outline(-reach)?.contains(point) != true
        case .highlight: return nearLine(Ink.path(of: self), Ink.highlightWidth(style))
        case .arrow, .line, .ruler, .freehand: return nearLine(Ink.path(of: self), style.width)
        }
    }
}

/// The lines of a text annotation. The same layout measures and draws.
struct TextLayout {
    let lines: [CTLine]
    let size: Double
    let hasPlate: Bool

    static func font(_ size: Double) -> CTFont { CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil) }

    init(_ text: String, size: Double, hasPlate: Bool, color: CGColor = CGColor(gray: 0, alpha: 1)) {
        self.size = size
        self.hasPlate = hasPlate
        let attributes: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): Self.font(size), .init(kCTForegroundColorAttributeName as String): color]
        lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { CTLineCreateWithAttributedString(NSAttributedString(string: String($0), attributes: attributes)) }
    }

    var lineHeight: Double { size * 1.25 }
    var inset: CGSize { hasPlate ? CGSize(width: size * 0.45, height: size * 0.25) : .zero }
    private var width: Double { lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0 }

    func frame(at origin: CGPoint) -> CGRect {
        CGRect(x: origin.x, y: origin.y, width: max(width, size * 0.5) + inset.width * 2, height: Double(max(lines.count, 1)) * lineHeight + inset.height * 2)
    }

    /// `context` has its origin at the top left.
    func draw(at origin: CGPoint, in context: CGContext) {
        for (index, line) in lines.enumerated() {
            context.saveGState()
            context.translateBy(x: origin.x + inset.width, y: origin.y + inset.height + (Double(index) + 0.78) * lineHeight)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }
}
