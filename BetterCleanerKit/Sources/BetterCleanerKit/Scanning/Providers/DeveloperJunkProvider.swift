import Foundation
import BetterCleanerShared

/// Developer tool data in fixed locations:
/// Xcode DerivedData, archives and device support; simulators whose OS is no longer installed;
/// package-manager download caches; and Docker's disk image (shown, never cleaned).
/// `node_modules` folders are found by `HomeFilesProvider`'s walk instead.
public struct DeveloperJunkProvider: ScanProvider {
    public let categories: [CleanupCategory] = [.developerJunk]

    static let xcodeBundleID = "com.apple.dt.Xcode"
    static let simulatorBundleID = "com.apple.iphonesimulator"
    static let dockerBundleID = "com.docker.docker"

    /// Download caches: path relative to home → display name. Each is offered whole.
    static let packageCaches: [(path: String, name: String)] = [
        ("Library/Caches/Homebrew", "Homebrew"),
        ("Library/Caches/pip", "pip"),
        ("Library/Caches/Yarn", "Yarn"),
        ("Library/Caches/CocoaPods", "CocoaPods"),
        ("Library/Caches/go-build", "Go build"),
        ("Library/Caches/org.swift.swiftpm", "Swift Package Manager"),
        (".npm/_cacache", "npm"),
        (".gradle/caches", "Gradle"),
    ]

    /// Folders in `~/Library/Caches` that this provider reports, so the Caches category skips them.
    public static let claimedCacheFolderNames: Set<String> = Set(
        packageCaches.compactMap { entry in
            entry.path.hasPrefix("Library/Caches/") ? String(entry.path.dropFirst("Library/Caches/".count)) : nil
        }
    )

    static let deviceSupportFolders = [
        "iOS DeviceSupport", "watchOS DeviceSupport", "tvOS DeviceSupport", "visionOS DeviceSupport",
    ]

    public init() {}

    public func scan(context: ScanContext) async throws -> [ScanItem] {
        var items: [ScanItem] = []
        let home = context.homeDirectory
        let xcode = home.appending(path: "Library/Developer/Xcode", directoryHint: .isDirectory)

        // DerivedData: one item per project ("MyApp-abcdefghijk" → "MyApp").
        for folder in FileSystem.children(of: xcode.appending(path: "DerivedData")) {
            try Task.checkCancellation()
            let name = folder.lastPathComponent
            let display = name == "ModuleCache.noindex" ? "Module cache" : Self.stripHashSuffix(name)
            try add(folder, tag: "derived-data", display: "\(display) (DerivedData)",
                    owner: Self.xcodeBundleID, context: context, into: &items)
        }

        // Archives: Archives/<date>/<name>.xcarchive
        for day in FileSystem.children(of: xcode.appending(path: "Archives")) {
            for archive in FileSystem.children(of: day) where archive.pathExtension == "xcarchive" {
                try Task.checkCancellation()
                try add(archive, tag: "xcode-archive",
                        display: archive.deletingPathExtension().lastPathComponent,
                        owner: Self.xcodeBundleID, context: context, into: &items)
            }
        }

        // Device support: one item per OS version.
        for folderName in Self.deviceSupportFolders {
            let platform = folderName.replacingOccurrences(of: " DeviceSupport", with: "")
            for version in FileSystem.children(of: xcode.appending(path: folderName)) {
                try Task.checkCancellation()
                let label = version.lastPathComponent
                try add(version, tag: "device-support",
                        display: label.hasPrefix(platform) ? label : "\(platform) \(label)",
                        owner: Self.xcodeBundleID, context: context, into: &items)
            }
        }

        // Simulators whose runtime is gone. Only folders under CoreSimulator/Devices are accepted.
        let devicesRoot = PathNormalizer.normalize(
            home.appending(path: "Library/Developer/CoreSimulator/Devices").path
        )
        if FileSystem.exists(URL(fileURLWithPath: devicesRoot)) {
            for device in context.simulators.devices() where !device.isAvailable {
                try Task.checkCancellation()
                let path = PathNormalizer.normalize(device.deviceDirectory.path)
                guard path.hasPrefix(devicesRoot + "/") else { continue }
                try add(device.deviceDirectory, tag: "unavailable-simulator",
                        display: "\(device.name) (\(device.runtime))",
                        owner: Self.simulatorBundleID, context: context, into: &items)
            }
        }

        // Package-manager caches.
        for cache in Self.packageCaches {
            try Task.checkCancellation()
            try add(home.appending(path: cache.path), tag: "package-cache", name: cache.name,
                    display: "\(cache.name) cache", owner: nil, context: context, into: &items)
        }

        // Docker's disk image: report only.
        let dockerImage = home.appending(path: "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw")
        try add(dockerImage, tag: "docker", display: "Docker disk image", owner: Self.dockerBundleID,
                reportOnly: true, context: context, into: &items)

        return items
    }

    private func add(
        _ url: URL, tag: String, name: String? = nil, display: String, owner: String?,
        reportOnly: Bool = false, context: ScanContext, into items: inout [ScanItem]
    ) throws {
        guard FileSystem.exists(url), !context.shouldSkip(url),
              let measurement = try FileSystem.measure(url),
              measurement.bytes > 0,
              !measurement.containsGitRepository
        else { return }
        let candidate = ScanCandidate(
            url: url, name: name, category: .developerJunk, ownerBundleID: owner,
            size: measurement.bytes, tags: [tag]
        )
        items.append(context.makeItem(candidate, displayName: display, measurement: measurement,
                                      isReportOnly: reportOnly))
    }

    /// "MyApp-bxkdmqowpgsrafhcxuzhrxjxhtbh" → "MyApp"
    static func stripHashSuffix(_ name: String) -> String {
        guard let dash = name.lastIndex(of: "-") else { return name }
        let suffix = name[name.index(after: dash)...]
        guard suffix.count >= 20, suffix.allSatisfy(\.isLetter) else { return name }
        return String(name[..<dash])
    }
}
