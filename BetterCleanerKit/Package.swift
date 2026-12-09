// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "BetterCleanerKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BetterCleanerKit", targets: ["BetterCleanerKit"]),
    ],
    targets: [
        .target(
            name: "BetterCleanerKit",
            resources: [.process("Rules/RiskRules.json")]
        ),
        .testTarget(name: "BetterCleanerKitTests", dependencies: ["BetterCleanerKit"]),
    ]
)
