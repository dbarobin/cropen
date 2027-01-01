import AppKit
import CropenCapture
import CropenCore

/// Draws the overlay of one display with layers, which keep up with the pointer.
final class SelectionView: NSView {
    private unowned let session: SelectionSession
    private let displayID: CGDirectDisplayID
    private let origin: CGPoint
    private let scale: CGFloat
    private var still: Capture?

    private let dim = CAShapeLayer()
    private let border = CAShapeLayer()
    private let borderShade = CAShapeLayer()
    private let crosshair = CAShapeLayer()
    private let sizeLabel = LabelLayer()
    private let hintLabel = LabelLayer()
    private let lens = LensLayer()

    private var area: AreaSelection?
    private var hovered: WindowInfo?
    /// Fine adjustment with the arrow keys, added to the pointer position.
    private var nudge = CGVector.zero
    private var movesArea = false
    private var lastPoint = CGPoint.zero
    var isDragging: Bool { area != nil }

    init(session: SelectionSession, screen: NSScreen) {
        self.session = session
        displayID = screen.displayID
        origin = CGDisplayBounds(screen.displayID).origin
        scale = screen.backingScaleFactor
        super.init(frame: NSRect(origin: .zero, size: screen.frame.size))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        guard let layer else { return }
        dim.fillRule = .evenOdd
        dim.fillColor = NSColor(hex: 0x0B161A, alpha: 0.34).cgColor
        borderShade.fillColor = nil
        borderShade.strokeColor = NSColor(white: 0, alpha: 0.35).cgColor
        borderShade.lineWidth = 3.5
        border.fillColor = nil
        border.strokeColor = NSColor.white.cgColor
        border.lineWidth = 1.5
        crosshair.strokeColor = NSColor(white: 1, alpha: 0.75).cgColor
        crosshair.lineWidth = 1 / scale
        crosshair.shadowColor = .black
        crosshair.shadowOpacity = 0.6
        crosshair.shadowRadius = 0.5
        crosshair.shadowOffset = .zero
        for sublayer in [dim, crosshair, borderShade, border, sizeLabel, hintLabel, lens] as [CALayer] {
            sublayer.actions = noActions
            sublayer.contentsScale = scale
            layer.addSublayer(sublayer)
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        update()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    /// The picture of this display, taken just before the overlay appears.
    func use(_ stills: [CGDirectDisplayID: Capture]) {
        still = stills[displayID]
        if session.isFrozen { layer?.contents = still?.image }
    }

    #if DEBUG
    var summary: String { "\(session.mode) \(hovered.map { "\($0.app) \($0.frame)" } ?? "nothing") of \(session.windows.count), pointer \(hasPointer) \(pointer)" }
    #endif

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Pointer

    private var hasPointer: Bool { window.map { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? false }

    private var pointer: CGPoint {
        guard let window else { return .zero }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return CGPoint(x: point.x + nudge.dx, y: point.y + nudge.dy)
    }

    override func mouseEntered(with event: NSEvent) { window?.makeKey(); pointerMoved() }
    override func mouseExited(with event: NSEvent) { pointerMoved() }
    override func mouseMoved(with event: NSEvent) { pointerMoved() }
    override func rightMouseDown(with event: NSEvent) { session.finish(nil) }

    func pointerMoved() {
        if session.mode == .window, hasPointer {
            let point = CGPoint(x: pointer.x + origin.x, y: pointer.y + origin.y)
            hovered = session.windows.first { $0.frame.contains(point) }
        } else {
            hovered = nil
        }
        update()
    }

    override func mouseDown(with event: NSEvent) {
        guard session.mode == .area else { return }
        lastPoint = pointer
        area = AreaSelection(at: pointer, bounds: bounds.size, scale: scale)
        area?.lockShape(event.modifierFlags.contains(.shift))
        update()
    }

    override func mouseDragged(with event: NSEvent) { dragged() }

    private func dragged() {
        let point = pointer
        if movesArea { area?.move(by: CGVector(dx: point.x - lastPoint.x, dy: point.y - lastPoint.y)) } else { area?.drag(to: point) }
        lastPoint = point
        update()
    }

    override func mouseUp(with event: NSEvent) {
        if session.mode == .window {
            if let hovered { session.finish(.window(hovered.id, display: displayID, hidesShadow: event.modifierFlags.contains(.option))) }
            return
        }
        guard let area else { return }
        // A click without dragging starts over.
        if area.pixelSize.width >= 4, area.pixelSize.height >= 4 { return session.finish(.area(displayID, area.rect)) }
        if session.purpose.allowsDisplay { return session.finish(.area(displayID, bounds)) }
        self.area = nil
        update()
    }

    // MARK: Keys

    func handleKey(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged: area?.lockShape(event.modifierFlags.contains(.shift)); if isDragging { dragged() }
        case .keyUp: if event.keyCode == 49 { movesArea = false }
        case .keyDown:
            let step = (event.modifierFlags.contains(.shift) && !isDragging ? 10 : 1) / scale
            switch event.keyCode {
            case 53: session.finish(nil) // Escape
            case 49 where !event.isARepeat: // Space
                if isDragging { movesArea = true; lastPoint = pointer } else { session.switchMode() }
            case 36, 76: // Return takes the front window
                if session.mode == .window, let front = session.windows.first(where: { !$0.isOwn }) { session.finish(.window(front.id, display: displayID, hidesShadow: event.modifierFlags.contains(.option))) }
            case 6: session.toggleMagnifier() // Z
            case 123: nudge(-step, 0)
            case 124: nudge(step, 0)
            case 125: nudge(0, step)
            case 126: nudge(0, -step)
            default: break
            }
        default: break
        }
    }

    private func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        nudge.dx += dx
        nudge.dy += dy
        if isDragging { dragged() } else { pointerMoved() }
    }

    // MARK: Drawing

    private func update() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let isActive = hasPointer || isDragging
        let point = pointer
        if isActive { NSCursor.crosshair.set() }

        var hole: CGRect?
        var radius: CGFloat = 0
        if let area, area.rect.width > 0 || area.rect.height > 0 { hole = area.rect } else if let hovered {
            hole = hovered.frame.offsetBy(dx: -origin.x, dy: -origin.y)
            radius = 10
        }
        let path = CGMutablePath()
        path.addRect(bounds)
        if let hole {
            let shape = CGPath(roundedRect: hole, cornerWidth: min(radius, hole.width / 2), cornerHeight: min(radius, hole.height / 2), transform: nil)
            path.addPath(shape)
            border.path = shape
            borderShade.path = shape
        }
        dim.path = path
        border.isHidden = hole == nil
        borderShade.isHidden = hole == nil

        crosshair.isHidden = !(isActive && session.mode == .area)
        if !crosshair.isHidden {
            let lines = CGMutablePath(), gap: CGFloat = 12
            for (from, to) in [(CGPoint(x: 0, y: point.y), CGPoint(x: point.x - gap, y: point.y)), (CGPoint(x: point.x + gap, y: point.y), CGPoint(x: bounds.maxX, y: point.y)),
                               (CGPoint(x: point.x, y: 0), CGPoint(x: point.x, y: point.y - gap)), (CGPoint(x: point.x, y: point.y + gap), CGPoint(x: point.x, y: bounds.maxY))] {
                lines.move(to: from)
                lines.addLine(to: to)
            }
            crosshair.path = lines
        }

        sizeLabel.isHidden = hole == nil
        if let hole {
            let pixels = area?.pixelSize ?? (width: Int((hole.width * scale).rounded()), height: Int((hole.height * scale).rounded()))
            let text = "\(pixels.width) × \(pixels.height)"
            sizeLabel.set(area == nil ? [hovered?.app, text].compactMap { $0 }.joined(separator: "   ") : text)
            // Above the corner, or inside when there is no room.
            let y = hole.minY - sizeLabel.bounds.height - 8
            sizeLabel.position = CGPoint(x: min(max(hole.minX, 8), bounds.maxX - sizeLabel.bounds.width - 8), y: y >= 8 ? y : max(hole.minY, 0) + 8)
        }

        hintLabel.isHidden = !(hasPointer && area == nil)
        if !hintLabel.isHidden {
            hintLabel.set(tr(session.mode == .area ? session.purpose.hint : session.purpose == .record ? "select.recordWindowHint" : "select.windowHint"), isNumeric: false)
            hintLabel.position = CGPoint(x: (bounds.width - hintLabel.bounds.width) / 2, y: bounds.maxY - hintLabel.bounds.height - 40)
        }

        lens.isHidden = !(isActive && session.mode == .area && session.preferences.showsMagnifier && still != nil)
        if !lens.isHidden, let still {
            lens.show(still.image, at: CGPoint(x: (point.x * scale).rounded(.down), y: (point.y * scale).rounded(.down)))
            var place = CGPoint(x: point.x + 22, y: point.y + 22)
            if place.x + lens.bounds.width > bounds.maxX - 8 { place.x = point.x - 22 - lens.bounds.width }
            if place.y + lens.bounds.height > bounds.maxY - 8 { place.y = point.y - 22 - lens.bounds.height }
            lens.position = place
        }
    }
}

