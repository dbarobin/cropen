import AppKit
import CropenCore
import ScreenCaptureKit

public struct Capture: Sendable {
    public let image: CGImage
    /// Pixels per point of the display it came from.
    public let scale: Double
    public let appName: String?
    public init(image: CGImage, scale: Double, appName: String? = nil) {
        self.image = image
        self.scale = scale
        self.appName = appName
    }

    /// `rect` is in points from the top left.
    public func cropped(to rect: CGRect) -> Capture? {
        let pixels = CGRect(x: (rect.minX * scale).rounded(), y: (rect.minY * scale).rounded(),
                            width: (rect.width * scale).rounded(), height: (rect.height * scale).rounded())
        return image.cropping(to: pixels).map { Capture(image: $0, scale: scale, appName: appName) }
    }
}

public enum CaptureError: Error, Equatable { case notPermitted, targetGone, system(String) }

/// Takes still images with ScreenCaptureKit.
public struct ScreenCapturer: Sendable {
    public init() {}

    public func display(_ id: CGDirectDisplayID, showsCursor: Bool = false) async throws(CaptureError) -> Capture {
        let content = try await shareable()
        return try await display(id, in: content, showsCursor: showsCursor)
    }

    /// All displays, captured at the same time.
    public func displays(showsCursor: Bool = false) async throws(CaptureError) -> [CGDirectDisplayID: Capture] {
        // An immutable snapshot, which the framework does not mark as Sendable.
        nonisolated(unsafe) let content = try await shareable()
        let results = await withTaskGroup(of: (CGDirectDisplayID, Result<Capture, CaptureError>).self) { group in
            for id in content.displays.map(\.displayID) {
                group.addTask {
                    do throws(CaptureError) { return (id, .success(try await display(id, in: content, showsCursor: showsCursor))) } catch { return (id, .failure(error)) }
                }
            }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        var captures: [CGDirectDisplayID: Capture] = [:]
        for (id, result) in results { captures[id] = try result.get() }
        return captures
    }

    private func display(_ id: CGDirectDisplayID, in content: SCShareableContent, showsCursor: Bool) async throws(CaptureError) -> Capture {
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw .targetGone }
        // Cropen's own overlays float above everything; its normal windows can be captured like any other.
        let overlays = content.windows.filter { $0.owningApplication?.processID == getpid() && $0.windowLayer > NSWindow.Level.floating.rawValue }
        let filter = SCContentFilter(display: display, excludingWindows: overlays)
        if #available(macOS 14.2, *) { filter.includeMenuBar = true }
        return try await image(filter, showsCursor: showsCursor, app: nil)
    }

    /// The window alone, with transparent corners and without its shadow.
    public func window(_ id: CGWindowID) async throws(CaptureError) -> Capture {
        let content = try await shareable()
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw .targetGone }
        return try await image(SCContentFilter(desktopIndependentWindow: window), showsCursor: false, app: window.owningApplication?.applicationName)
    }

    /// The desktop picture of a display, as it looks now. `nil` when macOS does not offer it.
    public func wallpaper(_ id: CGDirectDisplayID) async -> CGImage? {
        if let content = try? await shareable(), let display = content.displays.first(where: { $0.displayID == id }) {
            // Its level is not documented, and it is not the only window behind the desktop icons.
            let windows = content.windows.filter {
                $0.windowLayer <= Int(CGWindowLevelForKey(.desktopWindow)) && $0.frame.intersects(display.frame)
                    && ["Wallpaper", "Desktop Picture"].contains(where: ($0.title ?? "").hasPrefix)
            }
            if !windows.isEmpty, let capture = try? await image(SCContentFilter(display: display, including: windows), showsCursor: false, app: nil) { return capture.image }
        }
        let file = await MainActor.run {
            NSScreen.screens.first { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID == id }.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
        }
        guard let file, let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func shareable() async throws(CaptureError) -> SCShareableContent {
        do { return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) } catch { throw Self.explain(error) }
    }

    private func image(_ filter: SCContentFilter, showsCursor: Bool, app: String?) async throws(CaptureError) -> Capture {
        let scale = Double(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.width = Int((filter.contentRect.width * scale).rounded())
        configuration.height = Int((filter.contentRect.height * scale).rounded())
        configuration.captureResolution = .best
        configuration.showsCursor = showsCursor
        configuration.ignoreShadowsSingleWindow = true
        configuration.ignoreGlobalClipSingleWindow = true
        do {
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            return Capture(image: image, scale: scale, appName: app)
        } catch { throw Self.explain(error) }
    }

    private static func explain(_ error: any Error) -> CaptureError {
        if let error = error as? SCStreamError, error.code == .userDeclined { return .notPermitted }
        return .system(error.localizedDescription)
    }
}

/// A window that can be picked, from front to back.
public struct WindowInfo: Identifiable, Equatable, Sendable {
    public let id: CGWindowID
    /// In global points from the top left of the main display.
    public let frame: CGRect
    public let app: String
    public let isOwn: Bool

    /// Normal windows and panels. Reading these needs no permission.
    public static func onScreen() -> [WindowInfo] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return list.compactMap { entry in
            guard let id = entry[kCGWindowNumber] as? CGWindowID, let layer = entry[kCGWindowLayer] as? Int, (0...8).contains(layer),
                  let bounds = entry[kCGWindowBounds], let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary),
                  frame.width >= 48, frame.height >= 48, (entry[kCGWindowAlpha] as? Double ?? 1) > 0.05 else { return nil }
            return WindowInfo(id: id, frame: frame, app: entry[kCGWindowOwnerName] as? String ?? "", isOwn: entry[kCGWindowOwnerPID] as? pid_t == getpid())
        }
    }
}
