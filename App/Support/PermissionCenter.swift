import AppKit
import AVFoundation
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

    /// Asks macOS for access, and from the second time on opens the list in System Settings.
    func requestScreen() {
        refresh()
        guard !screen else { return }
        if renew("ScreenCapture"), !CGRequestScreenCaptureAccess() { return }
        openSettings("Privacy_ScreenCapture")
    }

    func requestAccessibility() {
        refresh()
        guard !accessibility else { return }
        if renew("Accessibility"), !AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) { return }
        openSettings("Privacy_Accessibility")
    }

    private var renewed: Set<String> = []

    /// Removes Cropen's own entry from the list, so that asking adds it again. macOS ties an entry to the exact
    /// signature: after an update the switch still looks turned on, but no longer counts, and macOS does not ask again.
    /// Only once until Cropen restarts, because access given in the meantime may not show up before that.
    private func renew(_ service: String) -> Bool {
        guard let id = Bundle.main.bundleIdentifier, renewed.insert(service).inserted else { return false }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/tccutil")
        process.arguments = ["reset", service, id]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// Asks for the microphone or the camera, or opens System Settings when that was refused before.
    func allow(_ media: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: media) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: media)
        default:
            openSettings(media == .audio ? "Privacy_Microphone" : "Privacy_Camera")
            return false
        }
    }

    private func openSettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}
