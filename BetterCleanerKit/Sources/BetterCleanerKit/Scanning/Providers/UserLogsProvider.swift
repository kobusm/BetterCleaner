import Foundation

/// Each entry in `~/Library/Logs` becomes one item. Crash reports get their own wording.
public struct UserLogsProvider: ScanProvider {
    public let category = CleanupCategory.logs

    public init() {}

    public func scan(context: ScanContext) async throws -> [ScanItem] {
        let root = context.homeDirectory.appending(path: "Library/Logs", directoryHint: .isDirectory)
        var items: [ScanItem] = []

        for child in FileSystem.children(of: root) {
            try Task.checkCancellation()
            if context.neverTouch.isProtected(child) { continue }
            guard let measurement = try FileSystem.measure(child),
                  measurement.bytes > 0,
                  !measurement.containsGitRepository
            else { continue }

            let name = child.lastPathComponent
            let isCrashReports = name == "DiagnosticReports"
            items.append(ScanItem(
                url: child,
                displayName: isCrashReports ? "Crash Reports" : name,
                category: category,
                size: measurement.bytes,
                fileCount: measurement.fileCount,
                lastModified: measurement.latestModification,
                tier: .safe,
                reason: isCrashReports
                    ? "Crash and hang reports. Only needed if you're sending them to a developer."
                    : "Log files. Apps start new ones as needed."
            ))
        }
        return items
    }
}