private extension SelectionPurpose {
    var hint: String {
        switch self {
        case .capture: "select.areaHint"
        case .text: "select.textHint"
        case .scrolling: "select.scrollHint"
        case .timer: "select.timerHint"
        case .record: "select.recordHint"
        }
    }
}

// Only holds NSNull, which never changes.
nonisolated(unsafe) private let noActions: [String: any CAAction] = Dictionary(uniqueKeysWithValues: ["position", "bounds", "contents", "path", "hidden", "sublayers", "string"].map { ($0, NSNull()) })

/// White text on a dark plate, readable above anything.
final class LabelLayer: CALayer {
    private let text = CATextLayer()
    private var shown = ""

    override init() {
        super.init()
        backgroundColor = NSColor(hex: 0x10181B, alpha: 0.86).cgColor
        cornerRadius = 7
        anchorPoint = .zero
        text.actions = noActions
        addSublayer(text)
    }

    override init(layer: Any) { super.init(layer: layer) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var contentsScale: CGFloat { didSet { text.contentsScale = contentsScale } }

    func set(_ string: String, isNumeric: Bool = true) {
        guard string != shown else { return }
        shown = string
        let font = isNumeric ? NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium) : NSFont.systemFont(ofSize: 12, weight: .medium)
        let attributed = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor.white])
        let size = attributed.size()
        text.string = attributed
        text.frame = CGRect(x: 10, y: 5, width: ceil(size.width) + 1, height: ceil(size.height))
        bounds = CGRect(x: 0, y: 0, width: ceil(size.width) + 21, height: ceil(size.height) + 10)
    }
}

