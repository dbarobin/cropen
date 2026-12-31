import CoreGraphics
import CoreText
import CropenCore
import Foundation

/// Draws annotations, both in the editor and in exported images. The context has its origin at the top left.
public enum Ink {
    public static func highlightWidth(_ style: InkStyle) -> Double { style.width * 5 }

    /// - Parameter multiplied: whether to blend here, or to leave that to the layer it is drawn in.
    public static func drawHighlights(_ annotations: [Annotation], in context: CGContext, multiplied: Bool) {
        for annotation in annotations {
            guard case .highlight = annotation.shape else { continue }
            context.saveGState()
            if multiplied { context.setBlendMode(.multiply) }
            context.addPath(path(of: annotation))
            context.setStrokeColor(annotation.style.color.cgColor)
            context.setLineWidth(highlightWidth(annotation.style))
            context.setLineCap(.butt)
            context.setLineJoin(.round)
            context.strokePath()
            context.restoreGState()
        }
    }

    /// Darkens everything inside `area` but the spotlights.
    public static func drawSpotlights(_ annotations: [Annotation], over area: CGPath, in context: CGContext) {
        guard let shade = shade(annotations, over: area) else { return }
        context.addPath(shade)
        context.setFillColor(shadeColor)
        context.fillPath()
    }

    /// One annotation as an image of its own, and where that goes. The editor shows these, so they match the export.
    public static func layer(_ annotation: Annotation) -> (image: CGImage, frame: CGRect)? {
        var margin = annotation.style.width * 3 + 4
        if case .highlight = annotation.shape { margin = highlightWidth(annotation.style) }
        if case .ruler = annotation.shape { margin += max(annotation.style.width * 10, 60) }
        let frame = annotation.bounds.insetBy(dx: -margin, dy: -margin).integral
        guard frame.width < 30_000, frame.height < 60_000, let context = try? Renderer.bitmap(Int(frame.width), Int(frame.height), Renderer.sRGB) else { return nil }
        context.translateBy(x: -frame.minX, y: frame.maxY)
        context.scaleBy(x: 1, y: -1)
        drawHighlights([annotation], in: context, multiplied: false)
        draw([annotation], in: context)
        return context.makeImage().map { ($0, frame) }
    }

