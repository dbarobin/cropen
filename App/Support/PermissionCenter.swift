import AppKit
import CropenCore
import Observation

/// What macOS lets Cropen do. macOS does not announce changes, so open windows call `refresh`.
@MainActor @Observable
final class PermissionCenter {
    private(set) var screen = false
    private(set) var accessibility = false

    init() { refresh() }

    func refresh() {
        let screen = CGPreflightScreenCaptureAccess() || Self.canReadWindowTitles
        if screen != self.screen { self.screen = screen }
        let accessibility = Self.isTrustedForAllApps
        if accessibility != self.accessibility { self.accessibility = accessibility }
    }

    /// The preflight answer can stay the same until the app restarts, but titles of other
    /// apps' windows appear as soon as access is granted.
    private static var canReadWindowTitles: Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return list.contains {
            $0[kCGWindowLayer] as? Int == 0 && $0[kCGWindowOwnerPID] as? pid_t != getpid() && !($0[kCGWindowName] as? String ?? "").isEmpty
        }
    }

    /// Since macOS 27.3 access can be limited to some apps, and the plain check says yes to that too.
    /// The constants are looked up at run time because earlier systems do not have them.
    private static var isTrustedForAllApps: Bool {
        func constant(_ name: String) -> CFString? {
            dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)?.assumingMemoryBound(to: Unmanaged<CFString>.self).pointee.takeUnretainedValue()
        }
        guard let key = constant("kAXTrustedCheckOptionTargetBundleIdentifier"), let all = constant("kAXTrustedCheckTargetAllApplications") else { return AXIsProcessTrusted() }
        return AXIsProcessTrustedWithOptions([key: all] as CFDictionary)
    }

    /// Adds Cropen to the list in System Settings and opens it. macOS shows its own prompt only once.
    func requestScreen() {
        if !CGRequestScreenCaptureAccess() { openSettings("Privacy_ScreenCapture") }
    }

    func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        openSettings("Privacy_Accessibility")
    }

    private func openSettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}
