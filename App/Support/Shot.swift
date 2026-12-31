import CropenCapture
import CropenCore
import CropenRender
import CoreGraphics
import Foundation

/// A screenshot on its way through the app, with its edits.
struct Shot: Identifiable, Sendable {
    let id: UUID
    let capture: Capture
    var document: Document
    init(id: UUID = UUID(), capture: Capture, document: Document = Document()) {
        self.id = id
        self.capture = capture
        self.document = document
    }

    /// The image with everything that was done to it. Drawn away from the main thread.
    func render(wallpaper: CGImage? = nil) async throws -> CGImage {
        try await Task.detached(priority: .userInitiated) { try Renderer.render(document, on: capture.image, scale: capture.scale, wallpaper: wallpaper) }.value
    }
}
