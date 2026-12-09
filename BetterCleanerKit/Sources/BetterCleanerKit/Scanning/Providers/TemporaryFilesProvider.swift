import Foundation

/// Items in the user's temp folder (`$TMPDIR`, under /var/folders) that nothing has touched recently.
/// A folder counts as untouched only if nothing inside it changed either.
public struct TemporaryFilesProvider: ScanProvider {
    public let categories: [CleanupCategory] = [.temporaryFiles]
    let category = CleanupCategory.temporaryFiles

    public init() {}

    public func scan(context: ScanContext) async throws -> [ScanItem] {
        var items: [ScanItem] = []

        for child in FileSystem.children(of: context.temporaryDirectory) {
            try Task.checkCancellation()
            if context.shouldSkip(child) { continue }
            guard let measurement = try FileSystem.measure(child),
                  !measurement.containsGitRepository,
                  let modified = measurement.latestModification
            else { continue }

            let age = context.now.timeIntervalSince(modified)
            guard age >= context.minimumTemporaryFileAge, measurement.bytes > 0 else { continue }

            let name = child.lastPathComponent
            let candidate = ScanCandidate(
                url: child, category: category,
                ownerBundleID: FileSystem.looksLikeBundleID(name) ? name : nil,
                ageDays: Int(age / 86_400)
            )
            items.append(context.makeItem(candidate, measurement: measurement))
        }
        return items
    }
}
