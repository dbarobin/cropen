@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import CropenCore
@testable import CropenRecording

private func seconds(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 48_000) }

@Suite struct RecordingClockTests {
    @Test func pausesTakeNoTime() {
        var clock = RecordingClock()
        #expect(clock.time(of: seconds(5)) == nil)
        clock.begin(seconds(10))
        clock.pause(seconds(13))
        #expect(clock.time(of: seconds(12)) == seconds(2))
        #expect(clock.time(of: seconds(14)) == nil)
        #expect(clock.elapsed(at: seconds(99)) == seconds(3))
        clock.resume(seconds(20))
        #expect(clock.time(of: seconds(15)) == nil)
        #expect(clock.time(of: seconds(21)) == seconds(4))
        // Delivered late, but from before the pause.
        #expect(clock.time(of: seconds(12.5)) == seconds(2.5))
        clock.pause(seconds(22))
        clock.resume(seconds(30))
        #expect(clock.elapsed(at: seconds(31)) == seconds(6))
    }

    @Test func areasFitWholePixels() {
        let odd = RecordingOptions.fit(CGRect(x: 10.5, y: 3, width: 100.5, height: 51.5), scale: 2)
        #expect(odd.width == 200 && odd.height == 102)
        #expect(odd.area == CGRect(x: 10.5, y: 3, width: 100, height: 51))
        let tiny = RecordingOptions.fit(CGRect(x: 0, y: 0, width: 1, height: 1), scale: 1)
        #expect(tiny.width == 2 && tiny.height == 2)
    }

    @Test func largeVideosUseHEVC() {
        #expect(RecordingWriter.codec(width: 3456, height: 2234) == .h264)
        #expect(RecordingWriter.codec(width: 5120, height: 2880) == .hevc)
        #expect(RecordingWriter.codec(width: 1440, height: 5000) == .hevc)
    }
}

/// Made-up recordings in a folder that is removed afterwards.
private final class Studio {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }
    func url(_ name: String) -> URL { folder.appending(path: name) }

    static func frame(_ gray: UInt8, _ width: Int = 320, _ height: Int = 200) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        memset(CVPixelBufferGetBaseAddress(buffer!)!, Int32(gray), CVPixelBufferGetDataSize(buffer!))
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        return buffer!
    }

    static func tone(at time: Double, length: Double, channels: UInt32, frequency: Double = 440) -> CMSampleBuffer {
        let count = Int((length * 48_000).rounded())
        var format = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                 mBytesPerPacket: 4 * channels, mFramesPerPacket: 1, mBytesPerFrame: 4 * channels, mChannelsPerFrame: channels, mBitsPerChannel: 32, mReserved: 0)
        var description: CMAudioFormatDescription?, block: CMBlockBuffer?, sample: CMSampleBuffer?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &format, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &description)
        let step: Double = frequency * 2 * Double.pi / 48_000
        var values: [Float] = []
        for index in 0..<count {
            let value = Float(sin(Double(index) * step) * 0.3)
            for _ in 0..<channels { values.append(value) }
        }
        let size = values.count * 4
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        CMBlockBufferReplaceDataBytes(with: &values, blockBuffer: block!, offsetIntoDestination: 0, dataLength: size)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: description!, sampleCount: count, presentationTimeStamp: seconds(time), packetDescriptions: nil, sampleBufferOut: &sample)
        return sample!
    }

    static func brightness(_ image: CGImage) -> Int {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Int(context.data!.assumingMemoryBound(to: UInt8.self)[1])
    }

    /// A screen is slower than the encoder, but a test is not.
    static func wait(for writer: RecordingWriter) async throws {
        for _ in 0..<500 where !writer.isReady { try await Task.sleep(for: .milliseconds(2)) }
    }

    /// Two seconds: dark, then bright from the first second on.
    func video(_ name: String = "source.mp4", sounds: Set<RecordingWriter.Sound> = []) async throws -> URL {
        let url = url(name), writer = try RecordingWriter(url: url, width: 320, height: 200, fps: 30, sounds: sounds)
        for step in 0..<60 {
            let time = 100 + Double(step) / 30
            writer.add(Self.frame(step < 30 ? 40 : 200), at: seconds(time))
            for sound in sounds { writer.add(Self.tone(at: time, length: 1 / 30, channels: sound == .system ? 2 : 1, frequency: sound == .system ? 440 : 880), sound) }
            try await Self.wait(for: writer)
        }
        _ = try await writer.finish(at: seconds(102))
        return url
    }
}

