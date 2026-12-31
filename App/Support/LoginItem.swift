import Foundation
import ServiceManagement

/// Opens Cropen at login.
///
/// macOS refuses the regular way when it remembers a copy of the app from another place with another signature,
/// and the app cannot remove that entry itself. A launch agent of its own does the same then.
@MainActor
enum LoginItem {
    private static var agent: URL {
        .libraryDirectory.appending(path: "LaunchAgents/\(Bundle.main.bundleIdentifier ?? "cropen").login.plist")
    }

    private static var hasAgent: Bool { FileManager.default.fileExists(atPath: agent.path(percentEncoded: false)) }
    /// macOS takes a moment to notice a new agent, so only a clear no counts.
    private static var isAgentTurnedOff: Bool { hasAgent && SMAppService.statusForLegacyPlist(at: agent) == .requiresApproval }

    static var isOn: Bool { SMAppService.mainApp.status == .enabled || (hasAgent && !isAgentTurnedOff) }

    static func set(_ on: Bool) throws {
        guard on else {
            try removeAgent()
            if SMAppService.mainApp.status != .notFound, SMAppService.mainApp.status != .notRegistered { try SMAppService.mainApp.unregister() }
            return
        }
        do {
            try SMAppService.mainApp.register()
            try removeAgent()
        } catch {
            if SMAppService.mainApp.status != .requiresApproval { try addAgent() }
        }
        // Turned off in System Settings, so only the user can turn it on again.
        if !isOn, SMAppService.mainApp.status == .requiresApproval || isAgentTurnedOff { SMAppService.openSystemSettingsLoginItems() }
    }

    private static func addAgent() throws {
        let content: [String: Any] = [
            "Label": agent.deletingPathExtension().lastPathComponent,
            "ProgramArguments": ["/usr/bin/open", "-g", Bundle.main.bundlePath],
            "AssociatedBundleIdentifiers": [Bundle.main.bundleIdentifier ?? ""],
            "LimitLoadToSessionType": "Aqua",
            "RunAtLoad": true,
        ]
        try FileManager.default.createDirectory(at: agent.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: content, format: .xml, options: 0).write(to: agent, options: .atomic)
    }

    private static func removeAgent() throws {
        if hasAgent { try FileManager.default.removeItem(at: agent) }
    }
}
