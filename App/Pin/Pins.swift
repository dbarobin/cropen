import AppKit
import CropenCore
import SwiftUI

/// Images that stay above all other windows.
@MainActor
final class Pins {
    private var panels: [PinPanel] = []
    private unowned let model: AppModel
    init(model: AppModel) { self.model = model }

    func add(_ shot: Shot, image: CGImage) {
        let panel = PinPanel(shot: shot, image: image, model: model)
        panel.onClose = { [weak self] closed in
            self?.panels.removeAll { $0 === closed }
            Memory.trimSoon()
        }
        panels.append(panel)
        #if DEBUG
        if Script.isRunning { return panel.orderBack(nil) }
        #endif
        panel.orderFrontRegardless()
    }

    func closeAll() { panels.forEach { $0.dismiss() } }
    var isEmpty: Bool { panels.isEmpty }
    var last: PinPanel? { panels.last }
}

final class PinPanel: NSPanel {
    var onClose: (PinPanel) -> Void = { _ in }
    private let shot: Shot
    private let model: AppModel
    private let natural: CGSize
    private(set) var zoom = 1.0
    private let label = LabelLayer()
    private var hiding: Task<Void, Never>?

    init(shot: Shot, image: CGImage, model: AppModel) {
        self.shot = shot
        self.model = model
        natural = CGSize(width: Double(image.width) / shot.capture.scale, height: Double(image.height) / shot.capture.scale)
        let area = NSScreen.underPointer?.visibleFrame ?? .zero
        zoom = min(1, area.width * 0.7 / natural.width, area.height * 0.7 / natural.height)
        let size = CGSize(width: natural.width * zoom, height: natural.height * zoom)
        super.init(contentRect: NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        // Low enough to be part of screenshots, unlike the other panels of Cropen.
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hidesOnDeactivate = false
        hasShadow = model.preferences.pinShadow
        isMovableByWindowBackground = true
        let view = PinView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.contentsGravity = .resize
        view.layer?.minificationFilter = .trilinear
        view.layer?.cornerRadius = model.preferences.pinRounded ? 8 : 0
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = model.preferences.pinBorder ? 1 : 0
        view.layer?.borderColor = NSColor(white: 0.5, alpha: 0.5).cgColor
        label.contentsScale = 2
        label.isHidden = true
        view.layer?.addSublayer(label)
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
        view.setAccessibilityLabel(tr("pin.label"))
        contentView = view
    }

    override var canBecomeKey: Bool { true }

    func dismiss() {
        orderOut(nil)
        contentView = nil
        onClose(self)
    }

    // MARK: Changing

    func setZoom(_ value: Double, around point: CGPoint? = nil) {
        let old = frame, limit = max(24 / min(natural.width, natural.height), 0.05)
        zoom = min(max(value, limit), 5)
        let size = CGSize(width: natural.width * zoom, height: natural.height * zoom), anchor = point ?? CGPoint(x: old.midX, y: old.midY)
        // The part below the pointer stays there.
        let x = (anchor.x - old.minX) / old.width, y = (anchor.y - old.minY) / old.height
        setFrame(NSRect(x: anchor.x - size.width * x, y: anchor.y - size.height * y, width: size.width, height: size.height), display: true)
        invalidateShadow()
        show("\(Int((zoom * 100).rounded()))%")
    }

    func setOpacity(_ value: Double) {
        alphaValue = min(max(value, 0.15), 1)
        show(tr("pin.opacity", Int((alphaValue * 100).rounded())))
    }

    private func show(_ text: String) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        label.set(text)
        label.position = CGPoint(x: 8, y: 8)
        label.isHidden = false
        CATransaction.commit()
        hiding?.cancel()
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.9))
            if !Task.isCancelled { self?.label.isHidden = true }
        }
    }

    // MARK: Events

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.004 : 0.05)
        guard delta != 0 else { return }
        if event.modifierFlags.contains(.option) { setOpacity(alphaValue + delta) } else { setZoom(zoom * exp(delta), around: NSEvent.mouseLocation) }
    }

    override func magnify(with event: NSEvent) { setZoom(zoom * (1 + event.magnification), around: NSEvent.mouseLocation) }

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 53, 51: dismiss()
        case 36: edit()
        case 123: setFrameOrigin(CGPoint(x: frame.minX - step, y: frame.minY))
        case 124: setFrameOrigin(CGPoint(x: frame.minX + step, y: frame.minY))
        case 125: setFrameOrigin(CGPoint(x: frame.minX, y: frame.minY - step))
        case 126: setFrameOrigin(CGPoint(x: frame.minX, y: frame.minY + step))
        default: super.keyDown(with: event)
        }
    }

    func edit() {
        model.edit(shot)
        dismiss()
    }

    func menu() -> NSMenu {
        let menu = NSMenu()
        let shot = shot, model = model
        menu.addItem(ActionItem(tr("quick.edit"), symbol: "pencil") { [weak self] in self?.edit() })
        menu.addItem(ActionItem(tr("editor.copy"), symbol: "doc.on.doc") { Task { await model.copy(shot) } })
        menu.addItem(ActionItem(tr("editor.save"), symbol: "square.and.arrow.down") { Task { await model.save(shot) } })
        menu.addItem(.separator())
        menu.addItem(ActionItem(tr("editor.actualSize")) { [weak self] in self?.setZoom(1) })
        for opacity in [1, 0.75, 0.5, 0.25] {
            let item = ActionItem(tr("pin.opacity", Int(opacity * 100))) { [weak self] in self?.setOpacity(opacity) }
            item.state = abs(alphaValue - opacity) < 0.01 ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ActionItem(tr("pin.close")) { [weak self] in self?.dismiss() })
        menu.addItem(ActionItem(tr("pin.closeAll")) { model.pins.closeAll() })
        return menu
    }
}

private final class PinView: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { (window as? PinPanel)?.edit() } else {
            window?.makeKey()
            window?.performDrag(with: event)
        }
    }
    override func rightMouseDown(with event: NSEvent) { if let menu = (window as? PinPanel)?.menu() { NSMenu.popUpContextMenu(menu, with: event, for: self) } }
}
