import AVFoundation
import CropenCore
import SwiftUI

/// The bar below the area: the options first, then the controls.
struct RecordingBar: View {
    let recorder: Recorder
    let model: AppModel
    private var preferences: Preferences { model.preferences }

    var body: some View {
        HStack(spacing: 8) {
            switch recorder.phase {
            case .setup: options
            case .finishing: finishing
            default: controls
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .floating(cornerRadius: 16)
        .padding(24)
        .fixedSize()
    }

    private var line: some View { Rectangle().fill(Theme.hairline).frame(width: 1, height: 24).padding(.horizontal, 2) }

    // MARK: Before

    @ViewBuilder private var options: some View {
        Button { recorder.selectAgain() } label: {
            HStack(spacing: 6) {
                Image(systemName: "viewfinder").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text2)
                Text(verbatim: "\(recorder.pixels.width) × \(recorder.pixels.height)").font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.text)
            }
            .padding(.horizontal, 6)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tr("record.selectAgain"))
        .accessibilityLabel(tr("record.selectAgain"))
        line
        SegmentedControl(items: [(.mp4, "MP4"), (.gif, "GIF")], selection: preferences.recordingFormat) { preferences.recordingFormat = $0 }
        line
        HStack(spacing: 2) {
            let hasSound = preferences.recordingFormat == .mp4
            option("record.systemAudio", preferences.recordsSystemAudio ? "speaker.wave.2.fill" : "speaker.slash", preferences.recordsSystemAudio && hasSound) { preferences.recordsSystemAudio.toggle() }
                .disabled(!hasSound).opacity(hasSound ? 1 : 0.35)
            option("record.microphone", preferences.recordsMicrophone ? "mic.fill" : "mic.slash", preferences.recordsMicrophone && hasSound) { toggle(.audio) }
                .disabled(!hasSound).opacity(hasSound ? 1 : 0.35)
            option("record.camera", preferences.recordsCamera ? "video.fill" : "video.slash", preferences.recordsCamera) { toggle(.video) }
            option("record.clicks", "cursorarrow.click.2", preferences.highlightsClicks) { preferences.highlightsClicks.toggle() }
            option("record.keys", "keyboard", preferences.keyDisplay != .off, toggleKeys)
        }
        line
        Button(tr("dialog.cancel")) { recorder.cancel() }.buttonStyle(CropenButtonStyle())
        Button { recorder.begin() } label: { Label(tr("record.start") + "  ↩", systemImage: "record.circle") }.buttonStyle(CropenButtonStyle(kind: .primary))
    }

    private func option(_ key: String, _ symbol: String, _ isOn: Bool, _ action: @escaping () -> Void) -> some View {
        IconButton(title: tr(key), symbol: symbol, isSelected: isOn, action: action)
    }

    private func toggle(_ media: AVMediaType) {
        let path: ReferenceWritableKeyPath<Preferences, Bool> = media == .audio ? \.recordsMicrophone : \.recordsCamera
        if preferences[keyPath: path] {
            preferences[keyPath: path] = false
            if media == .video { recorder.showCamera() }
        } else {
            Task {
                guard await model.permissions.allow(media) else { return }
                preferences[keyPath: path] = true
                if media == .video { recorder.showCamera() }
            }
        }
    }

    private func toggleKeys() {
        guard preferences.keyDisplay == .off else { preferences.keyDisplay = .off; return }
        // macOS only lets apps with this permission see the keys typed elsewhere.
        model.permissions.refresh()
        guard model.permissions.accessibility else { return model.permissions.requestAccessibility() }
        preferences.keyDisplay = .shortcuts
    }

    // MARK: While recording

    @ViewBuilder private var controls: some View {
        let isPaused = recorder.phase == .paused
        HStack(spacing: 8) {
            RecordingDot(isPaused: isPaused)
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                Text(verbatim: recorder.elapsed.clock).font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text).frame(minWidth: 46, alignment: .leading)
            }
        }
        .padding(.leading, 4)
        .accessibilityElement(children: .combine)
        line
        HStack(spacing: 2) {
            IconButton(title: tr(isPaused ? "record.resume" : "record.pause"), symbol: isPaused ? "play.fill" : "pause.fill", isSelected: isPaused) { recorder.togglePause() }
            IconButton(title: tr("record.restart"), symbol: "arrow.counterclockwise") { recorder.restart() }
            IconButton(title: tr("record.discard"), symbol: "trash") { recorder.discard() }
        }
        line
        Button { recorder.stop() } label: { Label(tr("record.stop"), systemImage: "stop.fill") }.buttonStyle(CropenButtonStyle(kind: .primary))
    }

    // MARK: After

    @ViewBuilder private var finishing: some View {
        ProgressView(value: recorder.progress ?? 0).progressViewStyle(.linear).tint(Theme.accent).frame(width: 120)
        Text(tr("record.makingGIF")).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
        Text(verbatim: "\(Int((recorder.progress ?? 0) * 100))%").font(Theme.number).foregroundStyle(Theme.text2).frame(width: 36, alignment: .trailing)
    }
}

/// Breathes slowly while recording.
private struct RecordingDot: View {
    let isPaused: Bool
    @Environment(\.accessibilityReduceMotion) private var isStill

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15, paused: isPaused || isStill)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
            Circle().fill(isPaused ? Theme.text3 : Theme.amber)
                .frame(width: 9, height: 9)
                .opacity(isPaused || isStill ? 1 : 0.55 + 0.45 * cos(phase * 2 * .pi))
        }
        .accessibilityHidden(true)
    }
}
