import Foundation

/// Each folder in `~/Library/Caches` becomes one item. Tier and reason come from the rule table.
/// Package-manager caches (Homebrew, pip, …) are left to `DeveloperJunkProvider`.
public struct UserCachesProvider: ScanProvider {
    public let categories: [CleanupCategory] = [.caches]
    let category = CleanupCategory.caches

    public init() {}

    public func scan(context: ScanContext) async throws -> [ScanItem] {
        let root = context.homeDirectory.appending(path: "Library/Caches", directoryHint: .isDirectory)
        var items: [ScanItem] = []

        for child in FileSystem.children(of: root) {
            try Task.checkCancellation()
            let name = child.lastPathComponent
            if context.ignoredBundleIDs.contains(name)
                || DeveloperJunkProvider.claimedCacheFolderNames.contains(name)
                || context.shouldSkip(child) { continue }
            guard let measurement = try FileSystem.measure(child),
                  measurement.bytes > 0,
                  !measurement.containsGitRepository
            else { continue }

            let candidate = ScanCandidate(
                url: child, category: category,
                ownerBundleID: FileSystem.looksLikeBundleID(name) ? name : nil
            )
            items.append(context.makeItem(candidate, measurement: measurement))
        }
        return items
    }
}
