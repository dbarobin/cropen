// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CropenKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [.library(name: "CropenKit", targets: ["CropenCore", "CropenCapture", "CropenRender", "CropenVision", "CropenRecording"])],
    targets: [
        // Documents, preferences and rules. No drawing and no system calls.
        .target(name: "CropenCore"),
        .target(name: "CropenCapture", dependencies: ["CropenCore"]),
        .target(name: "CropenRender", dependencies: ["CropenCore"]),
        .target(name: "CropenRecording", dependencies: ["CropenCore", "CropenCapture"]),
        .target(name: "CropenVision", dependencies: ["CropenCore"]),
        .testTarget(name: "CropenKitTests", dependencies: ["CropenCore", "CropenCapture", "CropenRender", "CropenVision", "CropenRecording"]),
    ],
    swiftLanguageModes: [.v6]
)
