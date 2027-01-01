import AppKit
import AVFoundation
import CropenCapture
import CropenCore
import CropenRecording
import Observation
import SwiftUI

/// Runs one recording at a time, from choosing the options to the finished file.
@MainActor @Observable
final class Recorder {
    enum Phase { case idle, setup, countdown, recording, paused, finishing }

    private(set) var phase = Phase.idle
    /// From 0 to 1, while a GIF is made.
    private(set) var progress: Double?
    private(set) var target = SavedArea(display: 0, rect: .zero)
    @ObservationIgnored weak var model: AppModel?

    @ObservationIgnored private var engine: ScreenRecorder?
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var started = Date.now
    @ObservationIgnored private var bar: FloatingPanel?
    @ObservationIgnored private var frames: [FloatingPanel] = []
    @ObservationIgnored private var effects: RecordingEffects?
    @ObservationIgnored private var camera: CameraBubble?
    @ObservationIgnored private var desktop: FloatingPanel?
    @ObservationIgnored private var observer: (any NSObjectProtocol)?
    @ObservationIgnored private var result: Task<Recording?, Never>?
    /// Counts up, so that a step that took long notices that it is no longer wanted.
    @ObservationIgnored private var turn = 0

    var isRecording: Bool { phase == .recording || phase == .paused }
    /// There is something that quitting would lose.
    var isBusy: Bool { isRecording || phase == .finishing }
    var elapsed: Double { engine?.elapsed ?? 0 }
    private var preferences: Preferences? { model?.preferences }
    private var screen: NSScreen? { NSScreen.screens.first { $0.displayID == target.display } }
    private var isWholeDisplay: Bool { screen.map { target.rect.size == $0.frame.size } ?? false }

    /// The size of the video in pixels.
    var pixels: (width: Int, height: Int) {
        let scale = preferences?.recordsAt1x == true ? 1 : screen?.backingScaleFactor ?? 2
        return (Int((target.rect.width * scale).rounded()) / 2 * 2, Int((target.rect.height * scale).rounded()) / 2 * 2)
    }

    /// What the shortcut does in this phase. `false` when there is no recording yet.
    func advance() -> Bool {
        switch phase {
        case .idle: return false
        case .setup: begin()
        case .recording, .paused: stop()
        case .countdown, .finishing: break
        }
        return true
    }

    // MARK: Before

    func prepare(_ area: SavedArea) {
        guard phase == .idle, let preferences, area.rect.width >= 2, area.rect.height >= 2 else { return }
        turn += 1
        target = area
        preferences.lastRecordingArea = area
        phase = .setup
        showFrames(dims: true)
        showBar()
        showCamera()
    }

    func selectAgain() {
        guard phase == .setup else { return }
        close()
        Task { try? await model?.startRecording(again: true) }
    }

    func cancel() {
        guard phase == .setup || phase == .countdown else { return }
        close()
    }

    func begin() {
        guard phase == .setup, let preferences, let screen else { return }
        phase = .countdown
        hideBar()
        let turn = turn
        Task {
            if preferences.recordingCountdown > 0 {
                guard await Countdown.run(preferences.recordingCountdown, in: target.rect, on: screen), turn == self.turn else { return close() }
                // Let macOS take the countdown off the screen first.
                try? await Task.sleep(for: .milliseconds(80))
            }
            await record()
        }
    }

