// swift-tools-version: 6.0
import PackageDescription

/// App-side shared code: SwiftData models + the App Group ModelContainer, settings, design system.
/// Linked by both the app and the widget extension. Depends on ZdraveScoring for shared value types
/// (CivilDay, ScoreResult) so stored breakdowns decode identically everywhere.
let package = Package(
    name: "ZdraveCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ZdraveCore", targets: ["ZdraveCore"]),
    ],
    dependencies: [
        .package(path: "../ZdraveScoring"),
    ],
    targets: [
        .target(name: "ZdraveCore", dependencies: ["ZdraveScoring"]),
        .testTarget(name: "ZdraveCoreTests", dependencies: ["ZdraveCore"]),
    ]
)
