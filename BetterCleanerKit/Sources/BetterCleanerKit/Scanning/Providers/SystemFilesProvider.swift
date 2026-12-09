import Foundation

/// System-wide caches, logs and temporary files (`/Library/Caches`, `/Library/Logs`,
/// `/private/var/log`, `/private/var/tmp`). Most are owned by root, so these items usually
/// need the privileged helper; they are tagged "system" so the rule table can treat them apart.
public struct SystemFilesProvider: ScanProvider {
    public let categories: [CleanupCategory] = [.caches, .logs, .temporaryFiles]

    public static let systemTag = "system"
    /// Live logs in /private/var/log are left alone; only rotated ones (`.gz`, `.bz2`, `.0`, …)
    /// at least this big are offered.
    static let minimumRotatedLogBytes: Int64 = 100_000
    static let rotatedLogSuffixes = [".gz", ".bz2", ".xz", ".zip"]

    public init() {}

    public func scan(context: ScanContext) async throws -> [ScanItem] {
        var items: [ScanItem] = []
        let library = context.systemLibraryDirectory
        let tags: Set<String> = [Self.systemTag]

        // /Library/Caches and /Library/Logs: one item per entry.
        for (folder, category) in [("Caches", CleanupCategory.caches), ("Logs", .logs)] {
            let root = library.appending(path: folder, directoryHint: .isDirectory)
            for child in FileSystem.children(of: root) {
                try Task.checkCancellation()
                guard let item = try measuredItem(child, category: category, tags: tags, context: context)
                else { continue }
                items.append(item)
            }
        }

        // /private/var/log: rotated logs only. Live logs are still being written to.
        let varLog = context.systemVarDirectory.appending(path: "log", directoryHint: .isDirectory)
        for child in FileSystem.children(of: varLog) {
            try Task.checkCancellation()
            guard Self.isRotatedLog(child.lastPathComponent) else { continue }
            guard let item = try measuredItem(child, category: .logs, tags: tags, context: context,
                                              minimumBytes: Self.minimumRotatedLogBytes)
            else { continue }
            items.append(item)
        }

        // /private/var/tmp: anything not touched for a few days.
        let varTmp = context.systemVarDirectory.appending(path: "tmp", directoryHint: .isDirectory)
        for child in FileSystem.children(of: varTmp) {
            try Task.checkCancellation()
            guard let item = try measuredItem(child, category: .temporaryFiles, tags: tags, context: context,
                                              minimumAge: context.minimumTemporaryFileAge)
            else { continue }
            items.append(item)
        }
        return items
    }

    /// "system.log.0.gz", "wifi.log.1.bz2", "install.log.3" → true; "system.log" → false.
    static func isRotatedLog(_ name: String) -> Bool {
        let lower = name.lowercased()
        if rotatedLogSuffixes.contains(where: lower.hasSuffix) { return true }
        guard let last = lower.split(separator: ".").last, lower.contains(".") else { return false }
        return last.allSatisfy(\.isNumber)
    }

    private func measuredItem(
        _ url: URL, category: CleanupCategory, tags: Set<String>, context: ScanContext,
        minimumBytes: Int64 = 1, minimumAge: TimeInterval? = nil
    ) throws -> ScanItem? {
        if context.shouldSkip(url) || PrivilegedTrashPolicy.isRestricted(url.path) { return nil }
        guard let measurement = try FileSystem.measure(url),
              measurement.bytes >= minimumBytes,
              !measurement.containsGitRepository
        else { return nil }
        let age = measurement.latestModification.map { context.now.timeIntervalSince($0) }
        if let minimumAge {
            guard let age, age >= minimumAge else { return nil }
        }
        let name = url.lastPathComponent
        let candidate = ScanCandidate(
            url: url, category: category,
            ownerBundleID: FileSystem.looksLikeBundleID(name) && !name.contains(".log") ? name : nil,
            ageDays: age.map { max(0, Int($0 / 86_400)) },
            tags: tags
        )
        let display = name == "DiagnosticReports" ? "System Crash Reports" : name
        return context.makeItem(candidate, displayName: display, measurement: measurement)
    }
}
