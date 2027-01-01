import AppKit
import CropenCapture
import CropenCore
import CropenRecording
import SwiftUI

/// A finished recording on its way through the app.
struct Recording: Identifiable, Sendable {
    var id = UUID()
    var date = Date.now
    /// The video as it was recorded. Editing starts from this, also for a GIF.
    let source: URL
    /// What is copied, saved and dragged: the video itself, or the GIF made from it.
    let file: URL
    let width: Int, height: Int
    let scale: Double
    /// In seconds.
    let duration: Double
    let poster: CGImage
    var isGIF: Bool { file.pathExtension == "gif" }

    /// A video from somewhere else. Cropen only reads it.
    static func open(_ url: URL) async throws -> Recording {
        let info = try await VideoExporter.info(url)
        guard let poster = await VideoExporter.pictures(url, at: [0], height: 720).first else { throw RecordingError.empty }
        return Recording(source: url, file: url, width: info.width, height: info.height, scale: 1, duration: info.duration, poster: poster)
    }
}

extension Double {
    /// Seconds as 0:07, 12:05 or 1:02:03.
    var clock: String {
        let all = Int(Swift.max(self, 0)), (hours, minutes, seconds) = (all / 3600, all / 60 % 60, all % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds) : String(format: "%d:%02d", minutes, seconds)
    }
}

extension AppModel {
    func deliver(_ recording: Recording) async {
        preferences.captureCount += 1
        if preferences.playsSound { Shutter.play() }
        history.add(recording)
        let actions = preferences.afterRecording
        if actions.contains(.edit) { edit(recording) }
        if actions.contains(.overlay) { quick.show(recording) }
        if actions.contains(.copy) { copy(recording, isQuiet: actions.contains(.save)) }
        if actions.contains(.save) { await save(recording) }
    }

    /// With the name from the settings, since this is what gets pasted.
    func copy(_ recording: Recording, isQuiet: Bool = false) {
        do {
            let url = try Exporter.temporaryPlace().appending(path: Exporter.name(at: recording.date, preferences) + "." + recording.file.pathExtension)
            try FileManager.default.copyItem(at: recording.file, to: url)
            Exporter.copy(file: url)
            if !isQuiet { toast.show(tr("toast.copied"), symbol: "checkmark") }
        } catch { toast.show(tr("error.save"), symbol: "exclamationmark.circle", isWarning: true) }
    }

    func save(_ recording: Recording) { Task { await save(recording) } }

    @discardableResult
    func save(_ recording: Recording) async -> Bool { await save(file: recording.file, date: recording.date) }

    @discardableResult
    func save(file: URL, date: Date) async -> Bool {
        do {
            let url = try await Exporter.save(file, date: date, preferences)
            toast.show(tr("toast.saved", url.lastPathComponent), symbol: "checkmark", button: tr("toast.reveal")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            return true
        } catch {
            toast.show(tr("error.save"), symbol: "exclamationmark.circle", isWarning: true)
            return false
        }
    }
}

/// Marks a thumbnail as a recording.
struct RecordingBadge: View {
    let duration: Double, isGIF: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: isGIF ? "photo.stack" : "play.fill").font(.system(size: 8.5, weight: .bold))
            Text(verbatim: (isGIF ? "GIF " : "") + max(duration, 1).clock).font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .frame(height: 19)
        .background(Color(nsColor: NSColor(hex: 0x10181B, alpha: 0.78)), in: Capsule())
        .fixedSize()
        .allowsHitTesting(false)
    }
}
