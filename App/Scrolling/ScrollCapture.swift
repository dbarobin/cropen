import AppKit
import CropenCapture
import CropenCore
import Observation
import SwiftUI

/// Watches an area while its content scrolls, by hand or automatically, and joins what it sees.
@MainActor @Observable
final class ScrollCapture {
    private(set) var height = 0
    private(set) var isAutomatic = false
    /// The last frame did not continue the image.
    private(set) var isLost = false
    let canScroll: Bool
    let requestAccess: () -> Void

    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let display: CGDirectDisplayID
    /// In points from the top left of the display.
    @ObservationIgnored private let area: CGRect
    @ObservationIgnored private let stitcher: Stitcher
    @ObservationIgnored private var panels: [FloatingPanel] = []
    @ObservationIgnored private var isDone = false
    @ObservationIgnored private var isCancelled = false

    init(display: CGDirectDisplayID, area: CGRect, preferences: Preferences, canScroll: Bool, requestAccess: @escaping () -> Void) {
        self.display = display
        self.area = area
        self.preferences = preferences
        self.canScroll = canScroll
        self.requestAccess = requestAccess
        stitcher = Stitcher(maxHeight: preferences.scrollMaxHeight)
    }

    func finish() { isDone = true }
    func cancel() { isCancelled = true; isDone = true }
    func toggleAutomatic() { isAutomatic.toggle() }

    /// `nil` when cancelled.
    func run(_ capturer: ScreenCapturer, startsAutomatically: Bool = false) async throws -> Capture? {
        showPanels()
        defer { panels.forEach { $0.orderOut(nil); $0.contentView = nil }; panels = [] }
        // The panels must be on the screen to be left out of the pictures.
        try await Task.sleep(for: .milliseconds(120))
        let camera = try await capturer.camera(display, area: area)
        _ = try stitcher.add(try await camera.take())
        height = stitcher.height
        isAutomatic = startsAutomatically && canScroll
        var idle = 0, lost = 0
        while !isDone {
            guard isAutomatic else {
                idle = 0
                lost = 0
                if handle(try stitcher.add(try await camera.take())) == .full { break }
                try await Task.sleep(for: .milliseconds(40))
                continue
            }
            let distance = max((area.height * preferences.scrollSpeed).rounded(), 20)
            scroll(distance)
            let frame = try await settled(camera)
            if isDone { break }
            switch handle(try stitcher.add(frame, expected: Int(distance * camera.scale))) {
            case .full: isDone = true
            case .unchanged:
                idle += 1
                // Some pages load more at the end, so look twice.
                if idle >= 3 { isDone = true }
            case .mismatch:
                lost += 1
                if lost >= 3 { isAutomatic = false } else {
                    // Go back a little, where the images overlap for certain.
                    scroll(-distance / 2)
                    _ = handle(try stitcher.add(try await settled(camera)))
                }
            case .added:
                idle = 0
                lost = 0
            }
        }
        guard !isCancelled else { return nil }
        let stitcher = stitcher
        return try stitcher.image().map { Capture(image: $0, scale: camera.scale) }
    }

    private func handle(_ outcome: Stitcher.Outcome) -> Stitcher.Outcome {
        isLost = outcome == .mismatch
        if height != stitcher.height { height = stitcher.height }
        return outcome
    }

    /// Waits until scrolling has come to rest.
    private func settled(_ camera: AreaCamera) async throws -> CGImage {
        try await Task.sleep(for: .milliseconds(90))
        var last = try await camera.take(), lastData = last.dataProvider?.data
        for _ in 0..<12 where !isDone {
            try await Task.sleep(for: .milliseconds(50))
            let next = try await camera.take(), data = next.dataProvider?.data
            if data == lastData { return next }
            (last, lastData) = (next, data)
        }
        return last
    }

    /// Moves the content below the middle of the area up by `points`.
    private func scroll(_ points: Double) {
        let bounds = CGDisplayBounds(display), center = CGPoint(x: bounds.minX + area.midX, y: bounds.minY + area.midY)
        var remaining = Int(preferences.scrollReversed ? points : -points)
        // Many apps ignore the rest of a single large step.
        while remaining != 0 {
            let part = max(min(remaining, 80), -80)
            remaining -= part
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(part), wheel2: 0, wheel3: 0) else { return }
            event.location = center
            event.post(tap: .cghidEventTap)
        }
    }

    // MARK: Panels

    private func showPanels() {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == display }) else { return }
        let rect = NSRect(x: screen.frame.minX + area.minX, y: screen.frame.maxY - area.maxY, width: area.width, height: area.height)
        let outline = FloatingPanel(rect.insetBy(dx: -4, dy: -4))
        outline.ignoresMouseEvents = true
        outline.contentView = NSHostingView(rootView: RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.accent, lineWidth: 2.5).padding(1))
        let host = PanelHost(rootView: ScrollCaptureView(capture: self))
        let size = host.fittingSize, visible = screen.visibleFrame
        // Below the area, above it, or at the bottom of the area when there is no room around it.
        var y = rect.minY - size.height + 8
        if y < visible.minY { y = rect.maxY - 8 }
        if y + size.height > visible.maxY { y = max(rect.minY, visible.minY) }
        let bar = FloatingPanel(NSRect(x: min(max(rect.midX - size.width / 2, visible.minX), visible.maxX - size.width), y: y, width: size.width, height: size.height))
        bar.contentView = host
        bar.takesKeys = true
        bar.onKey = { [weak self] event in
            switch event.keyCode {
            case 53: self?.cancel()
            case 36, 76: self?.finish()
            default: return false
            }
            return true
        }
        panels = [outline, bar]
        for panel in panels { panel.orderFrontRegardless() }
        bar.makeKey()
    }
}

struct ScrollCaptureView: View {
    let capture: ScrollCapture

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "\(capture.height) px").font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text)
                Text(tr(capture.isLost ? "scroll.lost" : capture.isAutomatic ? "scroll.automatic" : "scroll.manual")).font(.system(size: 11)).foregroundStyle(capture.isLost ? Theme.amberText : Theme.text2)
            }
            .frame(width: 210, alignment: .leading)
            if capture.canScroll {
                Button { capture.toggleAutomatic() } label: { Label(tr(capture.isAutomatic ? "scroll.pause" : "scroll.start"), systemImage: capture.isAutomatic ? "pause.fill" : "arrow.down") }
                    .buttonStyle(CropenButtonStyle(kind: .soft))
            } else {
                Button(tr("scroll.access"), action: capture.requestAccess).buttonStyle(CropenButtonStyle())
            }
            Button(tr("dialog.cancel")) { capture.cancel() }.buttonStyle(CropenButtonStyle())
            Button(tr("crop.done") + "  ↩") { capture.finish() }.buttonStyle(CropenButtonStyle(kind: .primary))
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .floating()
        .padding(24)
        .fixedSize()
    }
}