    private func record() async {
        guard let preferences, let model, let screen else { return close() }
        showFrames(dims: preferences.dimsWhileRecording)
        if preferences.hidesDesktopIcons { await hideDesktop(on: screen) }
        if preferences.highlightsClicks || preferences.keyDisplay != .off {
            effects = RecordingEffects(area: screen.global(target.rect), clicks: preferences.highlightsClicks, keys: preferences.keyDisplay)
        }
        var options = RecordingOptions(display: target.display, area: target.rect)
        options.fps = preferences.recordingFormat == .gif ? 30 : preferences.recordingFPS
        options.at1x = preferences.recordsAt1x
        options.showsCursor = preferences.recordsCursor
        options.recordsSystemAudio = preferences.recordsSystemAudio && preferences.recordingFormat == .mp4
        options.recordsMicrophone = preferences.recordsMicrophone && preferences.recordingFormat == .mp4 && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        options.microphone = preferences.microphoneID.isEmpty ? nil : preferences.microphoneID
        options.ownWindows = Set([effects?.window, camera?.window, desktop].compactMap { $0.map { CGWindowID($0.windowNumber) } })
        // A moment for macOS to show the new windows, so that they are found.
        try? await Task.sleep(for: .milliseconds(60))
        do {
            started = .now
            let file = try Exporter.temporaryPlace().appending(path: Exporter.name(at: started, preferences) + ".mp4")
            let turn = turn
            let engine = ScreenRecorder(options, to: file) { [weak self] in
                Task { @MainActor in if let self, self.turn == turn { self.stop() } }
            }
            try await engine.start()
            self.file = file
            self.engine = engine
            phase = .recording
            if preferences.showsRecordingControls { showBar() }
            // The editor or the settings may open while recording.
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { _ in
                Task { await engine.refreshWindows() }
            }
        } catch {
            close()
            switch error {
            case CaptureError.notPermitted:
                model.permissions.refresh()
                model.guideToScreenAccess()
            case CaptureError.targetGone: model.toast.show(tr("error.targetGone"), symbol: "exclamationmark.circle", isWarning: true)
            case RecordingError.failed("microphone"): model.toast.show(tr("error.microphone"), symbol: "mic.slash", isWarning: true)
            default: model.toast.show(tr("error.recording"), symbol: "exclamationmark.circle", isWarning: true)
            }
        }
    }

    // MARK: While recording

    func togglePause() {
        switch phase {
        case .recording: engine?.pause(); phase = .paused
        case .paused: engine?.resume(); phase = .recording
        default: break
        }
    }

    func restart() { Task { await throwAway(andPrepare: true) } }
    func discard() { Task { await throwAway(andPrepare: false) } }

    private func throwAway(andPrepare: Bool) async {
        guard isRecording, let engine else { return }
        let area = target
        phase = .finishing
        hideBar()
        await engine.cancel()
        if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        close()
        if andPrepare { prepare(area); begin() }
    }

    func stop() {
        guard isRecording else { return }
        let result = Task { await finish() }
        self.result = result
        Task { if let recording = await result.value { await model?.deliver(recording) } }
    }

    /// Without the cards and editors that would close again at once. Also waits for a GIF that is not ready yet.
    func saveBeforeQuitting() async {
        guard let model, let recording = isRecording ? await finish() : await result?.value else { return }
        _ = try? await Exporter.save(recording.file, date: recording.date, model.preferences)
    }

    private func finish() async -> Recording? {
        guard isRecording, let engine, let file, let model, let preferences else { return nil }
        phase = .finishing
        hideBar()
        // Everything but the bar goes at once, to show that the recording is over.
        hideStage()
        defer { close() }
        do {
            let result = try await engine.stop()
            let poster = await VideoExporter.pictures(file, at: [min(result.duration / 2, 1)], height: 720).first
            guard let poster else { throw RecordingError.empty }
            var output = file
            if preferences.recordingFormat == .gif {
                progress = 0
                showBar()
                output = file.deletingPathExtension().appendingPathExtension("gif")
                do {
                    try await VideoExporter.gif(file, to: output, range: 0...result.duration, width: preferences.gifWidth > 0 ? preferences.gifWidth : nil, fps: preferences.gifFPS) { [weak self] value in
                        Task { @MainActor in if self?.progress != nil { self?.progress = value } }
                    }
                } catch {
                    // The video itself is fine, and better than nothing.
                    output = file
                    model.toast.show(tr("error.gif"), symbol: "exclamationmark.circle", isWarning: true)
                }
            }
            return Recording(date: started, source: file, file: output, width: result.width, height: result.height, scale: result.scale, duration: result.duration, poster: poster)
        } catch {
            model.toast.show(tr("error.recording"), symbol: "exclamationmark.circle", isWarning: true)
            return nil
        }
    }

    // MARK: Windows

