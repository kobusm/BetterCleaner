import Foundation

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
        let path = PathNormalizer.normalize(url.path)
        return normalized.contains { PathNormalizer.overlaps($0, path) }
    }
}
