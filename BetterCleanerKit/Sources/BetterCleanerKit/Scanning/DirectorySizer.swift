import Foundation

public struct DirectoryMeasurement: Sendable, Equatable {
    public var bytes: Int64 = 0
    public var fileCount: Int = 0
    public var latestModification: Date?
    /// True if a `.git` folder was found anywhere inside. Such items are never offered.
    public var containsGitRepository = false

    public init() {}
}

/// Measures the on-disk size of a file or folder tree.
public enum DirectorySizer {
    static let keys: [URLResourceKey] = [
        .isDirectoryKey,
        .isRegularFileKey,
        .isSymbolicLinkKey,
        .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey,
        .fileSizeKey,
        .contentModificationDateKey,
    ]
    static let keySet = Set(keys)

    /// Walks `url` without following symbolic links. Unreadable children are skipped.
    /// Throws `CancellationError` if the current task is cancelled.
    public static func measure(_ url: URL) throws -> DirectoryMeasurement {
        var result = DirectoryMeasurement()
        let values = try url.resourceValues(forKeys: keySet)
        result.latestModification = values.contentModificationDate

        if values.isSymbolicLink == true {
            result.fileCount = 1
            return result
        }
        guard values.isDirectory == true else {
            add(values, to: &result)
            return result
        }
        if url.lastPathComponent == ".git" { result.containsGitRepository = true }

        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true } // keep going past unreadable folders
        ) else { return result }

        var visited = 0
        for case let child as URL in enumerator {
            visited += 1
            if visited % 2048 == 0, Task.isCancelled { throw CancellationError() }
            if child.lastPathComponent == ".git" { result.containsGitRepository = true }
            guard let childValues = try? child.resourceValues(forKeys: keySet) else { continue }
            if let date = childValues.contentModificationDate,
               date > (result.latestModification ?? .distantPast) {
                result.latestModification = date
            }
            if childValues.isRegularFile == true { add(childValues, to: &result) }
        }
        return result
    }

    private static func add(_ values: URLResourceValues, to result: inout DirectoryMeasurement) {
        result.fileCount += 1
        let size = values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0
        result.bytes += Int64(size)
    }
}
