import AppKit

/// Zooms with a mouse wheel or by pinching, and shows the checkerboard behind the image.
final class CanvasScrollView: NSScrollView {
    var onZoom: (Double) -> Void = { _ in }
    /// Until the user zooms, the image follows the size of the window.
    private var fits = true
    static let standardMargin = NSEdgeInsets(top: 28, left: 28, bottom: 84, right: 28)
    private var margin = standardMargin

    /// The height that the options cover at the bottom.
    func setBottomMargin(_ height: CGFloat) {
        guard margin.bottom != height else { return }
        margin.bottom = height
        contentInsets = margin
        scrollerInsets.bottom = -height
        refit()
    }

    init(canvas: NSView) {
        super.init(frame: .zero)
        contentView = CenteringClipView()
        documentView = canvas
        drawsBackground = false
        contentView.drawsBackground = false
        hasHorizontalScroller = true
        hasVerticalScroller = true
        scrollerStyle = .overlay
        autohidesScrollers = true
        allowsMagnification = true
        minMagnification = 0.02
        maxMagnification = 16
        automaticallyAdjustsContentInsets = false
        contentInsets = margin
        scrollerInsets = NSEdgeInsets(top: -28, left: -28, bottom: -84, right: -28)
        NotificationCenter.default.addObserver(self, selector: #selector(didZoom), name: NSScrollView.didEndLiveMagnifyNotification, object: self)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    @objc private func didZoom() { fits = false; onZoom(magnification) }

    override func magnify(with event: NSEvent) {
        super.magnify(with: event)
        fits = false
        onZoom(magnification)
    }

    override func scrollWheel(with event: NSEvent) {
        // Trackpads scroll; mouse wheels zoom, as in other image editors.
        guard !event.hasPreciseScrollingDeltas || event.modifierFlags.contains(.command) else { return super.scrollWheel(with: event) }
        let steps = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)
        zoom(to: magnification * exp(steps), at: contentView.convert(event.locationInWindow, from: nil))
    }

    func zoom(to value: CGFloat, at point: CGPoint? = nil) {
        fits = false
        setMagnification(min(max(value, minMagnification), maxMagnification), centeredAt: point ?? CGPoint(x: contentView.bounds.midX, y: contentView.bounds.midY))
        onZoom(magnification)
    }

    /// Shows the whole image, but never larger than its real size.
    func zoomToFit() {
        fits = true
        guard let size = documentView?.frame.size, size.width > 0, size.height > 0 else { return }
        let room = CGSize(width: bounds.width - margin.left - margin.right, height: bounds.height - margin.top - margin.bottom)
        guard room.width > 0, room.height > 0 else { return }
        magnification = max(min(room.width / size.width, room.height / size.height, 1 / (window?.backingScaleFactor ?? 2)), minMagnification)
        onZoom(magnification)
    }

    /// After the image got another size.
    func refit() { if fits { zoomToFit() } }

    override func layout() {
        super.layout()
        if fits, documentView?.frame.width ?? 0 > 0 { zoomToFit() }
    }
}

private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposed)
        guard let size = documentView?.frame.size, frame.width > 0 else { return rect }
        // Insets are in window points, so convert them to image pixels.
        let unit = bounds.width / frame.width
        let insets = NSEdgeInsets(top: contentInsets.top * unit, left: contentInsets.left * unit, bottom: contentInsets.bottom * unit, right: contentInsets.right * unit)
        if size.width <= rect.width - insets.left - insets.right { rect.origin.x = (size.width - rect.width + insets.right - insets.left) / 2 }
        if size.height <= rect.height - insets.top - insets.bottom { rect.origin.y = (size.height - rect.height + insets.bottom - insets.top) / 2 }
        return rect
    }
}

/// The pattern that means "transparent". It keeps its size while the image zooms.
final class CheckerboardView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        // Otherwise the pattern continues below the title bar.
        clipsToBounds = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let cell: CGFloat = 10
        Theme.checkA.setFill()
        dirtyRect.fill()
        Theme.checkB.setFill()
        for row in Int(dirtyRect.minY / cell)...Int(dirtyRect.maxY / cell) {
            for column in Int(dirtyRect.minX / cell)...Int(dirtyRect.maxX / cell) where (row + column) % 2 == 0 {
                NSRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell).fill()
            }
        }
    }
}
