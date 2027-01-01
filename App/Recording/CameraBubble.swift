import AppKit
@preconcurrency import AVFoundation
import CropenCore

/// The camera in a round window that can be moved. It is part of the recording.
@MainActor
final class CameraBubble {
    let window: FloatingPanel
    private let session = AVCaptureSession()
    private static let sizes: [CGFloat] = [140, 200, 280]

    /// `nil` without a camera. `area` is in global points.
    init?(device id: String, in area: NSRect) {
        guard let device = (id.isEmpty ? nil : AVCaptureDevice(uniqueID: id)) ?? .default(for: .video), let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return nil }
        session.sessionPreset = .high
        session.addInput(input)
        // In a small area, a smaller picture.
        let side = min(Self.sizes[0], min(area.width, area.height) * 0.45).rounded()
        window = FloatingPanel(NSRect(x: area.maxX - side - 20, y: area.minY + 20, width: side, height: side))
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.contentView = CameraView(session: session, side: side) { [weak self] in self?.resize() }
        window.orderFrontRegardless()
        // Starting takes a moment and would hold up the interface.
        let session = session
        Task.detached { session.startRunning() }
    }

    /// The next size, around the same middle.
    private func resize() {
        let next = Self.sizes.first { $0 > window.frame.width + 1 } ?? Self.sizes[0], middle = CGPoint(x: window.frame.midX, y: window.frame.midY)
        window.setFrame(NSRect(x: middle.x - next / 2, y: middle.y - next / 2, width: next, height: next), display: true)
        window.invalidateShadow()
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
        let session = session
        Task.detached { session.stopRunning() }
    }
}

private final class CameraView: NSView {
    private let preview: AVCaptureVideoPreviewLayer
    private let enlarge: () -> Void

    init(session: AVCaptureSession, side: CGFloat, enlarge: @escaping () -> Void) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        self.enlarge = enlarge
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        wantsLayer = true
        layer?.backgroundColor = NSColor(hex: 0x10181B).cgColor
        layer?.borderWidth = 2
        layer?.borderColor = NSColor(white: 1, alpha: 0.85).cgColor
        layer?.masksToBounds = true
        preview.videoGravity = .resizeAspectFill
        // Like a mirror, which is what people expect of themselves.
        if let connection = preview.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        preview.zPosition = -1
        layer?.addSublayer(preview)
        toolTip = tr("record.camera.help")
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(tr("record.camera"))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { if event.clickCount == 2 { enlarge() } else { window?.performDrag(with: event) } }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = bounds.width / 2
        preview.frame = bounds
        CATransaction.commit()
    }
}
