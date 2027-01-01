@preconcurrency import AVFoundation
import CropenCapture
@preconcurrency import ScreenCaptureKit

public struct RecordingOptions: Sendable {
    public var display: CGDirectDisplayID
    /// In points from the top left of the display.
    public var area: CGRect
    public var fps = 60
    /// One pixel per point.
    public var at1x = false
    public var showsCursor = true
    public var recordsSystemAudio = false
    public var recordsMicrophone = false
    /// `nil` uses the microphone chosen in System Settings.
    public var microphone: String?
    /// Cropen's own windows that belong in the picture. All its others are left out, also those that open later.
    public var ownWindows: Set<CGWindowID> = []
    public init(display: CGDirectDisplayID, area: CGRect) {
        self.display = display
        self.area = area
    }

    /// Whole pixels, and an even number of them, which video needs. The area shrinks to match, so that nothing is scaled.
    static func fit(_ area: CGRect, scale: Double) -> (area: CGRect, width: Int, height: Int) {
        let x = (area.minX * scale).rounded(), y = (area.minY * scale).rounded()
        let width = max(Int((area.width * scale).rounded()) / 2 * 2, 2), height = max(Int((area.height * scale).rounded()) / 2 * 2, 2)
        return (CGRect(x: x / scale, y: y / scale, width: Double(width) / scale, height: Double(height) / scale), width, height)
    }
}

/// Records a part of a display, with sound, to an MP4 file.
public final class ScreenRecorder: NSObject, @unchecked Sendable {
    public struct Result: Sendable {
        public let width: Int, height: Int
        public let scale: Double
        public let duration: Double
    }

    private let options: RecordingOptions
    private let url: URL
    /// Delivers all samples and guards everything below.
    private let queue = DispatchQueue(label: "io.github.dbarobin.cropen.recording", qos: .userInitiated)
    private var writer: RecordingWriter?
    private var stream: SCStream?
    private var microphone: AVCaptureSession?
    private var size = (width: 0, height: 0, scale: 1.0)
    private var isStopping = false
    private var timer: (any DispatchSourceTimer)?
    /// macOS ended the recording, for example because the display was disconnected.
    private let onInterruption: @Sendable () -> Void

    public init(_ options: RecordingOptions, to url: URL, onInterruption: @escaping @Sendable () -> Void) {
        self.options = options
        self.url = url
        self.onInterruption = onInterruption
    }

    private static var now: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    public func start() async throws {
        let filter = try await filter()
        let scale = options.at1x ? 1 : Double(filter.pointPixelScale), fit = RecordingOptions.fit(options.area, scale: scale)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = fit.area
        configuration.width = fit.width
        configuration.height = fit.height
        configuration.captureResolution = .best
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.fps))
        configuration.queueDepth = 8
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        configuration.showsCursor = options.showsCursor
        configuration.capturesAudio = options.recordsSystemAudio
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 48_000
        configuration.channelCount = 2

        var sounds: Set<RecordingWriter.Sound> = []
        if options.recordsSystemAudio { sounds.insert(.system) }
        let session = options.recordsMicrophone ? try makeMicrophone() : nil
        if session != nil { sounds.insert(.microphone) }
        let writer = try RecordingWriter(url: url, width: fit.width, height: fit.height, fps: options.fps, sounds: sounds)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if options.recordsSystemAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        queue.sync {
            self.writer = writer
            self.stream = stream
            microphone = session
            size = (fit.width, fit.height, scale)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(20))
            timer.setEventHandler { [weak self] in self?.writer?.tick(at: Self.now) }
            timer.resume()
            self.timer = timer
        }
        session?.startRunning()
        do { try await stream.startCapture() } catch {
            _ = await end()
            queue.sync { writer.cancel() }
            throw ScreenCapturer.explain(error)
        }
    }

    private func filter() async throws -> SCContentFilter {
        let content: SCShareableContent
        do { content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) } catch { throw ScreenCapturer.explain(error) }
        guard let display = content.displays.first(where: { $0.displayID == options.display }) else { throw CaptureError.targetGone }
        let own = content.applications.filter { $0.processID == getpid() }
        // Normal windows, such as the editor, are recorded like those of any other app.
        let shown = content.windows.filter {
            $0.owningApplication?.processID == getpid() && (options.ownWindows.contains($0.windowID) || (0...NSWindow.Level.floating.rawValue).contains($0.windowLayer))
        }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: shown)
        if #available(macOS 14.2, *) { filter.includeMenuBar = true }
        return filter
    }

    /// After a window of Cropen was opened.
    public func refreshWindows() async {
        guard let stream = queue.sync(execute: { isStopping ? nil : stream }), let filter = try? await filter() else { return }
        try? await stream.updateContentFilter(filter)
    }

    private func makeMicrophone() throws -> AVCaptureSession {
        guard let device = options.microphone.flatMap({ AVCaptureDevice(uniqueID: $0) }) ?? .default(for: .audio) else { throw RecordingError.failed("microphone") }
        let session = AVCaptureSession(), input = try AVCaptureDeviceInput(device: device), output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw RecordingError.failed("microphone") }
        session.addInput(input)
        session.addOutput(output)
        return session
    }

    /// In seconds, without pauses.
    public var elapsed: Double { queue.sync { writer?.clock.elapsed(at: Self.now).seconds ?? 0 } }
    public func pause() { queue.sync { writer?.pause(at: Self.now) } }
    public func resume() { queue.sync { writer?.resume(at: Self.now) } }

    private func end() async -> RecordingWriter? {
        let (writer, stream, session) = queue.sync {
            timer?.cancel()
            timer = nil
            defer { isStopping = true; self.writer = nil; self.stream = nil; microphone = nil }
            return (self.writer, self.stream, microphone)
        }
        session?.stopRunning()
        try? await stream?.stopCapture()
        return writer
    }

    /// Ends the recording and completes the file.
    public func stop() async throws -> Result {
        let time = Self.now
        // Sound is delivered in pieces, and the last one is still on its way.
        if options.recordsSystemAudio || options.recordsMicrophone { try? await Task.sleep(for: .milliseconds(120)) }
        guard let writer = await end() else { throw RecordingError.empty }
        let duration = try await writer.finish(at: time)
        if options.recordsSystemAudio, options.recordsMicrophone { try await VideoExporter.mixSound(in: url) }
        return Result(width: size.width, height: size.height, scale: size.scale, duration: duration.seconds)
    }

    /// Throws the recording away.
    public func cancel() async {
        let writer = await end()
        queue.sync { writer?.cancel() }
        try? FileManager.default.removeItem(at: url)
    }
}

extension ScreenRecorder: SCStreamOutput, SCStreamDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    public func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sample.isValid else { return }
        switch type {
        case .screen:
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
            guard let status = attachments?.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue, let frame = sample.imageBuffer else { return }
            writer?.add(frame, at: sample.presentationTimeStamp)
        case .audio: writer?.add(sample, .system)
        default: break
        }
        if writer?.error != nil { interrupt() }
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let clock = microphone?.synchronizationClock else { return }
        let time = CMSyncConvertTime(sample.presentationTimeStamp, from: clock, to: CMClockGetHostTimeClock())
        guard let moved = try? CMSampleBuffer(copying: sample, withNewTiming: [CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: time, decodeTimeStamp: .invalid)]) else { return }
        writer?.add(moved, .microphone)
    }

    public func stream(_ stream: SCStream, didStopWithError error: any Error) { queue.async { self.interrupt() } }

    private func interrupt() {
        guard !isStopping else { return }
        isStopping = true
        onInterruption()
    }
}
