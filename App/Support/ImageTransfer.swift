import AppKit
import CropenCapture
import CropenCore
import CropenRender
import UniformTypeIdentifiers

/// Images from the clipboard, from files and from dragging.
@MainActor
enum ImageSource {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff, NSPasteboard.PasteboardType(UTType.jpeg.identifier), NSPasteboard.PasteboardType(UTType.heic.identifier)]

    static func read(_ pasteboard: NSPasteboard) -> Capture? {
        // A copied file also offers its icon as an image, so files come first.
        if let url = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])?.first as? URL {
            return read(url)
        }
        return types.dropFirst().lazy.compactMap { pasteboard.data(forType: $0) }.compactMap { read($0, app: nil) }.first
    }

    static func read(_ url: URL) -> Capture? { (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap { read($0, app: nil) } }

    private static func read(_ data: Data, app: String?) -> Capture? {
        guard let (image, scale) = ImageFile.read(data) else { return nil }
        // Without a density in the file, assume the picture was made on a display like this one.
        return Capture(image: image, scale: scale ?? Double(NSScreen.main?.backingScaleFactor ?? 2), appName: app)
    }
}

/// Finished images on their way out. Everything here is flat pixels.
@MainActor
enum Exporter {
    private static func png(_ image: CGImage, _ scale: Double) async throws -> Data {
        try await Task.detached(priority: .userInitiated) { try ImageFile.png(image, scale: scale) }.value
    }

    static func copy(_ image: CGImage, scale: Double) async throws {
        let data = try await png(image, scale)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .png)
    }

    static func save(_ image: CGImage, scale: Double, app: String?, _ preferences: Preferences) async throws -> URL {
        let data = try await png(image, scale), folder = preferences.folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = FileNameTemplate.freeURL(in: folder, name: FileNameTemplate.name(preferences.fileNameTemplate, app: app), extension: "png")
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }

    static func write(_ image: CGImage, scale: Double, to url: URL) async throws { try await png(image, scale).write(to: url, options: .atomic) }
}
