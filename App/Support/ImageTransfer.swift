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
    /// Tests use another one, to leave the clipboard of the user alone.
    static var pasteboard = NSPasteboard.general

    /// A file with the format, size and color space from the settings.
    private static func encode(_ image: CGImage, _ scale: Double, format: ImageFormat, _ preferences: Preferences) async throws -> (data: Data, extension: String, scale: Double) {
        let halves = preferences.savesAt1x && scale > 1, toSRGB = preferences.convertsToSRGB
        return try await Task.detached(priority: .userInitiated) {
            let image = try ImageFile.convert(image, factor: halves ? 1 / scale : 1, toSRGB: toSRGB), scale = halves ? 1 : scale
            let file = try ImageFile.encode(image, scale: scale, format: format)
            return (file.data, file.extension, scale)
        }.value
    }

    /// Without an extension.
    private static func name(_ app: String?, _ scale: Double, _ preferences: Preferences) -> String {
        FileNameTemplate.name(preferences.fileNameTemplate, app: app) + (preferences.addsScaleSuffix && scale > 1 ? "@\(Int(scale))x" : "")
    }

    static func copy(_ image: CGImage, scale: Double, app: String?, _ preferences: Preferences) async throws {
        let png = try await encode(image, scale, format: .png, preferences)
        let file = preferences.copyMode == .fileAndImage ? try? await temporaryFile(image, scale: scale, app: app, preferences) : nil
        // One item with both: Finder and chats take the file, editors take the image.
        let item = NSPasteboardItem()
        if let file { item.setString(file.absoluteString, forType: .fileURL) }
        item.setData(png.data, forType: .png)
        Exporter.pasteboard.clearContents()
        Exporter.pasteboard.writeObjects([item])
    }

    private static let temporaryFolder = URL.cachesDirectory.appending(path: "io.github.dbarobin.cropen/Shared")

    /// A copy to hand to other apps. These are removed after a day.
    static func temporaryFile(_ image: CGImage, scale: Double, app: String?, _ preferences: Preferences) async throws -> URL {
        let file = try await encode(image, scale, format: preferences.imageFormat, preferences)
        let folder = temporaryFolder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = folder.appending(path: name(app, file.scale, preferences) + "." + file.extension)
        try file.data.write(to: url)
        return url
    }

    /// A new folder that is removed after a day.
    static func temporaryPlace() throws -> URL {
        let folder = temporaryFolder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return folder
    }

    /// The name for a recording, without an extension.
    static func name(at date: Date, _ preferences: Preferences) -> String { FileNameTemplate.name(preferences.fileNameTemplate, date: date) }

    /// Copies a finished recording to the folder from the settings. On the same disk this takes no time and no space.
    static func save(_ file: URL, date: Date, _ preferences: Preferences) async throws -> URL {
        let folder = preferences.folder, name = name(at: date, preferences)
        return try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = FileNameTemplate.freeURL(in: folder, name: name, extension: file.pathExtension)
            try FileManager.default.copyItem(at: file, to: url)
            return url
        }.value
    }

    static func copy(file: URL) {
        pasteboard.clearContents()
        pasteboard.writeObjects([file as NSURL])
    }

    static func removeOldTemporaryFiles() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: temporaryFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for folder in folders {
            let date = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if date.timeIntervalSinceNow < -86_400 { try? FileManager.default.removeItem(at: folder) }
        }
    }

    static func save(_ image: CGImage, scale: Double, app: String?, _ preferences: Preferences) async throws -> URL {
        let file = try await encode(image, scale, format: preferences.imageFormat, preferences), folder = preferences.folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = FileNameTemplate.freeURL(in: folder, name: name(app, file.scale, preferences), extension: file.extension)
        try file.data.write(to: url, options: .withoutOverwriting)
        return url
    }

    /// The extension the user typed decides on the format.
    static func write(_ image: CGImage, scale: Double, to url: URL, _ preferences: Preferences) async throws {
        let isJPEG = ["jpg", "jpeg"].contains(url.pathExtension.lowercased())
        try await encode(image, scale, format: isJPEG ? .jpeg : .png, preferences).data.write(to: url, options: .atomic)
    }
}