@Suite struct RecordingWriterTests {
    @Test func aStillScreenLastsUntilTheEnd() async throws {
        let studio = try Studio(), url = studio.url("still.mp4")
        let writer = try RecordingWriter(url: url, width: 320, height: 200, fps: 60, sounds: [])
        writer.add(Studio.frame(120), at: seconds(50))
        let duration = try await writer.finish(at: seconds(53))
        #expect(duration == seconds(3))
        let info = try await VideoExporter.info(url)
        #expect(abs(info.duration - 3) < 0.05)
        #expect(info.width == 320 && info.height == 200 && !info.hasSound)
    }

    @Test func showsWhatChangedDuringAPause() async throws {
        let studio = try Studio(), url = studio.url("pause.mp4")
        let writer = try RecordingWriter(url: url, width: 320, height: 200, fps: 60, sounds: [.system])
        writer.add(Studio.frame(40), at: seconds(10))
        writer.pause(at: seconds(11))
        writer.add(Studio.frame(200), at: seconds(14))
        writer.add(Studio.tone(at: 14, length: 0.1, channels: 2), .system)
        writer.resume(at: seconds(20))
        _ = try await writer.finish(at: seconds(21))
        #expect(abs(try await VideoExporter.info(url).duration - 2) < 0.05)
        let pictures = await VideoExporter.pictures(url, at: [0.5, 1.5], height: 0)
        try #require(pictures.count == 2)
        #expect(Studio.brightness(pictures[0]) < 90 && Studio.brightness(pictures[1]) > 150)
    }

    @Test func refusesAnEmptyRecording() async throws {
        let studio = try Studio()
        let writer = try RecordingWriter(url: studio.url("empty.mp4"), width: 320, height: 200, fps: 60, sounds: [])
        await #expect(throws: RecordingError.empty) { _ = try await writer.finish(at: seconds(1)) }
    }

    /// Talking over a slide: nothing moves, the Mac is playing something and the microphone is off.
    @Test func aStillScreenKeepsItsSound() async throws {
        let studio = try Studio(), url = studio.url("silent.mp4")
        let writer = try RecordingWriter(url: url, width: 320, height: 200, fps: 60, sounds: [.system, .microphone])
        writer.add(Studio.frame(40), at: seconds(10))
        for step in 1...40 {
            writer.add(Studio.tone(at: 10 + Double(step - 1) / 10, length: 0.1, channels: 2), .system)
            writer.tick(at: seconds(10 + Double(step) / 10))
            try await Task.sleep(for: .milliseconds(20))
        }
        _ = try await writer.finish(at: seconds(14))
        for track in try await AVURLAsset(url: url).load(.tracks) where track.mediaType == .video { #expect(abs(try await track.load(.timeRange).duration.seconds - 4) < 0.05) }
        try await VideoExporter.mixSound(in: url)
        let sound = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .audio).first)
        #expect(abs(try await sound.load(.timeRange).duration.seconds - 4) < 0.05)
    }

    @Test func mixesBothSoundsIntoOneTrack() async throws {
        let studio = try Studio(), url = try await studio.video(sounds: [.system, .microphone])
        #expect(try await AVURLAsset(url: url).loadTracks(withMediaType: .audio).count == 2)
        try await VideoExporter.mixSound(in: url)
        let sounds = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio)
        #expect(sounds.count == 1)
        #expect(abs(try await VideoExporter.info(url).duration - 2) < 0.1)
        #expect(Studio.brightness(try #require(await VideoExporter.pictures(url, at: [1.6], height: 0).first)) > 150)
    }
}

@Suite struct VideoExporterTests {
    @Test func cutsAndScales() async throws {
        let studio = try Studio(), source = try await studio.video(sounds: [.system]), target = studio.url("cut.mp4")
        try await VideoExporter.mp4(source, to: target, range: 1.2...1.8, width: 161)
        let info = try await VideoExporter.info(target)
        #expect(info.width == 160 && info.height == 100 && info.hasSound)
        #expect(abs(info.duration - 0.6) < 0.12)
        // Starts in the bright part, so nothing of the dark one is left.
        #expect(Studio.brightness(try #require(await VideoExporter.pictures(target, at: [0], height: 0).first)) > 150)
        #expect(try await VideoExporter.info(source).width == 320)
        try await VideoExporter.mp4(source, to: target, range: 1.2...1.8)
        #expect(try await Self.firstSample(target) >= 0)
    }

