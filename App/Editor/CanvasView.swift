import AppKit
import CropenCore
import CropenRender
import Observation

/// The image and everything on it. One unit is one image pixel, counted from the top left of the original image.
final class CanvasView: NSView {
    private let editor: EditorModel
    /// Called when the visible area has another size.
    var onResize: () -> Void = {}

    private let backdrop = CALayer()
    private let cast = CALayer()
    private let card = CALayer()
    private let picture = CALayer()
    private let patches = CALayer()
    private let border = CALayer()
    private let shade = CAShapeLayer()
    private let ink = CALayer()
    private let cropShade = CAShapeLayer()
    private let outlines = CAShapeLayer()
    private let handles = CAShapeLayer()
    private let lens = LensLayer()

    private var drawnImage: CGImage?
    private var drawnPatches: [UUID: (layer: CALayer, redaction: Redaction)] = [:]
    private var drawnInk: [UUID: (layer: CALayer, annotation: Annotation)] = [:]
    private var drawnBackdrop: (fill: Backdrop.Fill, size: CGSize, hasWallpaper: Bool)?
    private var area = CGRect.zero
    private var textBox: TextBox?

    private enum Drag {
        case redact(from: CGPoint, id: UUID?)
        case draw(from: CGPoint, id: UUID?)
        case stroke(UUID, [CGPoint])
        case move(last: CGPoint)
        case resizeRedaction(UUID, Frame)
        case resizeInk(Annotation, Frame)
        case end(Annotation, movesFirst: Bool)
        case crop(from: CGPoint)
        case moveCrop(last: CGPoint)
        case resizeCrop(Frame)
    }
    /// A frame that is pulled at one of its handles.
    private struct Frame {
        let old: CGRect, handle: CGPoint
        func rect(to point: CGPoint, keepsProportions: Bool) -> CGRect {
            let fixed = old.point(CGPoint(x: 1 - handle.x, y: 1 - handle.y))
            if keepsProportions {
                let factor = max(abs(point.x - fixed.x) / max(old.width, 1), abs(point.y - fixed.y) / max(old.height, 1), 0.05)
                let size = CGSize(width: old.width * factor, height: old.height * factor)
                return CGRect(x: handle.x == 0 ? fixed.x - size.width : fixed.x, y: handle.y == 0 ? fixed.y - size.height : fixed.y, width: size.width, height: size.height)
            }
            return CGRect(from: CGPoint(x: handle.x == 0.5 ? old.minX : fixed.x, y: handle.y == 0.5 ? old.minY : fixed.y),
                          to: CGPoint(x: handle.x == 0.5 ? old.maxX : point.x, y: handle.y == 0.5 ? old.maxY : point.y))
        }
    }
    private var drag: Drag?

