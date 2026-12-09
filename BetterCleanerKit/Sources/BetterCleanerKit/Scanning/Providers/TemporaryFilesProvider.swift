import Foundation

/// Items in the user's temp folder (`$TMPDIR`, under /var/folders) that nothing has touched recently.
/// A folder counts as untouched only if nothing inside it changed either.
public struct TemporaryFilesProvider: ScanProvider {
    public let category = CleanupCategory.temporaryFiles

    public init() {}

    public func scan(context: ScanContext) async throws -> [ScanItem] {
        let root = context.temporaryDirectory
        var items: [ScanItem] = []

        for child in FileSystem.children(of: root) {
            try Task.checkCancellation()
            if context.neverTouch.isProtected(child) { continue }
            guard let measurement = try FileSystem.measure(child),
                  !measurement.containsGitRepository,
                  let modified = measurement.latestModification
            else { continue }

            let age = context.now.timeIntervalSince(modified)
            guard age >= context.minimumTemporaryFileAge, measurement.bytes > 0 else { continue }

            let name = child.lastPathComponent
            let days = Int(age / 86_400)
            let isApple = name.hasPrefix("com.apple.")
            items.append(ScanItem(
                url: child,
                displayName: name,
                category: category,
                size: measurement.bytes,
                fileCount: measurement.fileCount,
                lastModified: modified,
                tier: isApple ? .review : .safe,
                reason: "Temporary item, untouched for \(days) days.",
                ownerBundleID: FileSystem.looksLikeBundleID(name) ? name : nil
            ))
        }
        return items
    }
}
