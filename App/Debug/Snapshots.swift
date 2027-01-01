#if DEBUG
import AppKit
import CropenCapture
import CropenCore
import SwiftUI

/// `Cropen --snapshots <folder>` draws the settings with sample data, for checking the layout.
@MainActor
enum Snapshots {
    static func write(to folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "io.github.dbarobin.cropen.snapshots"
        for language in [AppLanguage.en, .zhHans] {
            for appearance in [AppAppearance.light, .dark] {
                UserDefaults.standard.removePersistentDomain(forName: suite)
                guard let defaults = UserDefaults(suiteName: suite) else { return }
                let preferences = Preferences(defaults: defaults)
                preferences.language = language
                preferences.appearance = appearance
                preferences.captureCount = 1234
                preferences.redactionCount = 567
                let model = AppModel(preferences: preferences)
                model.applyAppearance()
                let suffix = (language == .en ? "en" : "zh") + "-" + appearance.rawValue + ".png"
                for tab in PreferencesTab.allCases {
                    // Taller than the window, to see everything that scrolls.
                    let height = tab == .about ? PreferencesTab.size.height : tab == .capture ? 1700 : tab == .recording ? 1400 : 900
                    await save(tab.view(model).frame(width: PreferencesTab.size.width, height: height).background(Theme.window), folder.appending(path: "\(tab)-\(suffix)"))
                }
                preferences.showsOverlay = false
                await save(PreferencesTab.capture.view(model).frame(width: PreferencesTab.size.width, height: 1500).background(Theme.window), folder.appending(path: "capture-off-\(suffix)"))
                await save(EditorWelcome(isTargeted: false, paste: {}, open: {}).frame(width: 720, height: 440), folder.appending(path: "welcome-\(suffix)"))
            }
        }
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// Draws in a window that is never shown, since some controls need one.
    private static func save(_ view: some View, _ url: URL) async {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(150))
        let scale = 2.0, size = host.bounds.size
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }
}
#endif
