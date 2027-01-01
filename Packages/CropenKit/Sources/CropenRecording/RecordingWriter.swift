@preconcurrency import AVFoundation

public enum RecordingError: Error, Equatable { case empty, failed(String) }

/// Writes frames and sound to an MP4 file. Everything here runs on one queue, the one that delivers the samples.
final class RecordingWriter: @unchecked Sendable {
    enum Sound: CaseIterable { case system, microphone }

    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let sounds: [Sound: AVAssetWriterInput]
    private(set) var clock = RecordingClock()
    /// macOS only sends a frame when something changed, so the last one stands for the time after it.
    private var latest: CVPixelBuffer?
    private var lastTime = CMTime.invalid
    /// A frame that came while the encoder was busy. Nothing may change after it, so it must not get lost.
    private var waiting: (frame: CVPixelBuffer, time: CMTime)?
    private var lastSound: [Sound: CMTime] = [:]
    /// Sound that came while the writer was busy.
    private var waitingSound: [Sound: [CMSampleBuffer]] = [:]
    /// For tests, which are faster than a screen.
    var isReady: Bool { ([video] + sounds.values).allSatisfy(\.isReadyForMoreMediaData) }
    var error: (any Error)? { writer.status == .failed ? writer.error : nil }

    /// H.264 plays everywhere, but ends at 4096 × 2304 pixels.
    static func codec(width: Int, height: Int) -> AVVideoCodecType { max(width, height) <= 4096 && width * height <= 4096 * 2304 ? .h264 : .hevc }

    static func videoSettings(width: Int, height: Int, fps: Int) -> [String: Any] {
        let codec = codec(width: width, height: height)
        // Text needs more than film does, and still screens use a small part of this.
        let bits = Double(width * height) * Double(fps).squareRoot() * (codec == .h264 ? 0.65 : 0.45)
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: Int(min(max(bits, 1_500_000), 60_000_000)),
            AVVideoExpectedSourceFrameRateKey: fps,
            AVVideoMaxKeyFrameIntervalDurationKey: 2,
        ]
        if codec == .h264 { compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
        // The screen is sRGB. Marked as film, its colors look pale in players that take this seriously.
        var transfer = AVVideoTransferFunction_ITU_R_709_2
        if #available(macOS 15, *) { transfer = AVVideoTransferFunction_IEC_sRGB }
        return [
            AVVideoCodecKey: codec, AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: transfer, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
    }

    static func soundSettings(channels: Int) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: channels * 96_000]
    }

    init(url: URL, width: Int, height: Int, fps: Int, sounds: Set<Sound>) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        video = AVAssetWriterInput(mediaType: .video, outputSettings: Self.videoSettings(width: width, height: height, fps: fps))
        video.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video)
        self.sounds = Dictionary(uniqueKeysWithValues: sounds.map {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.soundSettings(channels: $0 == .system ? 2 : 1))
            input.expectsMediaDataInRealTime = true
            return ($0, input)
        })
        for input in [video] + self.sounds.values {
            guard writer.canAdd(input) else { throw RecordingError.failed("input") }
            writer.add(input)
        }
        guard writer.startWriting() else { throw writer.error ?? RecordingError.failed("start") }
        writer.startSession(atSourceTime: .zero)
    }

    func add(_ frame: CVPixelBuffer, at time: CMTime) {
        if #available(macOS 15, *) { CVBufferSetAttachment(frame, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate) }
        latest = frame
        clock.begin(time)
        if let time = clock.time(of: time) { write(frame, time) }
    }

    private func write(_ frame: CVPixelBuffer, _ time: CMTime) {
        guard !lastTime.isValid || time > lastTime, writer.status == .writing else { return }
        guard video.isReadyForMoreMediaData else { waiting = (frame, time); return }
        waiting = nil
        if adaptor.append(frame, withPresentationTime: time) { lastTime = time }
    }

    /// Called several times a second. While the screen stands still it repeats the last frame now and then, because
    /// the writer holds back the sound until the picture has caught up.
    func tick(at time: CMTime) {
        // A microphone that is late or was unplugged would hold back everything else as well.
        if sounds[.microphone] != nil, let now = clock.time(of: time) {
            while true {
                let last = lastSound[.microphone] ?? .zero, end = last + CMTime(value: 1, timescale: 2)
                guard now - end > CMTime(value: 1, timescale: 1), let silence = Self.silence(at: last) else { break }
                lastSound[.microphone] = end
                waitingSound[.microphone, default: []].append(silence)
            }
        }
        flush()
        // A little in the past, since a real frame from just now may still be on its way.
        guard waiting == nil, let latest, let now = clock.time(of: time - CMTime(value: 1, timescale: 8)), now - lastTime > CMTime(value: 1, timescale: 4) else { return }
        write(latest, now)
    }

    private func flush() {
        if let waiting { write(waiting.frame, waiting.time) }
        for (sound, input) in sounds {
            while let sample = waitingSound[sound]?.first, writer.status == .writing, input.isReadyForMoreMediaData {
                waitingSound[sound]?.removeFirst()
                input.append(sample)
            }
        }
    }

    func add(_ sample: CMSampleBuffer, _ sound: Sound) {
        guard sounds[sound] != nil, var time = clock.time(of: sample.presentationTimeStamp) else { return }
        // Clocks differ by a few samples. Joined to the last piece, that does not click.
        if let last = lastSound[sound] {
            if abs((time - last).seconds) < 0.02 { time = last } else if time < last { return }
        }
        guard let moved = try? CMSampleBuffer(copying: sample, withNewTiming: [CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: time, decodeTimeStamp: .invalid)]) else { return }
        lastSound[sound] = time + sample.duration
        waitingSound[sound, default: []].append(moved)
        flush()
    }

    /// Half a second, in the format `ScreenRecorder` asks the microphone for.
    private static func silence(at time: CMTime) -> CMSampleBuffer? {
        let count = 24_000, size = count * 4
        var format = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                 mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        var description: CMAudioFormatDescription?, block: CMBlockBuffer?, sample: CMSampleBuffer?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &format, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &description)
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let description, let block, CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) == noErr else { return nil }
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: description, sampleCount: count, presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &sample)
        return sample
    }

    func pause(at time: CMTime) { clock.pause(time) }

    func resume(at time: CMTime) {
        clock.resume(time)
        // What changed during the pause is on the screen now, and may not change again.
        if let latest { write(latest, clock.elapsed(at: time)) }
    }

    /// The length of the recording.
    func finish(at time: CMTime) async throws -> CMTime {
        guard lastTime.isValid else {
            writer.cancelWriting()
            throw error ?? RecordingError.empty
        }
        let frame = CMTime(value: 1, timescale: 60), end = max(clock.elapsed(at: time), lastTime + frame)
        func settle() async {
            for _ in 0..<200 {
                flush()
                if writer.status != .writing || (waiting == nil && waitingSound.values.allSatisfy(\.isEmpty)) { return }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        // The last frame goes in once more at the very end, after one that may still be waiting.
        // A track without anything left must not keep the others waiting.
        for (sound, input) in sounds where waitingSound[sound, default: []].isEmpty { input.markAsFinished() }
        await settle()
        if let latest, end - lastTime > frame + frame { write(latest, end - frame) }
        await settle()
        latest = nil
        video.markAsFinished()
        sounds.values.forEach { $0.markAsFinished() }
        if writer.status == .writing { writer.endSession(atSourceTime: end) }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? RecordingError.failed("finish") }
        return end
    }

    func cancel() { latest = nil; if writer.status == .writing { writer.cancelWriting() } }
}