    /// The time of the earliest sample in the file, also of those that players skip.
    private static func firstSample(_ url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url), track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let cursor = try #require(track.makeSampleCursorAtFirstSampleInDecodeOrder())
        return cursor.presentationTimeStamp.seconds
    }

    @Test func removesSound() async throws {
        let studio = try Studio(), source = try await studio.video(sounds: [.system]), target = studio.url("quiet.mp4")
        try await VideoExporter.mp4(source, to: target, range: 0...2, keepsSound: false)
        #expect(try await !VideoExporter.info(target).hasSound)
    }

    @Test func makesAGIF() async throws {
        let studio = try Studio(), source = try await studio.video(), target = studio.url("out.gif")
        try await VideoExporter.gif(source, to: target, range: 0.5...2, width: 160, fps: 10)
        let gif = try #require(CGImageSourceCreateWithURL(target as CFURL, nil))
        // Two pictures, because nothing else changes.
        #expect(CGImageSourceGetCount(gif) == 2)
        let images = (0..<2).compactMap { CGImageSourceCreateImageAtIndex(gif, $0, nil) }
        try #require(images.count == 2)
        #expect(images[0].width == 160 && images[0].height == 100)
        #expect(Studio.brightness(images[0]) < 90 && Studio.brightness(images[1]) > 150)
        #expect(abs(GIFTests.delays(gif).reduce(0, +) - 1.5) < 0.02)
    }

    @Test func neverEnlarges() {
        let info = VideoInfo(width: 1001, height: 501, duration: 1, hasSound: false)
        #expect(VideoExporter.size(info, width: 2000) == (1001, 501))
        #expect(VideoExporter.size(info, width: 501) == (500, 250))
        #expect(VideoExporter.size(info, width: 501, isVideo: false) == (501, 251))
    }
}

@Suite struct GIFTests {
    static func delays(_ gif: CGImageSource) -> [Double] {
        (0..<CGImageSourceGetCount(gif)).map {
            let all = CGImageSourceCopyPropertiesAtIndex(gif, $0, nil) as? [CFString: Any], own = all?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            return own?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? -1
        }
    }

    private static func read(_ url: URL, _ index: Int) throws -> [UInt8] {
        let image = try #require(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, index, nil) })
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: image.width * image.height * 4))
    }

    /// The largest and the average difference of a channel.
    private static func difference(_ a: [UInt8], _ b: [UInt8]) -> (largest: Int, average: Double) {
        let all = zip(a, b).map { abs(Int($0) - Int($1)) }
        return (all.max() ?? 0, Double(all.reduce(0, +)) / Double(all.count))
    }

    private static func picture(_ width: Int, _ height: Int, _ color: (Int, Int) -> (UInt8, UInt8, UInt8)) -> [UInt8] {
        (0..<height).flatMap { y in (0..<width).flatMap { x in let c = color(x, y); return [c.0, c.1, c.2, 255] } }
    }

    @Test func keepsFewColorsExactly() throws {
        let studio = try Studio(), url = studio.url("flat.gif"), encoder = try GIFEncoder(url: url, width: 97, height: 61)
        let first = Self.picture(97, 61) { x, y in (x / 10 + y / 10) % 2 == 0 ? (15, 107, 110) : (246, 245, 241) }
        var second = first
        for y in 20..<30 { for x in 40..<55 { second.replaceSubrange((y * 97 + x) * 4..<(y * 97 + x) * 4 + 3, with: [237, 181, 87]) } }
        try encoder.add(first, at: 0)
        try encoder.add(first, at: 0.1)
        try encoder.add(second, at: 0.333)
        try encoder.finish(at: 1)
        #expect(try Self.read(url, 0) == first)
        #expect(try Self.read(url, 1) == second)
        let delays = Self.delays(try #require(CGImageSourceCreateWithURL(url as CFURL, nil)))
        #expect(delays.count == 2 && abs(delays[0] - 0.33) < 0.001 && abs(delays[1] - 0.67) < 0.001)
    }

    /// Noise fills the code table many times over, and gradients need more colors than there are.
    @Test func survivesManyColors() throws {
        let studio = try Studio(), url = studio.url("noise.gif"), encoder = try GIFEncoder(url: url, width: 300, height: 200)
        var state: UInt32 = 7
        let noise = Self.picture(300, 200) { _, _ in state = state &* 1_664_525 &+ 1_013_904_223; return (UInt8(state >> 24), UInt8(state >> 16 & 255), UInt8(state >> 20 & 255)) }
        let gradient = Self.picture(300, 200) { x, y in (UInt8(x * 255 / 299), UInt8(y * 255 / 199), 128) }
        try encoder.add(noise, at: 0)
        try encoder.add(gradient, at: 0.5)
        try encoder.finish(at: 1)
        #expect(try Self.difference(Self.read(url, 0), noise).average < 20)
        let smooth = try Self.difference(Self.read(url, 1), gradient)
        #expect(smooth.average < 8 && smooth.largest < 48)
    }

    /// Every length of a run of codes ends in the right place, also where the codes grow.
    @Test func endsCleanlyAtAnyLength() throws {
        let studio = try Studio()
        var state: UInt32 = 3
        for width in [1, 2, 3, 254, 255, 256, 257, 509, 510, 511, 765, 766, 767, 768, 3836, 3837, 3838, 3839, 4096] {
            let url = studio.url("\(width).gif"), encoder = try GIFEncoder(url: url, width: width, height: 1)
            let line = Self.picture(width, 1) { _, _ in state = state &* 1_664_525 &+ 1_013_904_223; let v = UInt8(state >> 24) & 0xF8; return (v, v, v) }
            try encoder.add(line, at: 0)
            try encoder.finish(at: 1)
            #expect(try Self.read(url, 0) == line, "\(width)")
        }
    }
}

