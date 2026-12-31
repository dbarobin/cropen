import AppKit
import CropenCore
import CropenRender
import Observation

/// The image and its redactions. One unit is one image pixel, from the top left.
final class CanvasView: NSView {
    private let editor: EditorModel
    private let picture = CALayer()
    private let patches = CALayer()
    private let outlines = CAShapeLayer()
    private let handles = CAShapeLayer()
    private var drawn: [UUID: (layer: CALayer, redaction: Redaction)] = [:]
    private var drawnImage: CGImage?

    private enum Drag {
        case create(from: CGPoint, id: UUID?)
        case move(last: CGPoint)
        case resize(UUID, fixed: CGPoint, horizontal: Bool, vertical: Bool, from: CGRect)
    }
    private var drag: Drag?

    init(editor: EditorModel) {
        self.editor = editor
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        outlines.fillColor = nil
        for layer in [picture, patches, outlines, handles] as [CALayer] { self.layer?.addSublayer(layer) }
        follow()
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func follow() {
        withObservationTracking { sync() } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }

    // MARK: Drawing

    /// Called on every change, and directly when the size of the image is needed at once.
    func sync() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        syncPicture()
        syncPatches()
        syncOutlines()
        setAccessibilityLabel(tr("editor.canvas", editor.document.redactions.count))
    }

