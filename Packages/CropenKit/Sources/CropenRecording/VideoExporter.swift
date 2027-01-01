@preconcurrency import AVFoundation
import CoreImage
import VideoToolbox

public struct VideoInfo: Sendable, Equatable {
    public let width: Int, height: Int
    /// In seconds.
    public let duration: Double
    public let hasSound: Bool
}

/// Changes finished recordings. The original file is never touched, except by `mixSound`.
public enum VideoExporter {
    public typealias Progress = @Sendable (Double) -> Void

    public static func info(_ url: URL) async throws -> VideoInfo {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RecordingError.empty }
        let (size, transform) = try await track.load(.naturalSize, .preferredTransform), box = CGRect(origin: .zero, size: size).applying(transform)
        return VideoInfo(width: Int(box.width.rounded()), height: Int(box.height.rounded()), duration: try await asset.load(.duration).seconds,
                         hasSound: try await !asset.loadTracks(withMediaType: .audio).isEmpty)
    }

    /// Pictures at the given times, in order.
    public static func pictures(_ url: URL, at times: [Double], height: Double) async -> [CGImage] {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 0, height: height)
        // By default any nearby frame will do, which can be seconds away.
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceAfter = .zero
        var pictures: [CGImage] = []
        for time in times { if let image = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image { pictures.append(image) } }
        return pictures
    }

    private static func range(_ range: ClosedRange<Double>) -> CMTimeRange {
        CMTimeRange(start: CMTime(seconds: range.lowerBound, preferredTimescale: 6000), end: CMTime(seconds: range.upperBound, preferredTimescale: 6000))
    }

    /// Encodes the part again, so that what was cut off is not in the file anymore.
    public static func mp4(_ source: URL, to target: URL, range: ClosedRange<Double>, width: Int? = nil, keepsSound: Bool = true, progress: @escaping Progress = { _ in }) async throws {
        let asset = AVURLAsset(url: source), info = try await info(source), composition = AVMutableComposition(), part = self.range(range)
        guard let video = try await asset.loadTracks(withMediaType: .video).first,
              let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw RecordingError.empty }
        let transform = try await video.load(.preferredTransform)
        try track.insertTimeRange(part, of: video, at: .zero)
        track.preferredTransform = transform
        if keepsSound {
            for sound in try await asset.loadTracks(withMediaType: .audio) {
                let available = try await sound.load(.timeRange).intersection(part)
                guard available.duration > .zero, let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                try track.insertTimeRange(available, of: sound, at: available.start - part.start)
            }
        }
        let (outputWidth, outputHeight) = size(info, width: width), isLarge = RecordingWriter.codec(width: outputWidth, height: outputHeight) == .hevc
        guard let session = AVAssetExportSession(asset: composition, presetName: isLarge ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality) else { throw RecordingError.failed("export") }
        // Without this, macOS copies the frames before the cut into the file and only hides them.
        let scale = CGAffineTransform(scaleX: Double(outputWidth) / Double(info.width), y: Double(outputHeight) / Double(info.height))
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(transform.concatenating(scale), at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: part.duration)
        instruction.layerInstructions = [layer]
        let redrawn = AVMutableVideoComposition()
        redrawn.instructions = [instruction]
        redrawn.renderSize = CGSize(width: outputWidth, height: outputHeight)
        redrawn.frameDuration = CMTime(value: 1, timescale: 60)
        // Still parts of a recording have few frames, and get no more than that.
        redrawn.sourceTrackIDForFrameTiming = track.trackID
        session.videoComposition = redrawn
        session.outputURL = target
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        try? FileManager.default.removeItem(at: target)
        // Reading the progress and cancelling are safe from any thread, which the framework does not say.
        nonisolated(unsafe) let export = session
        let watching = Task { while !Task.isCancelled { progress(Double(export.progress)); try? await Task.sleep(for: .milliseconds(100)) } }
        defer { watching.cancel() }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in export.exportAsynchronously { continuation.resume() } }
        } onCancel: { export.cancelExport() }
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: target)
            if Task.isCancelled { throw CancellationError() }
            throw session.error ?? RecordingError.failed("export")
        }
    }

    /// Even numbers, and never larger than the original.
    static func size(_ info: VideoInfo, width: Int?, isVideo: Bool = true) -> (Int, Int) {
        guard let width, width > 0, width < info.width else { return (info.width, info.height) }
        let height = Double(width) * Double(info.height) / Double(info.width)
        return isVideo ? (max(width / 2 * 2, 2), max(Int((height / 2).rounded()) * 2, 2)) : (width, max(Int(height.rounded()), 1))
    }

    /// `width` of `nil` keeps the size. Reads and writes frame by frame, so length does not cost memory.
    public static func gif(_ source: URL, to target: URL, range: ClosedRange<Double>, width: Int? = nil, fps: Int, progress: @escaping Progress = { _ in }) async throws {
        let info = try await info(source), (outputWidth, outputHeight) = size(info, width: width, isVideo: false), asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RecordingError.empty }
        let transform = try await track.load(.preferredTransform)
        let reader = try AVAssetReader(asset: asset), output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        reader.timeRange = CMTimeRange(start: .zero, end: CMTime(seconds: range.upperBound, preferredTimescale: 6000))
        guard reader.startReading() else { throw reader.error ?? RecordingError.failed("read") }
        try? FileManager.default.removeItem(at: target)
        let encoder = try GIFEncoder(url: target, width: outputWidth, height: outputHeight)
        let canvas = CGContext(data: nil, width: outputWidth, height: outputHeight, bitsPerComponent: 8, bytesPerRow: outputWidth * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        guard let canvas, let pixels = canvas.data else { throw RecordingError.failed("memory") }
        canvas.interpolationQuality = .high
        let length = range.upperBound - range.lowerBound, step = 1 / Double(fps), renderer = CIContext(options: [.cacheIntermediates: false])
        var tick = 0, current: CVPixelBuffer?
        /// Shows the frame that was on the screen at every step before `time`.
        func advance(to time: Double) throws {
            guard let frame = current, Double(tick) * step < time else { return }
            try autoreleasepool {
                let image = CIImage(cvPixelBuffer: frame)
                if let picture = renderer.createCGImage(transform.isIdentity ? image : image.oriented(.init(transform)), from: transform.isIdentity ? image.extent : image.oriented(.init(transform)).extent, format: .RGBA8, colorSpace: canvas.colorSpace) {
                    canvas.draw(picture, in: CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight))
                    try encoder.add(pixels.assumingMemoryBound(to: UInt8.self), at: Double(tick) * step)
                }
            }
            current = nil
            while Double(tick) * step < time { tick += 1 }
            progress(min(Double(tick) * step / length, 1))
        }
        do {
            while let sample = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let frame = sample.imageBuffer else { continue }
                let time = sample.presentationTimeStamp.seconds - range.lowerBound
                if time > 0 { try advance(to: min(time, length)) }
                if time < length { current = frame }
            }
            guard reader.status == .completed else { throw reader.error ?? RecordingError.failed("read") }
            try advance(to: length)
            try encoder.finish(at: length)
        } catch {
            reader.cancelReading()
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    /// Many players and websites only play the first sound track, so the microphone and the Mac share one. The picture is copied as it is.
    static func mixSound(in url: URL) async throws {
        let asset = AVURLAsset(url: url), sounds = try await asset.loadTracks(withMediaType: .audio)
        guard sounds.count > 1, let video = try await asset.loadTracks(withMediaType: .video).first else { return }
        let target = url.deletingPathExtension().appendingPathExtension("mixed.mp4")
        let reader = try AVAssetReader(asset: asset), writer = try AVAssetWriter(outputURL: target, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let pictures = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        let mixed = AVAssetReaderAudioMixOutput(audioTracks: sounds, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        let pictureInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: try await video.load(.formatDescriptions).first)
        let soundInput = AVAssetWriterInput(mediaType: .audio, outputSettings: RecordingWriter.soundSettings(channels: 2))
        reader.add(pictures)
        reader.add(mixed)
        writer.add(pictureInput)
        writer.add(soundInput)
        guard reader.startReading(), writer.startWriting() else { throw reader.error ?? writer.error ?? RecordingError.failed("mix") }
        writer.startSession(atSourceTime: .zero)
        let duration = try await asset.load(.duration)
        let picturePipe = Pipe(output: pictures, input: pictureInput), soundPipe = Pipe(output: mixed, input: soundInput)
        async let first: Void = picturePipe.run()
        async let second: Void = soundPipe.run()
        _ = await (first, second)
        writer.endSession(atSourceTime: duration)
        await writer.finishWriting()
        guard reader.status == .completed, writer.status == .completed else {
            try? FileManager.default.removeItem(at: target)
            throw reader.error ?? writer.error ?? RecordingError.failed("mix")
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: target)
    }
}

/// Moves one track from a reader to a writer, on a queue of its own.
private final class Pipe: @unchecked Sendable {
    private let output: AVAssetReaderOutput, input: AVAssetWriterInput
    private var isDone = false
    init(output: AVAssetReaderOutput, input: AVAssetWriterInput) {
        self.output = output
        self.input = input
    }

    func run() async {
        await withCheckedContinuation { continuation in
            input.requestMediaDataWhenReady(on: DispatchQueue(label: "io.github.dbarobin.cropen.pipe")) { [self] in
                while input.isReadyForMoreMediaData, !isDone {
                    if let sample = output.copyNextSampleBuffer(), input.append(sample) { continue }
                    isDone = true
                    input.markAsFinished()
                    continuation.resume()
                }
            }
        }
    }
}

private extension CGImagePropertyOrientation {
    init(_ transform: CGAffineTransform) {
        switch (transform.a, transform.b) {
        case (0, 1): self = .right
        case (0, -1): self = .left
        case (-1, 0): self = .down
        default: self = .up
        }
    }
}
