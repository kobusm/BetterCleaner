import Foundation

/// Each entry in `~/Library/Logs` becomes one item. Tier and reason come from the rule table.
public struct UserLogsProvider: ScanProvider {
    public let categories: [CleanupCategory] = [.logs]
    let category = CleanupCategory.logs

    public init() {}

    public func scan(context: ScanContext) async throws -> [ScanItem] {
        let root = context.homeDirectory.appending(path: "Library/Logs", directoryHint: .isDirectory)
        var items: [ScanItem] = []

        for child in FileSystem.children(of: root) {
            try Task.checkCancellation()
            if context.shouldSkip(child) { continue }
            guard let measurement = try FileSystem.measure(child),
                  measurement.bytes > 0,
                  !measurement.containsGitRepository
            else { continue }

            let name = child.lastPathComponent
            let candidate = ScanCandidate(
                url: child, category: category,
                ownerBundleID: FileSystem.looksLikeBundleID(name) && !name.hasSuffix(".log") ? name : nil
            )
            items.append(context.makeItem(
                candidate,
                displayName: name == "DiagnosticReports" ? "Crash Reports" : name,
                measurement: measurement
            ))
        }
        return items
    }
}
