import AppKit
import CropenCore
import Observation

/// Gets text recognition ready in the background after an install or an update.
@MainActor @Observable
final class Recognition {
    private(set) var isPreparing = false
    @ObservationIgnored private let preferences: Preferences

    init(preferences: Preferences) { self.preferences = preferences }

    /// The models are compiled for one build of the app on one version of macOS.
    private static var currentBuild: String {
        let changed = (try? Bundle.main.executableURL?.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        return "\(UpdateChecker.version) (\(UpdateChecker.build)) \(Int(changed)) \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }

    func prepareSoon() {
        guard !isPreparing, preferences.preparedBuild != Self.currentBuild, let executable = Bundle.main.executableURL else { return }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--prepare-recognition"]
        process.qualityOfService = .utility
        process.terminationHandler = { [weak self] process in
            let succeeded = process.terminationStatus == 0
            Task { @MainActor in
                guard let self else { return }
                self.isPreparing = false
                if succeeded { self.preferences.preparedBuild = Self.currentBuild }
            }
        }
        isPreparing = (try? process.run()) != nil
    }
}
