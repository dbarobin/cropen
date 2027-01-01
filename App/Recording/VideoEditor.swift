import AppKit
@preconcurrency import AVFoundation
import CropenCore
import CropenRecording
import Observation
import SwiftUI

/// Cuts a recording and exports it as a video or a GIF. The recording itself stays as it is.
@MainActor @Observable
final class VideoEditor {
    let recording: Recording
    let player: AVPlayer
    private(set) var info: VideoInfo?
    private(set) var pictures: [CGImage] = []
    /// In seconds.
    private(set) var start = 0.0
    private(set) var end: Double
    private(set) var position = 0.0
    private(set) var isPlaying = false
    var format: RecordingFormat
    /// In pixels. 0 keeps the size.
    var width = 0
    var keepsSound = true { didSet { player.isMuted = !keepsSound } }
    private(set) var progress: Double?
    private(set) var isExported = false
    @ObservationIgnored private unowned let model: AppModel
    @ObservationIgnored private var observer: Any?
    @ObservationIgnored private var export: Task<Void, Never>?
    /// Shorter than this is not a video.
    static let shortest = 0.2

    init(model: AppModel, recording: Recording) {
        self.model = model
        self.recording = recording
        end = recording.duration
        format = recording.isGIF ? .gif : .mp4
        player = AVPlayer(url: recording.source)
        player.actionAtItemEnd = .pause
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.moved(to: time.seconds) }
        }
        Task {
            info = try? await VideoExporter.info(recording.source)
            let count = 14
            pictures = await VideoExporter.pictures(recording.source, at: (0..<count).map { (Double($0) + 0.5) / Double(count) * recording.duration }, height: 112)
        }
    }

    func close() {
        export?.cancel()
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        player.replaceCurrentItem(with: nil)
    }

    // MARK: Playing

    private func moved(to time: Double) {
        guard isPlaying else { return }
        position = min(max(time, start), end)
        // The last frame can come a little before the end.
        if time >= end - 0.02 || player.rate == 0 && time > start + 0.1 { player.pause(); isPlaying = false }
    }

    func togglePlaying() {
        if isPlaying { player.pause(); isPlaying = false; return }
        if position >= end - 0.05 || position < start { seek(to: start) }
        player.play()
        isPlaying = true
    }

    func seek(to time: Double) {
        position = min(max(time, 0), recording.duration)
        let target = CMTime(seconds: position, preferredTimescale: 6000)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func stopPlaying() { if isPlaying { togglePlaying() } }
    func scrub(to time: Double) { stopPlaying(); seek(to: min(max(time, start), end)) }

    func setStart(_ time: Double) {
        stopPlaying()
        start = min(max(time, 0), max(end - Self.shortest, 0))
        isExported = false
        seek(to: start)
    }

    func setEnd(_ time: Double) {
        stopPlaying()
        end = max(min(time, recording.duration), min(start + Self.shortest, recording.duration))
        isExported = false
        seek(to: end)
    }

    // MARK: Exporting

    /// Widths smaller than the recording.
    var widths: [Int] { [1920, 1280, 960, 640, 480].filter { $0 < recording.width } }
    private var isChanged: Bool { start > 0 || end < recording.duration || width > 0 || (!keepsSound && info?.hasSound == true) }

    /// What leaves the editor. Without changes, the file as it was recorded.
    private func make() async throws -> URL {
        if !isChanged, recording.file.pathExtension == format.rawValue { return recording.file }
        let target = try Exporter.temporaryPlace().appending(path: Exporter.name(at: recording.date, model.preferences) + "." + format.rawValue)
        let range = start...end, width = width > 0 ? width : nil
        let report: VideoExporter.Progress = { [weak self] value in Task { @MainActor in if self?.progress != nil { self?.progress = value } } }
        switch format {
        case .mp4: try await VideoExporter.mp4(recording.source, to: target, range: range, width: width, keepsSound: keepsSound, progress: report)
        case .gif: try await VideoExporter.gif(recording.source, to: target, range: range, width: width, fps: model.preferences.gifFPS, progress: report)
        }
        return target
    }

    func save() { run { [self] in await model.save(file: $0, date: recording.date) } }

    func copy() {
        run { [self] file in
            do {
                // A file of its own, with a proper name: the recording may be one from the history.
                var file = file
                if file == recording.file {
                    let named = try Exporter.temporaryPlace().appending(path: Exporter.name(at: recording.date, model.preferences) + "." + file.pathExtension)
                    try FileManager.default.copyItem(at: file, to: named)
                    file = named
                }
                Exporter.copy(file: file)
                model.toast.show(tr("toast.copied"), symbol: "checkmark")
                return true
            } catch { return false }
        }
    }

    private func run(_ deliver: @escaping (URL) async -> Bool) {
        guard progress == nil else { return }
        stopPlaying()
        progress = 0
        export = Task {
            defer { progress = nil }
            do { isExported = await deliver(try await make()) } catch is CancellationError {} catch {
                model.toast.show(tr("error.save"), symbol: "exclamationmark.circle", isWarning: true)
            }
        }
    }

    func cancelExport() { export?.cancel() }
}

