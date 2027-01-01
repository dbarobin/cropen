import AppKit
import CropenCore

/// Shows clicks and keys on top of the area, as part of the recording.
@MainActor
final class RecordingEffects {
    let window: FloatingPanel
    private let view: EffectsView
    private var monitors: [Any] = []

    /// `area` is in global points.
    init(area: NSRect, clicks: Bool, keys: KeyDisplay) {
        window = FloatingPanel(area)
        window.ignoresMouseEvents = true
        view = EffectsView(frame: NSRect(origin: .zero, size: area.size))
        window.contentView = view
        window.orderFrontRegardless()
        if clicks {
            watch([.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [view] _ in view.press(at: Self.pointer(in: area)) }
            watch([.leftMouseDragged, .rightMouseDragged, .otherMouseDragged]) { [view] _ in view.move(to: Self.pointer(in: area)) }
            watch([.leftMouseUp, .rightMouseUp, .otherMouseUp]) { [view] _ in view.release() }
        }
        if keys != .off {
            watch(.keyDown) { [view] event in
                let label = KeyCombo.label(event)
                if label.isShortcut || keys == .all { view.type(label.text, isShortcut: label.isShortcut) }
            }
        }
    }

    private static func pointer(in area: NSRect) -> CGPoint { CGPoint(x: NSEvent.mouseLocation.x - area.minX, y: NSEvent.mouseLocation.y - area.minY) }

    /// Events of other apps, and of Cropen's own windows. Password fields do not report their keys.
    private func watch(_ mask: NSEvent.EventTypeMask, _ action: @escaping @MainActor (NSEvent) -> Void) {
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { event in MainActor.assumeIsolated { action(event) } }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in action(event); return event }) { monitors.append(monitor) }
    }

    func close() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        window.orderOut(nil)
        window.contentView = nil
    }

    #if DEBUG
    func demonstrate() {
        view.press(at: CGPoint(x: view.bounds.midX, y: view.bounds.midY))
        view.type("⌘⇧K", isShortcut: true)
    }
    #endif
}

private final class EffectsView: NSView {
    private var ring: CALayer?
    private let plate = CALayer()
    private let text = CATextLayer()
    private var typed = ""
    private var hiding: Task<Void, Never>?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        plate.backgroundColor = NSColor(hex: 0x10181B, alpha: 0.82).cgColor
        plate.cornerRadius = 12
        plate.cornerCurve = .continuous
        plate.borderWidth = 1
        plate.borderColor = NSColor(white: 1, alpha: 0.16).cgColor
        plate.opacity = 0
        plate.addSublayer(text)
        layer?.addSublayer(plate)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() { text.contentsScale = window?.backingScaleFactor ?? 2 }

    // MARK: Clicks

    private static let side: CGFloat = 44

    func press(at point: CGPoint) {
        ring?.removeFromSuperlayer()
        let ring = CALayer()
        ring.bounds = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        ring.cornerRadius = Self.side / 2
        ring.backgroundColor = NSColor(hex: 0xEDB557, alpha: 0.38).cgColor
        ring.borderColor = NSColor(hex: 0xD9961F, alpha: 0.95).cgColor
        ring.borderWidth = 2
        ring.position = point
        layer?.addSublayer(ring)
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.55
        grow.duration = 0.12
        grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.add(grow, forKey: nil)
        self.ring = ring
    }

    func move(to point: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring?.position = point
        CATransaction.commit()
    }

    func release() {
        guard let ring else { return }
        self.ring = nil
        let fade = CABasicAnimation(keyPath: "opacity"), grow = CABasicAnimation(keyPath: "transform.scale"), both = CAAnimationGroup()
        fade.toValue = 0
        grow.toValue = 1.45
        both.animations = [fade, grow]
        // Long enough to be seen after a quick tap.
        both.duration = 0.38
        both.timingFunction = CAMediaTimingFunction(name: .easeOut)
        both.fillMode = .forwards
        both.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { ring.removeFromSuperlayer() } }
        ring.add(both, forKey: nil)
        CATransaction.commit()
    }

    // MARK: Keys

    func type(_ string: String, isShortcut: Bool) {
        guard !string.isEmpty else { return }
        // Typing continues the word, a shortcut stands alone.
        typed = isShortcut ? string : String((hiding == nil || typed.contains(where: "⌃⌥⇧⌘".contains) ? "" : typed).suffix(27)) + string
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let attributed = NSAttributedString(string: typed, attributes: [.font: NSFont.systemFont(ofSize: 24, weight: .semibold), .foregroundColor: NSColor.white, .kern: isShortcut ? 2 : 0]), size = attributed.size()
        text.string = attributed
        text.frame = CGRect(x: 18, y: 9, width: ceil(size.width) + 2, height: ceil(size.height))
        plate.bounds = CGRect(x: 0, y: 0, width: ceil(size.width) + 38, height: ceil(size.height) + 18)
        plate.position = CGPoint(x: bounds.midX, y: min(28 + plate.bounds.height / 2, bounds.midY))
        plate.opacity = 1
        CATransaction.commit()
        hiding?.cancel()
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, let self else { return }
            plate.opacity = 0
            typed = ""
            hiding = nil
        }
    }
}
