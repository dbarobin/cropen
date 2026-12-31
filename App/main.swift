import AppKit
import CropenVision

// Run by Cropen itself once per build, so that the memory this needs is returned to macOS.
if CommandLine.arguments.contains("--prepare-recognition") {
    exit((try? TextFinder.prepare()) == nil ? 1 : 0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