@MainActor
final class VideoEditorWindowController: NSWindowController, NSWindowDelegate {
    let editor: VideoEditor
    var onClose: (VideoEditorWindowController) -> Void = { _ in }
    private let model: AppModel

    init(model: AppModel, recording: Recording) {
        self.model = model
        editor = VideoEditor(model: model, recording: recording)
        let area = NSScreen.underPointer?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800), shape = Double(recording.width) / Double(max(recording.height, 1))
        // Large enough for the video, when the screen allows it.
        let height = min(max(Double(recording.height) / max(recording.scale, 1), 300), area.height * 0.62), width = min(max(height * shape + 40, 720), area.width * 0.8)
        let window = VideoEditorWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height + 168), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init(window: window)
        window.editor = editor
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Theme.windowNS
        window.contentMinSize = NSSize(width: 720, height: 420)
        window.tabbingMode = .disallowed
        window.delegate = self
        window.contentView = NSHostingView(rootView: VideoEditorView(editor: editor))
        window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
        followLanguage()
    }

    private func followLanguage() {
        withObservationTracking { window?.title = tr("video.title") } onChange: { [weak self] in Task { @MainActor in self?.followLanguage() } }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func present() {
        #if DEBUG
        if Script.isRunning { window?.orderBack(nil); return }
        #endif
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // The history, the card or the saved file still has it, unless all of them are off.
        let isKept = editor.isExported || model.history.entries.contains { $0.id == editor.recording.id } || !model.preferences.afterRecording.isDisjoint(with: [.save, .copy]) || editor.recording.file.path().hasPrefix(URL.cachesDirectory.path()) == false
        return isKept || model.dialogs.confirm(title: tr("video.close.title"), message: tr("video.close.message"), button: tr("close.discard"))
    }

    func windowWillClose(_ notification: Notification) {
        editor.close()
        window?.contentView = nil
        onClose(self)
    }

    // The same menu items as for images.
    @objc func saveImage(_ sender: Any?) { editor.save() }
    @objc func copy(_ sender: Any?) { editor.copy() }
}

private final class VideoEditorWindow: NSWindow {
    weak var editor: VideoEditor?

    override func keyDown(with event: NSEvent) {
        guard let editor else { return super.keyDown(with: event) }
        let step = event.modifierFlags.contains(.shift) ? 1.0 : 1.0 / 30
        switch event.keyCode {
        case 49: editor.togglePlaying() // Space
        case 53: if editor.progress != nil { editor.cancelExport() } else { performClose(nil) }
        case 123: editor.scrub(to: editor.position - step)
        case 124: editor.scrub(to: editor.position + step)
        case 34: editor.setStart(editor.position) // I
        case 31: editor.setEnd(editor.position) // O
        default: super.keyDown(with: event)
        }
    }
}

struct VideoEditorView: View {
    let editor: VideoEditor

