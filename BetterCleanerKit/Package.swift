// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "BetterCleanerKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BetterCleanerKit", targets: ["BetterCleanerKit"]),
        // Small library linked by the privileged helper: path safety and the XPC protocol only.
        .library(name: "BetterCleanerShared", targets: ["BetterCleanerShared"]),
    ],
    targets: [
        .target(name: "BetterCleanerShared"),
        .target(
            name: "BetterCleanerKit",
            dependencies: ["BetterCleanerShared"],
            resources: [.process("Rules/RiskRules.json")]
        ),
        .testTarget(
            name: "BetterCleanerKitTests",
            dependencies: ["BetterCleanerKit", "BetterCleanerShared"]
        ),
    ]
)
