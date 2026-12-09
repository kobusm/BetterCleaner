import Foundation

/// A group of findings shown together in the sidebar.
/// (Not called `Category`: that name clashes with `ObjectiveC.Category`.)
public enum CleanupCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case caches
    case logs
    case temporaryFiles

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .caches: "Caches"
        case .logs: "Logs & Crash Reports"
        case .temporaryFiles: "Temporary Files"
        }
    }

    /// SF Symbol name.
    public var systemImage: String {
        switch self {
        case .caches: "archivebox"
        case .logs: "doc.text.magnifyingglass"
        case .temporaryFiles: "clock.badge.xmark"
        }
    }
}

/// How sure we are that removing an item is harmless.
public enum RiskTier: Int, CaseIterable, Codable, Sendable, Comparable {
    /// Regenerated automatically (caches, logs, build products).
    case safe = 0
    /// Probably unneeded, but the user should look first.
    case review = 1
    /// Uncertain ownership or user documents.
    case risky = 2

    public static func < (lhs: RiskTier, rhs: RiskTier) -> Bool { lhs.rawValue < rhs.rawValue }

    public var title: String {
        switch self {
        case .safe: "Safe"
        case .review: "Review"
        case .risky: "Risky"
        }
    }
}

/// One thing the user can choose to move to the Trash (a file or a whole folder).
public struct ScanItem: Identifiable, Hashable, Sendable {
    public var id: URL { url }

    public let url: URL
    public let displayName: String
    public let category: CleanupCategory
    /// Bytes on disk (allocated size), summed over every file inside.
    public let size: Int64
    public let fileCount: Int
    /// Most recent modification date of the item or anything inside it.
    public let lastModified: Date?
    public let tier: RiskTier
    /// One line shown to the user explaining why this item is offered.
    public let reason: String
    /// Bundle identifier of the app that owns this item, when known.
    public let ownerBundleID: String?

    public init(
        url: URL,
        displayName: String,
        category: CleanupCategory,
        size: Int64,
        fileCount: Int,
        lastModified: Date?,
        tier: RiskTier,
        reason: String,
        ownerBundleID: String? = nil
    ) {
        self.url = url
        self.displayName = displayName
        self.category = category
        self.size = size
        self.fileCount = fileCount
        self.lastModified = lastModified
        self.tier = tier
        self.reason = reason
        self.ownerBundleID = ownerBundleID
    }
}