    var body: some View {
        VStack(spacing: 0) {
            PlayerView(player: editor.player)
                .background(Color(nsColor: Theme.canvasNS))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline))
                .onTapGesture { editor.togglePlaying() }
                .padding(.horizontal, 20)
                .padding(.top, 36)
            HStack(spacing: 12) {
                Button { editor.togglePlaying() } label: {
                    Image(systemName: editor.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                        .frame(width: 40, height: 48).background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous)).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr(editor.isPlaying ? "video.pause" : "video.play"))
                Timeline(editor: editor).frame(height: 48)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            HStack(spacing: 10) {
                Text(verbatim: "\((editor.position - editor.start).precise)  /  \((editor.end - editor.start).precise)").font(Theme.number).foregroundStyle(Theme.text2).fixedSize()
                Spacer(minLength: 8)
                if let progress = editor.progress { exporting(progress) } else { options }
            }
            .frame(height: 30)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window)
        .ignoresSafeArea()
        .buttonStyle(CropenButtonStyle())
    }

    @ViewBuilder private var options: some View {
        @Bindable var editor = editor
        if editor.info?.hasSound == true {
            IconButton(title: tr("video.sound"), symbol: editor.keepsSound && editor.format == .mp4 ? "speaker.wave.2.fill" : "speaker.slash", isSelected: editor.keepsSound && editor.format == .mp4) { editor.keepsSound.toggle() }
                .disabled(editor.format == .gif)
        }
        Picker(tr("video.size"), selection: $editor.width) {
            Text(tr("video.size.original", editor.recording.width)).tag(0)
            ForEach(editor.widths, id: \.self) { Text(tr("video.size.width", $0)).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
        SegmentedControl(items: [(.mp4, "MP4"), (.gif, "GIF")], selection: editor.format) { editor.format = $0 }
        Button(tr("editor.save")) { editor.save() }
        Button(tr("editor.copy")) { editor.copy() }.buttonStyle(CropenButtonStyle(kind: .primary))
    }

    @ViewBuilder private func exporting(_ progress: Double) -> some View {
        Text(tr("video.exporting")).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
        ProgressView(value: progress).progressViewStyle(.linear).tint(Theme.accent).frame(width: 160)
        Text(verbatim: "\(Int(progress * 100))%").font(Theme.number).foregroundStyle(Theme.text2).frame(width: 36, alignment: .trailing)
        Button(tr("dialog.cancel")) { editor.cancelExport() }
    }
}

private extension Double {
    /// With tenths, for cutting.
    var precise: String { "\(clock).\(Int(Swift.max(self, 0) * 10) % 10)" }
}

/// Pictures from the recording, with a handle at each end of the part to keep.
private struct Timeline: View {
    let editor: VideoEditor
    private static let handle: CGFloat = 13
    @State private var grabbed: Part?
    private enum Part { case start, end, position }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - Self.handle * 2, height = geometry.size.height, length = max(editor.recording.duration, 0.01)
            let left = editor.start / length * width, right = editor.end / length * width
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(Array(editor.pictures.enumerated()), id: \.offset) { _, picture in
                        Image(decorative: picture, scale: 1).resizable().aspectRatio(contentMode: .fill).frame(width: width / Double(editor.pictures.count), height: height).clipped()
                    }
                }
                .frame(width: width, height: height, alignment: .leading)
                .background(Theme.trough)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .offset(x: Self.handle)
                Theme.window.opacity(0.72).frame(width: max(left, 0), height: height).offset(x: Self.handle)
                Theme.window.opacity(0.72).frame(width: max(width - right, 0), height: height).offset(x: Self.handle + right)
                RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2.5)
                    .frame(width: right - left + Self.handle * 2, height: height).offset(x: left)
                grip(height, isLeading: true).offset(x: left)
                grip(height, isLeading: false).offset(x: Self.handle + right)
                Capsule().fill(.white).frame(width: 3, height: height + 6).shadow(color: .black.opacity(0.5), radius: 2)
                    .offset(x: Self.handle + editor.position / length * width - 1.5, y: -3)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let time = (drag.location.x - Self.handle) / width * length
                // Decided once, where the drag began.
                let part = grabbed ?? (abs(drag.startLocation.x - left - Self.handle / 2) < 14 ? .start : abs(drag.startLocation.x - right - Self.handle * 1.5) < 14 ? .end : .position)
                grabbed = part
                switch part {
                case .start: editor.setStart(time + Self.handle / 2 / width * length)
                case .end: editor.setEnd(time - Self.handle / 2 / width * length)
                case .position: editor.scrub(to: time)
                }
            }.onEnded { _ in grabbed = nil })
        }
        .accessibilityElement(children: .contain)
    }

    private func grip(_ height: CGFloat, isLeading: Bool) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: isLeading ? 9 : 0, bottomLeadingRadius: isLeading ? 9 : 0, bottomTrailingRadius: isLeading ? 0 : 9, topTrailingRadius: isLeading ? 0 : 9, style: .continuous)
            .fill(Theme.accent)
            .frame(width: Self.handle, height: height)
            .overlay(Capsule().fill(Theme.onAccent.opacity(0.85)).frame(width: 2.5, height: 16))
            .accessibilityElement()
            .accessibilityLabel(tr(isLeading ? "video.start" : "video.end"))
            .accessibilityValue((isLeading ? editor.start : editor.end).precise)
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 0.1 : -0.1
                if isLeading { editor.setStart(editor.start + step) } else { editor.setEnd(editor.end + step) }
            }
    }
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView(), layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