    private func close() {
        turn += 1
        hideBar()
        hideStage()
        engine = nil
        file = nil
        progress = nil
        phase = .idle
        Memory.trimSoon()
    }

    private func hideStage() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        (frames + [desktop].compactMap(\.self)).forEach { $0.orderOut(nil); $0.contentView = nil }
        frames = []
        desktop = nil
        effects?.close()
        effects = nil
        camera?.close()
        camera = nil
    }

    #if DEBUG
    var barNumber: Int? { bar?.windowNumber }
    func demonstrate() { effects?.demonstrate() }
    #endif

    private func hideBar() {
        bar?.orderOut(nil)
        bar?.contentView = nil
        bar = nil
    }

    private func showBar() {
        guard let screen else { return }
        hideBar()
        let host = PanelHost(rootView: RecordingBar(recorder: self, model: model!))
        let panel = FloatingPanel(screen.place(host.fittingSize, near: screen.global(target.rect)))
        panel.contentView = host
        panel.isMovableByWindowBackground = true
        bar = panel
        // While recording, the keys belong to the app that is being recorded.
        if phase == .setup {
            panel.takesKeys = true
            panel.onKey = { [weak self] event in
                switch event.keyCode {
                case 53: self?.cancel()
                case 36, 76: self?.begin()
                default: return false
                }
                return true
            }
        }
        panel.orderFrontRegardless()
        if phase == .setup { panel.makeKey() }
    }

    /// The edge of the area, and the shade around it. Neither is part of the recording.
    private func showFrames(dims: Bool) {
        frames.forEach { $0.orderOut(nil); $0.contentView = nil }
        frames = []
        guard let screen, !isWholeDisplay else { return }
        let panel = FloatingPanel(screen.frame)
        panel.ignoresMouseEvents = true
        panel.contentView = RecordingFrame(frame: NSRect(origin: .zero, size: screen.frame.size), area: target.rect, dims: dims, scale: screen.backingScaleFactor)
        panel.orderFrontRegardless()
        frames = [panel]
    }

    /// Follows the switch in the bar.
    func showCamera() {
        guard phase == .setup, let preferences, let screen else { return }
        camera?.close()
        camera = nil
        guard preferences.recordsCamera, AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        camera = CameraBubble(device: preferences.cameraID, in: screen.global(target.rect))
        if camera == nil { model?.toast.show(tr("error.camera"), symbol: "video.slash", isWarning: true) }
        bar?.orderFrontRegardless()
    }

    /// Puts the wallpaper in front of the icons.
    private func hideDesktop(on screen: NSScreen) async {
        guard let image = await model?.capturer.wallpaper(screen.displayID) else { return }
        let panel = FloatingPanel(screen.frame, level: NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 1))
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.contentsGravity = .resizeAspectFill
        panel.contentView = view
        panel.orderFrontRegardless()
        desktop = panel
    }
}

private final class RecordingFrame: NSView {
    init(frame: NSRect, area: CGRect, dims: Bool, scale: CGFloat) {
        super.init(frame: frame)
        wantsLayer = true
        let hole = CGRect(x: area.minX, y: frame.height - area.maxY, width: area.width, height: area.height)
        if dims {
            let shade = CAShapeLayer(), path = CGMutablePath()
            path.addRect(bounds)
            path.addRect(hole)
            shade.path = path
            shade.fillRule = .evenOdd
            shade.fillColor = NSColor(hex: 0x0B161A, alpha: 0.34).cgColor
            layer?.addSublayer(shade)
        }
        // Outside the area, and light with a dark edge, to be seen on anything.
        for (inset, width, color) in [(-2.0, 4.0, NSColor(white: 0, alpha: 0.3)), (-1.5, 2.0, NSColor(hex: 0x56BDB7))] {
            let line = CAShapeLayer()
            line.path = CGPath(roundedRect: hole.insetBy(dx: inset, dy: inset), cornerWidth: 2, cornerHeight: 2, transform: nil)
            line.fillColor = nil
            line.strokeColor = color.cgColor
            line.lineWidth = width
            line.contentsScale = scale
            layer?.addSublayer(line)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}