    /// `area` without the spotlights.
    public static func shade(_ annotations: [Annotation], over area: CGPath) -> CGPath? {
        let spots = annotations.compactMap { if case .spotlight(let rect) = $0.shape { spot(rect) } else { nil } }
        return spots.isEmpty ? nil : spots.reduce(area) { $0.subtracting($1) }
    }
    public static let shadeColor = CGColor(srgbRed: 0.03, green: 0.07, blue: 0.08, alpha: 0.6)
    private static func spot(_ rect: CGRect) -> CGPath {
        let radius = min(rect.width, rect.height, 48) / 6
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    public static func draw(_ annotations: [Annotation], in context: CGContext) {
        for annotation in annotations {
            context.saveGState()
            if annotation.style.hasShadow {
                let size = max(annotation.style.width, 4)
                context.setShadow(offset: .zero, blur: size * 1.4, color: CGColor(gray: 0, alpha: 0.38))
                context.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            draw(annotation, in: context)
            if annotation.style.hasShadow { context.endTransparencyLayer() }
            context.restoreGState()
        }
    }

    private static func draw(_ annotation: Annotation, in context: CGContext) {
        let style = annotation.style
        context.setStrokeColor(style.color.cgColor)
        context.setFillColor(style.color.cgColor)
        context.setLineWidth(style.width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        switch annotation.shape {
        case .highlight, .spotlight: break
        case .arrow(let from, let to):
            context.addPath(arrow(from: from, to: to, width: style.width))
            context.fillPath()
        case .line, .freehand:
            context.addPath(path(of: annotation))
            context.strokePath()
        case .rectangle, .ellipse:
            context.addPath(path(of: annotation))
            if style.isFilled { context.fillPath() } else { context.strokePath() }
        case .text(let text, let origin, let size, let plate):
            let layout = TextLayout(text, size: size, hasPlate: plate, color: plate ? contrast(style.color) : style.color.cgColor)
            if plate {
                context.addPath(CGPath(roundedRect: layout.frame(at: origin), cornerWidth: size * 0.3, cornerHeight: size * 0.3, transform: nil))
                context.fillPath()
            }
            layout.draw(at: origin, in: context)
        case .step(let number, let center, let radius):
            context.fillEllipse(in: annotation.bounds)
            label("\(number)", at: center, size: radius * (number > 99 ? 0.8 : number > 9 ? 1 : 1.2), color: contrast(style.color), in: context)
        case .ruler(let from, let to): ruler(from: from, to: to, style: style, in: context)
        }
    }

    /// Black or white, whichever is easier to read on `color`.
    static func contrast(_ color: InkColor) -> CGColor {
        0.299 * color.red + 0.587 * color.green + 0.114 * color.blue > 0.62 ? InkColor(hex: 0x1B2326).cgColor : InkColor.white.cgColor
    }

    private static func label(_ text: String, at center: CGPoint, size: Double, color: CGColor, in context: CGContext) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .init(kCTFontAttributeName as String): TextLayout.font(size), .init(kCTForegroundColorAttributeName as String): color,
        ]))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.saveGState()
        context.translateBy(x: center.x - width / 2, y: center.y + size * 0.36)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }

    // MARK: Shapes

    static func path(of annotation: Annotation) -> CGPath {
        let path = CGMutablePath()
        switch annotation.shape {
        case .arrow(let a, let b), .line(let a, let b), .ruler(let a, let b):
            path.move(to: a)
            path.addLine(to: b)
        case .rectangle(let rect, let radius):
            let radius = min(radius, rect.width / 2, rect.height / 2)
            path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
        case .ellipse(let rect): path.addEllipse(in: rect)
        case .highlight(let points), .freehand(let points): smooth(points, path)
        case .text, .step, .spotlight: path.addRect(annotation.bounds)
        }
        return path
    }

    /// A curve through all points (Catmull-Rom).
    private static func smooth(_ points: [CGPoint], _ path: CGMutablePath) {
        guard let first = points.first else { return }
        path.move(to: first)
        guard points.count > 2 else {
            path.addLine(to: points.last!)
            return
        }
        for index in 0..<points.count - 1 {
            let before = points[max(index - 1, 0)], a = points[index], b = points[index + 1], after = points[min(index + 2, points.count - 1)]
            path.addCurve(to: b, control1: CGPoint(x: a.x + (b.x - before.x) / 6, y: a.y + (b.y - before.y) / 6),
                          control2: CGPoint(x: b.x - (after.x - a.x) / 6, y: b.y - (after.y - a.y) / 6))
        }
    }

    /// Thin at the start, and as wide as the line where the head begins.
    static func arrow(from: CGPoint, to: CGPoint, width: Double) -> CGPath {
        let length = hypot(to.x - from.x, to.y - from.y), path = CGMutablePath()
        guard length > 0.5 else { return path }
        let head = min(width * 4.6, length * 0.6), wing = head * 0.44, neck = head * 0.82
        let body = min(width * 0.62, wing * 0.6), tail = body * 0.35
        let angle = atan2(to.y - from.y, to.x - from.x)
        let place = CGAffineTransform(translationX: from.x, y: from.y).rotated(by: angle)
        path.addArc(center: .zero, radius: tail, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: false, transform: place)
        for point in [CGPoint(x: length - neck, y: -body), CGPoint(x: length - head, y: -wing), CGPoint(x: length, y: 0), CGPoint(x: length - head, y: wing), CGPoint(x: length - neck, y: body)] {
            path.addLine(to: point, transform: place)
        }
        path.closeSubpath()
        return path
    }

    private static func ruler(from: CGPoint, to: CGPoint, style: InkStyle, in context: CGContext) {
        let length = hypot(to.x - from.x, to.y - from.y)
        guard length > 0.5 else { return }
        let width = max(style.width * 0.5, 1), tick = max(style.width * 2, 6)
        let normal = CGPoint(x: -(to.y - from.y) / length * tick, y: (to.x - from.x) / length * tick)
        context.setLineWidth(width)
        context.setLineCap(.butt)
        context.move(to: from)
        context.addLine(to: to)
        for end in [from, to] {
            context.move(to: CGPoint(x: end.x - normal.x, y: end.y - normal.y))
            context.addLine(to: CGPoint(x: end.x + normal.x, y: end.y + normal.y))
        }
        context.strokePath()
        let size = max(style.width * 3.4, 18), text = "\(Int(length.rounded())) px"
        let layout = TextLayout(text, size: size, hasPlate: true, color: contrast(style.color))
        let frame = layout.frame(at: .zero), middle = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        let origin = CGPoint(x: middle.x - frame.width / 2, y: middle.y - frame.height / 2)
        context.addPath(CGPath(roundedRect: CGRect(origin: origin, size: frame.size), cornerWidth: size * 0.3, cornerHeight: size * 0.3, transform: nil))
        context.fillPath()
        layout.draw(at: origin, in: context)
    }
}