/// Shows the pixels around the pointer, with the position and the color of the one in the middle.
final class LensLayer: CALayer {
    private static let columns = 15, rows = 11, cell: CGFloat = 10
    private let picture = CALayer()
    private let marker = CALayer()
    private let caption = CATextLayer()

    override init() {
        super.init()
        let size = CGSize(width: CGFloat(Self.columns) * Self.cell, height: CGFloat(Self.rows) * Self.cell)
        anchorPoint = .zero
        bounds = CGRect(x: 0, y: 0, width: size.width, height: size.height + 44)
        backgroundColor = NSColor(hex: 0x10181B).cgColor
        cornerRadius = 14
        cornerCurve = .continuous
        masksToBounds = true
        borderWidth = 1
        borderColor = NSColor(white: 1, alpha: 0.35).cgColor
        picture.frame = CGRect(origin: .zero, size: size)
        picture.magnificationFilter = .nearest
        marker.frame = CGRect(x: CGFloat(Self.columns / 2) * Self.cell, y: CGFloat(Self.rows / 2) * Self.cell, width: Self.cell, height: Self.cell).insetBy(dx: -1, dy: -1)
        marker.borderColor = NSColor.white.cgColor
        marker.borderWidth = 1.5
        marker.shadowOpacity = 0.7
        marker.shadowRadius = 1
        marker.shadowOffset = .zero
        caption.frame = CGRect(x: 12, y: size.height + 6, width: size.width - 24, height: 34)
        for layer in [picture, marker, caption] as [CALayer] {
            layer.actions = noActions
            addSublayer(layer)
        }
    }

    override init(layer: Any) { super.init(layer: layer) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var contentsScale: CGFloat { didSet { caption.contentsScale = contentsScale } }

    func show(_ image: CGImage, at pixel: CGPoint) {
        let columns = Self.columns, rows = Self.rows
        let x = min(max(Int(pixel.x), 0), image.width - 1), y = min(max(Int(pixel.y), 0), image.height - 1)
        guard let context = CGContext(data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        let wanted = CGRect(x: x - columns / 2, y: y - rows / 2, width: columns, height: rows)
        let available = wanted.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.interpolationQuality = .none
        if let part = image.cropping(to: available) {
            context.draw(part, in: CGRect(x: available.minX - wanted.minX, y: wanted.maxY - available.maxY, width: available.width, height: available.height))
        }
        picture.contents = context.makeImage()
        let center = context.data!.assumingMemoryBound(to: UInt8.self) + (rows / 2 * columns + columns / 2) * 4
        let hex = String(format: "#%02X%02X%02X", center[0], center[1], center[2])
        caption.string = NSAttributedString(string: "\(x), \(y)\n\(hex)", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.white,
        ])
    }
}
