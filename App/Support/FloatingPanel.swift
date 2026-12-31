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

/// Reacts to the first click, although the panel is not active.
final class PanelHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