    private func syncPicture() {
        guard let image = editor.capture?.image, image !== drawnImage else { return }
        drawnImage = image
        setFrameSize(NSSize(width: image.width, height: image.height))
        // Strips, because a layer cannot hold a very tall image.
        let strip = 4096
        picture.sublayers = stride(from: 0, to: image.height, by: strip).map { y in
            let layer = CALayer(), height = min(strip, image.height - y)
            layer.contents = image.height <= strip ? image : image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: height))
            layer.frame = CGRect(x: 0, y: y, width: image.width, height: height)
            layer.minificationFilter = .trilinear
            layer.magnificationFilter = .nearest
            return layer
        }
        for item in drawn.values { item.layer.removeFromSuperlayer() }
        drawn = [:]
    }

    private func syncPatches() {
        guard let image = drawnImage else { return }
        let redactions = editor.document.redactions
        for id in Set(drawn.keys).subtracting(redactions.map(\.id)) { drawn.removeValue(forKey: id)?.layer.removeFromSuperlayer() }
        for (index, redaction) in redactions.enumerated() {
            if let item = drawn[redaction.id], item.redaction == redaction { item.layer.zPosition = CGFloat(index); continue }
            let layer = drawn[redaction.id]?.layer ?? CALayer()
            layer.contents = try? Renderer.patch(for: redaction, in: image)
            layer.frame = Renderer.area(of: redaction, in: image)
            layer.magnificationFilter = .nearest
            layer.zPosition = CGFloat(index)
            if layer.superlayer == nil { patches.addSublayer(layer) }
            drawn[redaction.id] = (layer, redaction)
        }
    }

    private var pointSize: CGFloat { 1 / max(editor.zoom, 0.001) }

    private func syncOutlines() {
        let unit = pointSize, lines = CGMutablePath(), dots = CGMutablePath()
        let selected = editor.document.redactions.filter { editor.selection.contains($0.id) }
        for redaction in selected { lines.addRect(redaction.rect.insetBy(dx: -unit, dy: -unit)) }
        if selected.count == 1, let rect = selected.first?.rect {
            for handle in Self.handles { dots.addEllipse(in: CGRect(center: rect.point(handle), radius: 4 * unit)) }
        }
        var accent = Theme.accentNS.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { accent = Theme.accentNS.cgColor }
        outlines.path = lines
        outlines.strokeColor = accent
        outlines.lineWidth = 1.5 * unit
        handles.path = dots
        handles.fillColor = .white
        handles.strokeColor = accent
        handles.lineWidth = 1.5 * unit
        outlines.zPosition = 1
        handles.zPosition = 2
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncOutlines()
    }

    // MARK: Pointer

    /// The corners and the middle of each side, as fractions of the size.
    private static let handles = [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 0.5),
                                  CGPoint(x: 1, y: 0.5), CGPoint(x: 0, y: 1), CGPoint(x: 0.5, y: 1), CGPoint(x: 1, y: 1)]

    private func redaction(at point: CGPoint) -> Redaction? { editor.document.redactions.last { $0.rect.insetBy(dx: -2, dy: -2).contains(point) } }

    override func resetCursorRects() { addCursorRect(visibleRect, cursor: editor.tool == .redact ? .crosshair : .arrow) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard editor.capture != nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        editor.beginGesture()
        if editor.selection.count == 1, let selected = editor.document.redactions.first(where: { editor.selection.contains($0.id) }),
           let handle = Self.handles.first(where: { selected.rect.point($0).distance(to: point) < 9 * pointSize }) {
            drag = .resize(selected.id, fixed: selected.rect.point(CGPoint(x: 1 - handle.x, y: 1 - handle.y)),
                           horizontal: handle.x != 0.5, vertical: handle.y != 0.5, from: selected.rect)
        } else if let hit = redaction(at: point), editor.tool == .select || editor.selection.contains(hit.id) || event.modifierFlags.contains(.shift) {
            if event.modifierFlags.contains(.shift) {
                editor.selection.formSymmetricDifference([hit.id])
            } else if !editor.selection.contains(hit.id) {
                editor.selection = [hit.id]
            }
            drag = .move(last: point)
        } else {
            editor.selection = []
            if editor.tool == .redact { drag = .create(from: point, id: nil) }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        autoscroll(with: event)
        let point = convert(event.locationInWindow, from: nil)
        switch drag {
        case .create(let from, let id):
            let end = bounds.clamp(point), start = bounds.clamp(from)
            let rect = CGRect(from: start, to: event.modifierFlags.contains(.shift) ? start.square(toward: end) : end)
            guard rect.width >= 1, rect.height >= 1 else { return }
            if let id { editor.setRect(rect, for: id) } else { drag = .create(from: from, id: editor.add(rect)) }
        case .move(let last):
            editor.moveSelection(by: CGVector(dx: point.x - last.x, dy: point.y - last.y))
            drag = .move(last: point)
        case .resize(let id, let fixed, let horizontal, let vertical, let old):
            let rect = CGRect(from: CGPoint(x: horizontal ? fixed.x : old.minX, y: vertical ? fixed.y : old.minY),
                              to: CGPoint(x: horizontal ? point.x : old.maxX, y: vertical ? point.y : old.maxY))
            if rect.width >= 2, rect.height >= 2 { editor.setRect(rect, for: id) }
        case nil: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        if case .create(let from, let id) = drag {
            if let id, let made = editor.document.redactions.first(where: { $0.id == id }) {
                // Too small to be meant.
                if made.rect.width < 4 * pointSize || made.rect.height < 4 * pointSize { editor.deleteSelection() }
            } else if let hit = redaction(at: from) {
                editor.selection = [hit.id]
            }
        }
        drag = nil
        editor.endGesture()
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 51, 117: editor.deleteSelection()
        case 123: move(-step, 0)
        case 124: move(step, 0)
        case 125: move(0, step)
        case 126: move(0, -step)
        case 53: if editor.selection.isEmpty { window?.performClose(nil) } else { editor.selection = [] }
        default:
            guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return super.keyDown(with: event) }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "v": editor.tool = .select
            case "m": pick(.pixelate)
            case "b": pick(.blur)
            case "k": pick(.blackout)
            case "r": editor.redactAutomatically()
            default: super.keyDown(with: event)
            }
        }
        window?.invalidateCursorRects(for: self)
    }

    private func pick(_ kind: RedactionKind) {
        editor.tool = .redact
        editor.choose(kind)
    }

    private func move(_ dx: CGFloat, _ dy: CGFloat) { editor.moveSelection(by: CGVector(dx: dx, dy: dy)) }

    override func selectAll(_ sender: Any?) { editor.selection = Set(editor.document.redactions.map(\.id)) }
}

extension CGRect {
    init(center: CGPoint, radius: CGFloat) { self.init(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2) }
    init(from a: CGPoint, to b: CGPoint) { self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }
    func point(_ fraction: CGPoint) -> CGPoint { CGPoint(x: minX + width * fraction.x, y: minY + height * fraction.y) }
    func clamp(_ point: CGPoint) -> CGPoint { CGPoint(x: min(max(point.x, minX), maxX), y: min(max(point.y, minY), maxY)) }
}

extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }
    func square(toward end: CGPoint) -> CGPoint {
        let side = max(abs(end.x - x), abs(end.y - y))
        return CGPoint(x: x + (end.x < x ? -side : side), y: y + (end.y < y ? -side : side))
    }
}