    init(editor: EditorModel) {
        self.editor = editor
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        clipsToBounds = false
        card.masksToBounds = true
        card.sublayers = [picture, patches]
        layerUsesCoreImageFilters = true
        shade.fillColor = Ink.shadeColor
        cropShade.fillRule = .evenOdd
        cropShade.fillColor = NSColor(hex: 0x0B161A, alpha: 0.55).cgColor
        outlines.fillColor = nil
        handles.fillColor = .white
        lens.contentsScale = 2
        for (index, layer) in ([backdrop, cast, card, border, shade, ink, cropShade, outlines, handles, lens] as [CALayer]).enumerated() {
            layer.zPosition = CGFloat(index) * 0.1
            self.layer?.addSublayer(layer)
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        editor.finishTyping = { [weak self] in self?.finishTyping() }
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
        syncArea()
        syncPicture()
        syncCard()
        syncPatches()
        syncInk()
        syncOutlines()
        lens.isHidden = editor.tool != .eyedropper || editor.picked == nil
        window?.invalidateCursorRects(for: self)
        setAccessibilityLabel(tr("editor.canvas", editor.document.redactions.count + editor.document.annotations.count))
    }

    private func syncArea() {
        let wanted = editor.visibleArea
        // Moving the canvas while something is dragged on it would pull it away from the pointer.
        guard !editor.isGesturing, editor.typing == nil, wanted != area, wanted.width > 0 else { return }
        area = wanted
        setFrameSize(wanted.size)
        setBoundsSize(wanted.size)
        setBoundsOrigin(wanted.origin)
        onResize()
    }

    private func syncPicture() {
        guard let image = editor.capture?.image, image !== drawnImage else { return }
        drawnImage = image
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
        for item in drawnPatches.values { item.layer.removeFromSuperlayer() }
        for item in drawnInk.values { item.layer.removeFromSuperlayer() }
        drawnPatches = [:]
        drawnInk = [:]
    }

    /// The backdrop, and the rounded card with the image on it.
    private func syncCard() {
        guard let layout = editor.layout else { return }
        let isCropping = editor.tool == .crop, look = isCropping ? nil : editor.document.backdrop, scale = editor.scale
        let canvas = isCropping ? area : layout.canvas, radius = isCropping ? 0 : layout.radius
        card.frame = canvas
        card.bounds = canvas
        // Rounding the layer itself leaves black corners when there are opaque layers inside.
        if radius > 0 {
            let mask = card.mask as? CAShapeLayer ?? CAShapeLayer()
            mask.path = CGPath(roundedRect: canvas, cornerWidth: radius, cornerHeight: radius, transform: nil)
            card.mask = mask
        } else { card.mask = nil }
        ink.frame = canvas
        ink.bounds = canvas
        ink.cornerRadius = radius
        ink.masksToBounds = !isCropping && !editor.document.growsToFit
        for layer in [cast, border] {
            layer.frame = canvas
            layer.isHidden = look == nil
        }
        backdrop.isHidden = look == nil
        shade.path = isCropping ? nil : Ink.shade(editor.document.annotations, over: CGPath(roundedRect: canvas, cornerWidth: radius, cornerHeight: radius, transform: nil))
        guard let look else { return }
        cast.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: canvas.size), cornerWidth: radius, cornerHeight: radius, transform: nil)
        cast.shadowOpacity = Float(0.7 * look.shadow)
        cast.shadowRadius = 20 * scale * look.shadow
        cast.shadowOffset = CGSize(width: 0, height: 10 * scale)
        cast.shadowColor = .black
        border.cornerRadius = radius
        border.borderWidth = look.hasBorder ? scale / 2 : 0
        border.borderColor = CGColor(gray: 1, alpha: 0.35)
        backdrop.frame = layout.outer
        let hasWallpaper = editor.wallpaper != nil
        if drawnBackdrop?.fill != look.fill || drawnBackdrop?.size != layout.outer.size || drawnBackdrop?.hasWallpaper != hasWallpaper {
            drawnBackdrop = (look.fill, layout.outer.size, hasWallpaper)
            backdrop.contents = Renderer.preview(look.fill, size: layout.outer.size, wallpaper: editor.wallpaper)
        }
    }

    private func syncPatches() {
        guard let image = drawnImage else { return }
        let redactions = editor.document.redactions
        for id in Set(drawnPatches.keys).subtracting(redactions.map(\.id)) { drawnPatches.removeValue(forKey: id)?.layer.removeFromSuperlayer() }
        for (index, redaction) in redactions.enumerated() {
            if let item = drawnPatches[redaction.id], item.redaction == redaction { item.layer.zPosition = CGFloat(index); continue }
            let layer = drawnPatches[redaction.id]?.layer ?? CALayer()
            layer.contents = try? Renderer.patch(for: redaction, in: image)
            layer.frame = Renderer.area(of: redaction, in: image)
            layer.magnificationFilter = .nearest
            layer.zPosition = CGFloat(index)
            if layer.superlayer == nil { patches.addSublayer(layer) }
            drawnPatches[redaction.id] = (layer, redaction)
        }
    }

    private func syncInk() {
        let annotations = editor.document.annotations
        for id in Set(drawnInk.keys).subtracting(annotations.map(\.id)) { drawnInk.removeValue(forKey: id)?.layer.removeFromSuperlayer() }
        for (index, annotation) in annotations.enumerated() where annotation.tool != .spotlight {
            // Highlighter darkens the image itself, below everything else.
            let isMarker = annotation.tool == .highlighter, order = CGFloat(index)
            if let item = drawnInk[annotation.id], item.annotation == annotation {
                item.layer.zPosition = order
                item.layer.isHidden = editor.typing == annotation.id
                continue
            }
            guard let drawn = Ink.layer(annotation) else { continue }
            let layer = drawnInk[annotation.id]?.layer ?? CALayer()
            layer.contents = drawn.image
            layer.frame = drawn.frame
            layer.magnificationFilter = .nearest
            layer.minificationFilter = .trilinear
            layer.zPosition = order
            layer.isHidden = editor.typing == annotation.id
            if isMarker { layer.compositingFilter = "multiplyBlendMode" }
            if layer.superlayer == nil { (isMarker ? card : ink).addSublayer(layer) }
            drawnInk[annotation.id] = (layer, annotation)
        }
    }

    private var pointSize: CGFloat { 1 / max(editor.zoom, 0.001) }

    private func syncOutlines() {
        let unit = pointSize, lines = CGMutablePath(), dots = CGMutablePath()
        if editor.tool == .crop {
            let rect = editor.document.crop ?? editor.imageBounds, all = CGMutablePath()
            all.addRect(area.union(rect))
            all.addRect(rect)
            cropShade.path = all
            lines.addRect(rect)
            for part in [1.0 / 3, 2.0 / 3] {
                lines.move(to: rect.point(CGPoint(x: part, y: 0)))
                lines.addLine(to: rect.point(CGPoint(x: part, y: 1)))
                lines.move(to: rect.point(CGPoint(x: 0, y: part)))
                lines.addLine(to: rect.point(CGPoint(x: 1, y: part)))
            }
        } else {
            cropShade.path = nil
            for id in editor.selection where id != editor.typing {
                if let annotation = editor.annotation(id) {
                    if annotation.ends == nil { lines.addRect(annotation.bounds.insetBy(dx: -unit - annotation.style.width / 2, dy: -unit - annotation.style.width / 2)) }
                } else if let rect = editor.frame(of: id) { lines.addRect(rect.insetBy(dx: -unit, dy: -unit)) }
            }
        }
        for (_, point) in handlePoints { dots.addEllipse(in: CGRect(center: point, radius: 4 * unit)) }
        var accent = Theme.accentNS.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { accent = Theme.accentNS.cgColor }
        outlines.path = lines
        outlines.strokeColor = editor.tool == .crop ? CGColor(gray: 1, alpha: 0.8) : accent
        outlines.lineWidth = (editor.tool == .crop ? 1 : 1.5) * unit
        handles.path = dots
        handles.strokeColor = accent
        handles.lineWidth = 1.5 * unit
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncOutlines()
    }

    // MARK: Handles

    /// The corners and the middle of each side, as fractions of the size.
    private static let corners = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), CGPoint(x: 1, y: 1)]
    private static let sides = [CGPoint(x: 0.5, y: 0), CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5), CGPoint(x: 0.5, y: 1)]

    /// The handles and where they are. For lines they are the start (0, 0) and the end (1, 1).
    private var handlePoints: [(handle: CGPoint, place: CGPoint)] {
        func around(_ rect: CGRect, _ handles: [CGPoint]) -> [(handle: CGPoint, place: CGPoint)] { handles.map { ($0, rect.point($0)) } }
        if editor.tool == .crop { return around(editor.document.crop ?? editor.imageBounds, Self.corners + Self.sides) }
        guard editor.selection.count == 1, let id = editor.selection.first, id != editor.typing else { return [] }
        guard let annotation = editor.annotation(id) else { return editor.frame(of: id).map { around($0, Self.corners + Self.sides) } ?? [] }
        if let (start, end) = annotation.ends { return [(CGPoint(x: 0, y: 0), start), (CGPoint(x: 1, y: 1), end)] }
        return around(annotation.bounds, annotation.keepsProportions ? Self.corners : Self.corners + Self.sides)
    }

    private func handle(at point: CGPoint) -> CGPoint? {
        handlePoints.filter { $0.place.distance(to: point) < 9 * pointSize }.min { $0.place.distance(to: point) < $1.place.distance(to: point) }?.handle
    }

    // MARK: Pointer

    override func resetCursorRects() {
        let cursor: NSCursor = switch editor.tool {
        case .select: .arrow
        case .text: .iBeam
        default: .crosshair
        }
        addCursorRect(visibleRect, cursor: cursor)
    }

    override func mouseMoved(with event: NSEvent) {
        guard editor.tool == .eyedropper else { return }
        pick(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) { if editor.tool == .eyedropper { editor.picked = nil } }

    private func pick(at point: CGPoint) {
        guard let image = editor.capture?.image, let color = ImageFile.color(image, x: Int(point.x.rounded(.down)), y: Int(point.y.rounded(.down))) else {
            editor.picked = nil
            return
        }
        editor.picked = color
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let unit = pointSize, size = CGSize(width: lens.bounds.width * unit, height: lens.bounds.height * unit), visible = visibleRect
        lens.show(image, at: point)
        lens.transform = CATransform3DMakeScale(unit, unit, 1)
        lens.position = CGPoint(x: point.x + 20 * unit + size.width > visible.maxX ? point.x - 20 * unit - size.width : point.x + 20 * unit,
                                y: point.y + 20 * unit + size.height > visible.maxY - 90 * unit ? point.y - 20 * unit - size.height : point.y + 20 * unit)
        lens.isHidden = false
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        let wasTyping = editor.typing != nil
        window?.makeFirstResponder(self)
        guard editor.capture != nil else { return }
        let point = convert(event.locationInWindow, from: nil), hasShift = event.modifierFlags.contains(.shift)
        if editor.tool == .eyedropper {
            pick(at: point)
            if let picked = editor.picked { editor.preferences.inkColor = picked }
            return
        }
        if editor.tool == .crop { return beginCrop(point) }
        editor.showsBackdrop = false

        let hit = editor.item(at: point, slack: 5 * pointSize)
        if event.clickCount == 2, let hit, let annotation = editor.annotation(hit), annotation.tool == .text { return type(annotation) }
        editor.beginGesture()
        if let handle = handle(at: point), let id = editor.selection.first {
            if let annotation = editor.annotation(id) {
                drag = annotation.ends != nil ? .end(annotation, movesFirst: handle.x == 0) : .resizeInk(annotation, Frame(old: annotation.bounds, handle: handle))
            } else if let rect = editor.frame(of: id) { drag = .resizeRedaction(id, Frame(old: rect, handle: handle)) }
            return
        }
        if let hit, editor.tool == .select || editor.selection.contains(hit) || hasShift && editor.tool == .redact {
            if hasShift { editor.selection.formSymmetricDifference([hit]) } else if !editor.selection.contains(hit) { editor.selection = [hit] }
            drag = .move(last: point)
            return
        }
        editor.selection = []
        switch editor.tool {
        case .redact: drag = .redact(from: point, id: nil)
        case .select, .crop, .eyedropper: break
        case .text:
            editor.endGesture()
            // The first click next to a text only finishes it.
            if !wasTyping { type(nil, at: point) }
        case .step:
            editor.selection = [editor.add(.step(editor.nextStep, center: point, radius: editor.stepRadius))]
            drag = .move(last: point)
        case .pen: drag = .stroke(editor.add(.freehand([point])), [point])
        case .highlighter: drag = .stroke(editor.add(.highlight([point])), [point])
        default: drag = .draw(from: point, id: nil)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        autoscroll(with: event)
        let point = convert(event.locationInWindow, from: nil), flags = event.modifierFlags, hasShift = flags.contains(.shift)
        switch drag {
        case .redact(let from, let id):
            let all = editor.imageBounds, end = all.clamp(point), start = all.clamp(from)
            let rect = CGRect(from: start, to: hasShift ? start.square(toward: end) : end)
            guard rect.width >= 1, rect.height >= 1 else { return }
            if let id { editor.setRect(rect, for: id) } else { drag = .redact(from: from, id: editor.add(rect)) }
        case .draw(let from, let id):
            guard id != nil || from.distance(to: point) > 3 * pointSize else { return }
            let shape = shape(from, point, flags)
            if let id, var annotation = editor.annotation(id) {
                annotation.shape = shape
                editor.replace(annotation)
            } else { drag = .draw(from: from, id: editor.add(shape)) }
        case .stroke(let id, var points):
            guard var annotation = editor.annotation(id) else { return }
            if hasShift, let first = points.first { points = [first, first.snapped(point)] } else {
                guard points.last.map({ $0.distance(to: point) > 2 * pointSize }) ?? true else { return }
                points.append(point)
            }
            annotation.shape = annotation.tool == .highlighter ? .highlight(points) : .freehand(points)
            editor.replace(annotation)
            drag = .stroke(id, points)
        case .move(let last):
            editor.moveSelection(by: CGVector(dx: point.x - last.x, dy: point.y - last.y))
            drag = .move(last: point)
        case .resizeRedaction(let id, let frame):
            let rect = frame.rect(to: point, keepsProportions: false)
            if rect.width >= 2, rect.height >= 2 { editor.setRect(rect, for: id) }
        case .resizeInk(var annotation, let frame):
            annotation.resize(from: frame.old, to: frame.rect(to: point, keepsProportions: annotation.keepsProportions))
            editor.replace(annotation)
        case .end(var annotation, let movesFirst):
            guard let (start, end) = annotation.ends else { return }
            let fixed = movesFirst ? end : start, moved = hasShift ? fixed.snapped(point) : point
            annotation.setEnds(movesFirst ? moved : start, movesFirst ? end : moved)
            editor.replace(annotation)
        case .crop(let from): editor.setCrop(CGRect(from: from, to: hasShift ? from.square(toward: point) : point))
        case .moveCrop(let last):
            guard let crop = editor.document.crop else { return }
            let dx = (point.x - last.x).rounded(), dy = (point.y - last.y).rounded()
            editor.setCrop(crop.offsetBy(dx: dx, dy: dy))
            drag = .moveCrop(last: CGPoint(x: last.x + dx, y: last.y + dy))
        case .resizeCrop(let frame):
            let rect = frame.rect(to: point, keepsProportions: hasShift && Self.corners.contains(frame.handle))
            if rect.width >= 4, rect.height >= 4 { editor.setCrop(rect) }
        case nil: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        switch drag {
        case .redact(let from, let id):
            if let id, let rect = editor.frame(of: id) {
                // Too small to be meant.
                if rect.width < 4 * pointSize || rect.height < 4 * pointSize { editor.remove(id) }
            } else if let hit = editor.item(at: from, slack: 5 * pointSize) { editor.selection = [hit] }
        case .draw(let from, let id):
            if let id { editor.selection = [id] } else if let hit = editor.item(at: from, slack: 5 * pointSize) { editor.selection = [hit] }
        case .stroke(let id, let points): if points.count < 2 { editor.remove(id) }
        case .crop:
            if let crop = editor.document.crop, crop.width < 4 || crop.height < 4 { editor.setCrop(nil) }
        default: break
        }
        drag = nil
        editor.endGesture()
    }

    private func beginCrop(_ point: CGPoint) {
        editor.beginGesture()
        let rect = editor.document.crop ?? editor.imageBounds
        if let handle = handle(at: point) { drag = .resizeCrop(Frame(old: rect, handle: handle)) }
        else if editor.document.crop != nil, rect.contains(point) { drag = .moveCrop(last: point) }
        else { drag = .crop(from: point) }
    }

    private func shape(_ from: CGPoint, _ point: CGPoint, _ flags: NSEvent.ModifierFlags) -> Annotation.Shape {
        let hasShift = flags.contains(.shift), end = hasShift ? from.snapped(point) : point
        let rect = CGRect(from: from, to: hasShift ? from.square(toward: point) : point)
        switch editor.tool {
        case .line: return .line(from: from, to: end)
        case .ruler: return .ruler(from: from, to: end)
        case .rectangle: return .rectangle(rect, radius: editor.preferences.shapeRadius * editor.scale)
        case .ellipse: return .ellipse(rect)
        case .spotlight: return .spotlight(rect)
        // Option turns the arrow around.
        default: return flags.contains(.option) ? .arrow(from: end, to: from) : .arrow(from: from, to: end)
        }
    }

    // MARK: Text

    /// Starts typing, in a new text when `annotation` is `nil`.
    private func type(_ annotation: Annotation?, at point: CGPoint = .zero) {
        let preferences = editor.preferences
        var text = "", origin = CGPoint(x: point.x, y: point.y - preferences.textSize * editor.scale * 0.6)
        var size = preferences.textSize * editor.scale, plate = preferences.textPlate, color = preferences.inkColor
        if let annotation, case .text(let old, let place, let height, let hasPlate) = annotation.shape {
            (text, origin, size, plate, color) = (old, place, height, hasPlate, annotation.style.color)
            editor.selection = [annotation.id]
        }
        let id = annotation?.id
        // A text that is not there yet still needs something to hide while typing.
        editor.typing = id ?? UUID()
        let box = TextBox(text: text, origin: origin, size: size, color: NSColor(cgColor: color.cgColor) ?? .black, plate: plate) { [weak self] in
            self?.endTyping($0, id: id, origin: origin, size: size, plate: plate)
        }
        textBox = box
        addSubview(box)
        window?.makeFirstResponder(box)
    }

    private func endTyping(_ text: String, id: UUID?, origin: CGPoint, size: Double, plate: Bool) {
        guard editor.typing != nil else { return }
        let isEmpty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        editor.typing = nil
        if let id, var annotation = editor.annotation(id) {
            if isEmpty { editor.remove(id) } else if case .text(_, let origin, let size, let plate) = annotation.shape {
                annotation.shape = .text(text, origin: origin, size: size, plate: plate)
                editor.replace(annotation)
            }
        } else if !isEmpty { editor.selection = [editor.add(.text(text, origin: origin, size: size, plate: plate))] }
        let box = textBox
        textBox = nil
        // The box may be in the middle of handling a key or losing the focus.
        Task { @MainActor [weak self] in
            if let self, let window, window.firstResponder === box { window.makeFirstResponder(self) }
            box?.removeFromSuperview()
        }
    }

    /// Copying and saving include what is being typed.
    func finishTyping() { textBox?.finish() }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 51, 117: editor.deleteSelection()
        case 123: move(-step, 0)
        case 124: move(step, 0)
        case 125: move(0, step)
        case 126: move(0, -step)
        case 48:
            guard editor.tool == .eyedropper, let picked = editor.picked else { return super.keyDown(with: event) }
            (window?.windowController as? EditorWindowController)?.copyColor(picked)
        case 36, 76: if editor.tool == .crop { editor.tool = .select } else { super.keyDown(with: event) }
        case 53:
            if editor.showsBackdrop { editor.showsBackdrop = false } else if editor.tool == .crop { editor.tool = .select }
            else if editor.selection.isEmpty { (window?.windowController as? EditorWindowController)?.escape() } else { editor.selection = [] }
        default:
            guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]), let key = event.charactersIgnoringModifiers?.uppercased(), !key.isEmpty else { return super.keyDown(with: event) }
            if let tool = EditorTool.allCases.first(where: { $0.key == key }) { editor.tool = tool }
            else if let kind = RedactionKind.allCases.first(where: { $0.key == key }) {
                editor.tool = .redact
                editor.choose(kind)
            }
            else if key == "R" { editor.redactAutomatically() }
            else { super.keyDown(with: event) }
        }
    }

    private func move(_ dx: CGFloat, _ dy: CGFloat) {
        guard editor.tool == .crop else { return editor.moveSelection(by: CGVector(dx: dx, dy: dy)) }
        if let crop = editor.document.crop { editor.setCrop(crop.offsetBy(dx: dx, dy: dy)) }
    }

    override func selectAll(_ sender: Any?) {
        editor.tool = .select
        editor.selection = editor.allItems
    }
}

extension CGRect {
    init(center: CGPoint, radius: CGFloat) { self.init(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2) }
    init(from a: CGPoint, to b: CGPoint) { self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }
    func point(_ fraction: CGPoint) -> CGPoint { CGPoint(x: minX + width * fraction.x, y: minY + height * fraction.y) }
    func clamp(_ point: CGPoint) -> CGPoint { CGPoint(x: min(max(point.x, minX), maxX), y: min(max(point.y, minY), maxY)) }
}

extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }
    /// `end`, on the nearest line in steps of 45 degrees.
    func snapped(_ end: CGPoint) -> CGPoint {
        let angle = (atan2(end.y - y, end.x - x) / (.pi / 4)).rounded() * .pi / 4, length = distance(to: end)
        return CGPoint(x: x + cos(angle) * length, y: y + sin(angle) * length)
    }
    func square(toward end: CGPoint) -> CGPoint {
        let side = max(abs(end.x - x), abs(end.y - y))
        return CGPoint(x: x + (end.x < x ? -side : side), y: y + (end.y < y ? -side : side))
    }
}
