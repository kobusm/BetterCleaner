import Foundation

/// A group of findings shown together in the sidebar.
/// (Not called `Category`: that name clashes with `ObjectiveC.Category`.)
public enum CleanupCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case caches
    case logs
    case temporaryFiles
    case installers
    case largeOldFiles
    case duplicates
    case appLeftovers
    case developerJunk
    /// Not a scan category: files removed with the Uninstaller.
    case uninstaller

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .caches: "Caches"
        case .logs: "Logs & Crash Reports"
        case .temporaryFiles: "Temporary Files"
        case .installers: "Installers & DMGs"
        case .largeOldFiles: "Large & Old Files"
        case .duplicates: "Duplicates"
        case .appLeftovers: "App Leftovers"
        case .uninstaller: "Uninstaller"
        case .developerJunk: "Developer Junk"
        }
    }

    /// SF Symbol name.
    public var systemImage: String {
        switch self {
        case .caches: "archivebox"
        case .logs: "doc.text.magnifyingglass"
        case .temporaryFiles: "clock.badge.xmark"
        case .installers: "shippingbox"
        case .largeOldFiles: "doc.badge.clock"
        case .duplicates: "doc.on.doc"
        case .appLeftovers: "app.dashed"
        case .uninstaller: "trash.square"
        case .developerJunk: "hammer"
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
    /// Most recent modification date of the item or anything inside it
    /// (for large & old files: when it was last opened, if Spotlight knows).
    public let lastModified: Date?
    public let tier: RiskTier
    /// One line shown to the user explaining why this item is offered.
    public let reason: String
    /// Bundle identifier of the app that owns this item, when known.
    public let ownerBundleID: String?
    /// Shown for information only: can't be selected or cleaned (e.g. Docker's disk image,
    /// or the copy of a duplicate that is kept).
    public let isReportOnly: Bool
    /// Labels the provider attached ("old", "duplicate", …); the rule table matches on them.
    public let tags: Set<String>
    /// Content hash shared by every copy in a duplicate group.
    public let duplicateGroup: String?
    /// For a duplicate copy: the copy that is kept. Cleaning checks it still exists first.
    public let duplicateOf: URL?
    /// The current user can't move this item; it needs the privileged helper.
    public let needsAdmin: Bool

    public init(
        url: URL,
        displayName: String,
        category: CleanupCategory,
        size: Int64,
        fileCount: Int,
        lastModified: Date?,
        tier: RiskTier,
        reason: String,
        ownerBundleID: String? = nil,
        isReportOnly: Bool = false,
        tags: Set<String> = [],
        duplicateGroup: String? = nil,
        duplicateOf: URL? = nil,
        needsAdmin: Bool = false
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
        self.isReportOnly = isReportOnly
        self.tags = tags
        self.duplicateGroup = duplicateGroup
        self.duplicateOf = duplicateOf
        self.needsAdmin = needsAdmin
    }

    /// True for the locked, kept copy of a duplicate group.
    public var isKeptDuplicate: Bool { duplicateGroup != nil && duplicateOf == nil }
}

extension ScanItem {
    /// The name to show in lists. A folder named after its app's bundle ID ("com.apple.Safari")
    /// reads better as the app's name ("Safari"); any other name the provider chose
    /// ("iOS 18.2 (22C152)", "MyApp (DerivedData)") is kept, even when the item has an owner app.
    public func title(appName: String?) -> String {
        guard let appName, let bundleID = ownerBundleID,
              displayName.caseInsensitiveCompare(bundleID) == .orderedSame
        else { return displayName }
        return appName
    }
}
