import AppKit
import SwiftUI

/// A short message near the bottom of the screen that never takes the focus.
@MainActor
final class Toast {
    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?

    func show(_ text: String, symbol: String, isWarning: Bool = false) {
        hiding?.cancel()
        panel?.orderOut(nil)
        guard let screen = NSScreen.underPointer else { return }
        let host = NSHostingView(rootView: ToastView(text: text, symbol: symbol, isWarning: isWarning))
        let size = host.fittingSize
        let panel = NSPanel(contentRect: NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + 64, width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.contentView = host
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        self.panel = panel
        NSAnimationContext.runAnimationGroup { $0.duration = 0.16; panel.animator().alphaValue = 1 }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        hiding = Task {
            try? await Task.sleep(for: .seconds(isWarning ? 3.2 : 1.8))
            guard !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { $0.duration = 0.22; panel.animator().alphaValue = 0 }
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
            self.panel = nil
        }
    }
}

struct ToastView: View {
    let text: String, symbol: String, isWarning: Bool

    var body: some View {
        Label { Text(text).lineLimit(1) } icon: { Image(systemName: symbol).foregroundStyle(isWarning ? Theme.amberText : Theme.accent) }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .floating(cornerRadius: 14)
            .padding(24)
            .fixedSize()
    }
}
