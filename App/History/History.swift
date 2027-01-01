import AppKit
import CropenCapture
import CropenCore
import CropenRender
import Observation

/// Recent screenshots, kept only on this Mac.
@MainActor @Observable
final class History {
    private(set) var entries: [HistoryEntry] = []
    /// Goes up when a thumbnail changes, so that views read it again.
    private(set) var versions: [UUID: Int] = [:]
    let store: HistoryStore
    @ObservationIgnored private let preferences: Preferences
    /// Files are written one after the other, in the order things happened.
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var cleaning: Task<Void, Never>?

    init(preferences: Preferences, store: HistoryStore = HistoryStore()) {
        self.preferences = preferences
        self.store = store
    }

    func start() {
        entries = store.entries()
        cleaning = Task {
            while !Task.isCancelled {
                clean()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    func clean() {
        store.clean(preferences.retention)
        entries = store.entries()
    }

    private func enqueue(_ job: @escaping @Sendable () async -> Void) {
        let previous = work
        work = Task.detached(priority: .utility) {
            await previous?.value
            await job()
        }
    }
    func finishWriting() async { await work?.value }

    func add(_ shot: Shot) {
        guard preferences.retention != .never else { return }
        let image = shot.capture.image
        let entry = HistoryEntry(id: shot.id, scale: shot.capture.scale, app: shot.capture.appName, width: image.width, height: image.height)
        entries.insert(entry, at: 0)
        write(entry, shot, image: image)
    }

    func add(_ recording: Recording) {
        guard preferences.retention != .never else { return }
        let entry = HistoryEntry(id: recording.id, date: recording.date, scale: recording.scale, app: nil, width: recording.width, height: recording.height, duration: recording.duration, format: recording.file.pathExtension)
        entries.insert(entry, at: 0)
        let store = store
        enqueue { [weak self] in
            do {
                try store.write(entry, recordings: recording.isGIF ? [recording.source, recording.file] : [recording.source], thumbnail: try ImageFile.png(try ImageThumbnail.make(recording.poster, side: 560), scale: 1))
            } catch {
                store.remove(entry.id)
                await self?.forget(entry.id)
            }
            await self?.changed(entry.id)
        }
    }

    private func forget(_ id: UUID) { entries.removeAll { $0.id == id } }

    func recording(_ id: UUID) async -> Recording? {
        await finishWriting()
        guard let entry = entries.first(where: { $0.id == id }), let duration = entry.duration, let (poster, _) = (try? Data(contentsOf: store.thumbnailURL(id))).flatMap({ ImageFile.read($0) }) else { return nil }
        let source = store.recordingURL(id, "mp4"), file = store.recordingURL(id, entry.format ?? "mp4")
        guard FileManager.default.fileExists(atPath: source.path(percentEncoded: false)) else { return nil }
        return Recording(id: id, date: entry.date, source: source, file: file, width: entry.width, height: entry.height, scale: entry.scale, duration: duration, poster: poster)
    }

    /// Keeps the edits. With "only the redacted image", what the redactions cover is removed from the file as well.
    func update(_ shot: Shot) {
        guard let entry = entries.first(where: { $0.id == shot.id }), !entry.isRecording else { return }
        let burns = preferences.historyRedactedOnly && !shot.document.redactions.isEmpty
        write(entry, shot, image: burns ? shot.capture.image : nil, burns: burns)
    }

    private func write(_ entry: HistoryEntry, _ shot: Shot, image: CGImage?, burns: Bool = false) {
        let store = store, id = shot.id
        enqueue { [weak self] in
            do {
                var document = shot.document, original = image
                if burns {
                    original = try Renderer.render(Document(redactions: document.redactions), on: shot.capture.image, scale: shot.capture.scale)
                    document.redactions = []
                }
                let data = try original.map { try ImageFile.png($0, scale: shot.capture.scale) }
                let small = try ImageThumbnail.make(try Renderer.render(shot.document, on: shot.capture.image, scale: shot.capture.scale), side: 560)
                try store.write(entry, image: data, thumbnail: try ImageFile.png(small, scale: 1), document: document)
            } catch { store.remove(id) }
            await self?.changed(id)
        }
    }

    private func changed(_ id: UUID) { versions[id, default: 0] += 1 }

    func shot(_ id: UUID) async -> Shot? {
        await finishWriting()
        guard let entry = entries.first(where: { $0.id == id }), let data = try? Data(contentsOf: store.imageURL(id)), let (image, _) = ImageFile.read(data) else { return nil }
        return Shot(id: id, capture: Capture(image: image, scale: entry.scale, appName: entry.app), document: store.document(id) ?? Document())
    }

    func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
        versions[id] = nil
        let store = store
        enqueue { store.remove(id) }
    }

    func removeAll() { entries.map(\.id).forEach(remove) }
}

enum ImageThumbnail {
    static func make(_ image: CGImage, side: Double) throws -> CGImage { try ImageFile.thumbnail(image, side: side) }
}
