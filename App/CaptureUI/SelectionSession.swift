import AppKit
import CropenCapture
import CropenCore

enum SelectionMode { case area, window }
/// What the selection is for.
enum SelectionPurpose {
    case capture, text, scrolling, timer, record
    var allowsWindows: Bool { self == .capture || self == .record }
    /// A click without dragging takes the whole display.
    var allowsDisplay: Bool { self == .timer || self == .record }
}

enum Selection: Equatable {
    /// In points from the top left of the display.
    case area(CGDirectDisplayID, CGRect)
    case window(CGWindowID, display: CGDirectDisplayID, hidesShadow: Bool)
}

/// Covers every display while the user picks an area or a window.
@MainActor
final class SelectionSession {
    private(set) var mode: SelectionMode
    let purpose: SelectionPurpose
    let isFrozen: Bool
    let preferences: Preferences
    let windows: [WindowInfo]
    private var panels: [OverlayPanel] = []
    private var monitor: Any?
    private var continuation: CheckedContinuation<Selection?, Never>?
    private static var current: SelectionSession?

    static func run(mode: SelectionMode, purpose: SelectionPurpose = .capture, isFrozen: Bool, preferences: Preferences,
                    stills: @escaping @Sendable () async throws -> [CGDirectDisplayID: Capture]) async throws -> (Selection, [CGDirectDisplayID: Capture])? {
        // The windows are made while the screen is being captured, and shown together with the picture.
        async let pictures = stills()
        let session = SelectionSession(mode: mode, purpose: purpose, isFrozen: isFrozen, preferences: preferences)
        current = session
        defer { current = nil }
        session.makePanels()
        let captures: [CGDirectDisplayID: Capture]
        do { captures = try await pictures } catch {
            session.closePanels()
            throw error
        }
        let selection = await withCheckedContinuation { continuation in
            session.continuation = continuation
            session.show(captures)
        }
        return selection.map { ($0, captures) }
    }

    private init(mode: SelectionMode, purpose: SelectionPurpose, isFrozen: Bool, preferences: Preferences) {
        self.mode = mode
        self.purpose = purpose
        self.isFrozen = isFrozen
        self.preferences = preferences
        windows = WindowInfo.onScreen()
    }

    private func makePanels() {
        for screen in NSScreen.screens {
            let panel = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.animationBehavior = .none
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.acceptsMouseMovedEvents = true
            // Said aloud, this also holds for the clear parts. Otherwise a click on a window would go through to it.
            panel.ignoresMouseEvents = false
            panel.contentView = SelectionView(session: self, screen: screen)
            panel.setFrame(screen.frame, display: true)
            panels.append(panel)
        }
    }

    private func show(_ stills: [CGDirectDisplayID: Capture]) {
        for panel in panels {
            (panel.contentView as? SelectionView)?.use(stills)
            panel.orderFrontRegardless()
        }
        BackgroundCursor.allow()
        focus()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            self?.activeView?.handleKey(event)
            return nil
        }
    }

    /// Keys go to the display with the pointer.
    func focus() {
        let panel = panels.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? panels.first
        panel?.makeKey()
        panels.forEach { ($0.contentView as? SelectionView)?.pointerMoved() }
    }

    private var activeView: SelectionView? {
        let views = panels.compactMap { $0.contentView as? SelectionView }
        return views.first(where: \.isDragging) ?? views.first { $0.window.map { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? false } ?? views.first
    }

    func switchMode() {
        guard purpose.allowsWindows else { return }
        mode = mode == .area ? .window : .area
        panels.forEach { ($0.contentView as? SelectionView)?.pointerMoved() }
    }

    func toggleMagnifier() {
        preferences.showsMagnifier.toggle()
        panels.forEach { ($0.contentView as? SelectionView)?.pointerMoved() }
    }

    func finish(_ selection: Selection?) {
        guard let continuation else { return }
        self.continuation = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        NSCursor.arrow.set()
        closePanels()
        continuation.resume(returning: selection)
    }

    private func closePanels() {
        for panel in panels {
            panel.orderOut(nil)
            panel.contentView = nil
        }
        panels = []
    }
}

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Lets the crosshair show although another app stays active. This is a private setting of the window
/// server, looked up at run time; without it the usual arrow stays.
@MainActor
enum BackgroundCursor {
    static func allow() {
        typealias Connection = @convention(c) () -> Int32
        typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let any = UnsafeMutableRawPointer(bitPattern: -2)
        guard let connection = dlsym(any, "CGSMainConnectionID"), let set = dlsym(any, "CGSSetConnectionProperty") else { return }
        let id = unsafeBitCast(connection, to: Connection.self)()
        _ = unsafeBitCast(set, to: SetProperty.self)(id, id, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}
