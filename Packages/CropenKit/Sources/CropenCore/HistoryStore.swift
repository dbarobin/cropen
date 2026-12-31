import Foundation

/// A screenshot kept on this Mac.
public struct HistoryEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let date: Date
    /// Pixels per point.
    public let scale: Double
    public let app: String?
    public var width: Int
    public var height: Int
    public init(id: UUID = UUID(), date: Date = .now, scale: Double, app: String?, width: Int, height: Int) {
        self.id = id
        self.date = date
        self.scale = scale
        self.app = app
        self.width = width
        self.height = height
    }
}

/// One folder per screenshot, with the image, a thumbnail and the edits.
public struct HistoryStore: Sendable {
    public let folder: URL
    public init(folder: URL = .applicationSupportDirectory.appending(path: "Cropen/History")) { self.folder = folder }

    private func place(_ id: UUID) -> URL { folder.appending(path: id.uuidString) }
    public func imageURL(_ id: UUID) -> URL { place(id).appending(path: "image.png") }
    public func thumbnailURL(_ id: UUID) -> URL { place(id).appending(path: "thumbnail.png") }

    /// Newest first. Skips anything that is damaged.
    public func entries() -> [HistoryEntry] {
        let names = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return names.compactMap { url in
            guard let data = try? Data(contentsOf: url.appending(path: "entry.json")) else { return nil }
            return try? JSONDecoder().decode(HistoryEntry.self, from: data)
        }.sorted { $0.date > $1.date }
    }

    public func document(_ id: UUID) -> Document? {
        (try? Data(contentsOf: place(id).appending(path: "document.json"))).flatMap { try? JSONDecoder().decode(Document.self, from: $0) }
    }

    /// Leaves out what is `nil`. The entry is written last, so a half-written one is never listed.
    public func write(_ entry: HistoryEntry, image: Data?, thumbnail: Data?, document: Document) throws {
        let place = place(entry.id)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try image?.write(to: imageURL(entry.id), options: .atomic)
        try thumbnail?.write(to: thumbnailURL(entry.id), options: .atomic)
        try JSONEncoder().encode(document).write(to: place.appending(path: "document.json"), options: .atomic)
        try JSONEncoder().encode(entry).write(to: place.appending(path: "entry.json"), options: .atomic)
    }

    public func remove(_ id: UUID) { try? FileManager.default.removeItem(at: place(id)) }

    /// Removes screenshots older than the retention.
    public func clean(_ retention: Retention, now: Date = .now) {
        for entry in entries() where now.timeIntervalSince(entry.date) > Double(retention.rawValue) * 86_400 { remove(entry.id) }
    }
}
