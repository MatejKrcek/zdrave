// swift-tools-version: 6.0
import PackageDescription

/// Pure scoring engine: Foundation only. No UI, no SwiftData, no HealthKit.
/// Every engine is a pure function over value types so it can be unit-tested with JSON fixtures on the Mac.
let package = Package(
    name: "ZdraveScoring",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ZdraveScoring", targets: ["ZdraveScoring"]),
    ],
    targets: [
        .target(
            name: "ZdraveScoring",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "ZdraveScoringTests",
            dependencies: ["ZdraveScoring"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
