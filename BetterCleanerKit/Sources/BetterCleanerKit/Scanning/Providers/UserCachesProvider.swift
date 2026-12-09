import Foundation

/// Each folder in `~/Library/Caches` becomes one item.
public struct UserCachesProvider: ScanProvider {
    public let category = CleanupCategory.caches

    /// Apple caches that are cleaned with more care: some services expect them and may need a restart.
    static let cautiousNames: Set<String> = ["CloudKit", "FamilyCircle", "GeoServices"]

    public init() {}

    public func scan(context: ScanContext) async throws -> [ScanItem] {
        let root = context.homeDirectory.appending(path: "Library/Caches", directoryHint: .isDirectory)
        var items: [ScanItem] = []

        for child in FileSystem.children(of: root) {
            try Task.checkCancellation()
            let name = child.lastPathComponent
            if context.ignoredBundleIDs.contains(name) || context.neverTouch.isProtected(child) { continue }
            guard let measurement = try FileSystem.measure(child),
                  measurement.bytes > 0,
                  !measurement.containsGitRepository
            else { continue }

            let isApple = name.hasPrefix("com.apple.") || Self.cautiousNames.contains(name)
            items.append(ScanItem(
                url: child,
                displayName: name,
                category: category,
                size: measurement.bytes,
                fileCount: measurement.fileCount,
                lastModified: measurement.latestModification,
                tier: isApple ? .review : .safe,
                reason: isApple
                    ? "macOS component cache. Rebuilt automatically, but a service may need a restart."
                    : "App cache. Rebuilt automatically when the app needs it.",
                ownerBundleID: FileSystem.looksLikeBundleID(name) ? name : nil
            ))
        }
        return items
    }
}
