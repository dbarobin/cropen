import AppKit
import SwiftUI

/// A window above everything else that leaves the current app active.
final class FloatingPanel: NSPanel {
    var takesKeys = false
    var onKey: (NSEvent) -> Bool = { _ in false }

    init(_ frame: NSRect, level: NSWindow.Level = .statusBar) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { takesKeys }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKey(event) { return }
        super.sendEvent(event)
    }
}

extension NSScreen {
    /// `area` is in points from the top left of this screen.
    func global(_ area: CGRect) -> NSRect { NSRect(x: frame.minX + area.minX, y: frame.maxY - area.maxY, width: area.width, height: area.height) }

    /// Where a bar goes that belongs to an area: below it, above it, or inside at the bottom when there is no room around it.
    func place(_ size: CGSize, near rect: NSRect) -> NSRect {
        let visible = visibleFrame
        var y = rect.minY - size.height + 8
        if y < visible.minY { y = rect.maxY - 8 }
        if y + size.height > visible.maxY { y = max(rect.minY, visible.minY) }
        return NSRect(x: min(max(rect.midX - size.width / 2, visible.minX), visible.maxX - size.width), y: y, width: size.width, height: size.height)
    }
}

/// Reacts to the first click, although the panel is not active.
final class PanelHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
