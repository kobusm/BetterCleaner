import Foundation
import BetterCleanerShared

/// Files and folders the user told BetterCleaner to ignore forever.
/// An item is excluded if it is, is inside, or contains an excluded path
/// (trashing a folder would also trash the excluded thing inside it).
public struct ExclusionList: Sendable, Equatable {
    public let urls: [URL]
    private let normalized: [String]

    public static let empty = ExclusionList(urls: [])

    public init(urls: [URL]) {
        self.urls = urls
        self.normalized = urls.map { PathNormalizer.normalize($0.path) }
    }

    public var isEmpty: Bool { urls.isEmpty }

    public func isExcluded(_ url: URL) -> Bool {
        guard !normalized.isEmpty else { return false }
        return isExcluded(normalizedPath: PathNormalizer.normalize(url.path))
    }

    /// Fast check for an already absolute, symlink-free path (no `realpath` call).
    public func isExcluded(canonicalPath: String) -> Bool {
        guard !normalized.isEmpty else { return false }
        var path = canonicalPath.lowercased()
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return isExcluded(normalizedPath: path)
    }

    /// For walking: is this canonical folder (or a folder it's inside) excluded? A folder that only
    /// *contains* an excluded item may still be walked.
    public func blocksDescending(canonicalPath: String) -> Bool {
        guard !normalized.isEmpty else { return false }
        var path = canonicalPath.lowercased()
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return normalized.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    private func isExcluded(normalizedPath path: String) -> Bool {
        normalized.contains { PathNormalizer.overlaps($0, path) }
    }
}