@Suite @MainActor struct RecordingPreferencesTests {
    private func defaults() -> (UserDefaults, String) {
        let suite = "cropen.tests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    @Test func givesExistingUsersTheShortcut() throws {
        let (defaults, suite) = defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let area = KeyCombo(keyCode: 21, modifiers: 256)
        defaults.set(try JSONEncoder().encode(["area": area]), forKey: "shortcuts")
        #expect(Preferences(defaults: defaults).shortcuts == [.area: area, .record: Preferences.defaultShortcuts[.record]!])
        // Also the next time, and once it is removed it stays away.
        let again = Preferences(defaults: defaults)
        #expect(again.shortcuts[.record] != nil)
        again.setShortcut(nil, for: .record)
        #expect(Preferences(defaults: defaults).shortcuts == [.area: area])
    }

    @Test func leavesATakenShortcutAlone() throws {
        let (defaults, suite) = defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode(["window": Preferences.defaultShortcuts[.record]!]), forKey: "shortcuts")
        #expect(Preferences(defaults: defaults).shortcuts.count == 1)
    }

    @Test func startsLikeScreenshots() {
        let (defaults, suite) = defaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(Preferences(defaults: defaults).afterRecording == [.overlay])
        defaults.set(["pin", "save"], forKey: "afterCapture")
        let preferences = Preferences(defaults: defaults)
        #expect(preferences.afterRecording == [.save])
        preferences.toggle(AfterRecording.copy)
        preferences.toggle(AfterRecording.save)
        #expect(Preferences(defaults: defaults).afterRecording == [.copy])
        preferences.toggle(AfterRecording.copy)
        #expect(preferences.afterRecording == [.save])
    }
}

@Suite struct RecordingHistoryTests {
    @Test func keepsRecordingsNextToScreenshots() throws {
        let studio = try Studio(), store = HistoryStore(folder: studio.url("history")), video = studio.url("a.mp4"), gif = studio.url("a.gif")
        try Data([1]).write(to: video)
        try Data([2]).write(to: gif)
        let entry = HistoryEntry(scale: 2, app: nil, width: 10, height: 10, duration: 3.5, format: "gif")
        try store.write(entry, recordings: [video, gif], thumbnail: Data([3]))
        #expect(store.entries() == [entry] && entry.isRecording)
        #expect(try Data(contentsOf: store.recordingURL(entry.id, "mp4")) == Data([1]))
        #expect(try Data(contentsOf: store.recordingURL(entry.id, "gif")) == Data([2]))
        // An entry from before there were recordings.
        let old = #"{"id":"\#(UUID().uuidString)","date":0,"scale":2,"width":1,"height":1}"#
        #expect(try !JSONDecoder().decode(HistoryEntry.self, from: Data(old.utf8)).isRecording)
    }
}
