import Foundation

/// Everything a provider needs to know about the machine. Injected so tests can use a fake home folder.
public struct ScanContext: Sendable {
    public var homeDirectory: URL
    public var temporaryDirectory: URL
    public var now: Date
    public var neverTouch: NeverTouchList
    public var exclusions: ExclusionList
    public var rules: RuleEngine
    /// Bundle IDs whose files are never offered (BetterCleaner itself).
    public var ignoredBundleIDs: Set<String>
    /// Temp items modified more recently than this are left alone.
    public var minimumTemporaryFileAge: TimeInterval

    public init(
        homeDirectory: URL,
        temporaryDirectory: URL,
        now: Date = Date(),
        neverTouch: NeverTouchList? = nil,
        exclusions: ExclusionList = .empty,
        rules: RuleEngine = .bundled,
        ignoredBundleIDs: Set<String> = [],
        minimumTemporaryFileAge: TimeInterval = 3 * 24 * 60 * 60
    ) {
        self.homeDirectory = homeDirectory
        self.temporaryDirectory = temporaryDirectory
        self.now = now
        self.neverTouch = neverTouch
            ?? NeverTouchList(homeDirectory: homeDirectory, temporaryDirectory: temporaryDirectory)
        self.exclusions = exclusions
        self.rules = rules
        self.ignoredBundleIDs = ignoredBundleIDs
        self.minimumTemporaryFileAge = minimumTemporaryFileAge
    }

    /// The real machine, for the logged-in user.
    public static func live(ignoring bundleIDs: Set<String> = [], exclusions: ExclusionList = .empty) -> ScanContext {
        ScanContext(
            homeDirectory: FileManager.default.homeDirectoryForCurrentUser,
            temporaryDirectory: FileManager.default.temporaryDirectory,
            exclusions: exclusions,
            ignoredBundleIDs: bundleIDs
        )
    }

    /// Protected or excluded by the user: never measured, never offered.
    public func shouldSkip(_ url: URL) -> Bool {
        neverTouch.isProtected(url) || exclusions.isExcluded(url)
    }

    /// Classifies a candidate with the rule table and builds the item.
    public func makeItem(
        _ candidate: ScanCandidate, displayName: String? = nil, measurement: DirectoryMeasurement
    ) -> ScanItem {
        let classification = rules.classify(candidate, homeDirectory: homeDirectory)
        return ScanItem(
            url: candidate.url,
            displayName: displayName ?? candidate.name,
            category: candidate.category,
            size: measurement.bytes,
            fileCount: measurement.fileCount,
            lastModified: measurement.latestModification,
            tier: classification.tier,
            reason: classification.reason,
            ownerBundleID: candidate.ownerBundleID
        )
    }
}

/// Finds items for one category. Add a category by adding a provider.
public protocol ScanProvider: Sendable {
    var category: CleanupCategory { get }
    func scan(context: ScanContext) async throws -> [ScanItem]
}

/// Small file-system helpers shared by providers.
enum FileSystem {
    static let ignoredNames: Set<String> = [".DS_Store", ".localized"]

    static func children(of url: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: nil, options: []
        )) ?? []
        return urls.filter { !ignoredNames.contains($0.lastPathComponent) }
    }

    /// Measures `url`; returns nil if it can't be read. Cancellation still propagates.
    static func measure(_ url: URL) throws -> DirectoryMeasurement? {
        do {
            return try DirectorySizer.measure(url)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
    }

    /// "com.example.App" → true, "Homebrew" → false.
    static func looksLikeBundleID(_ name: String) -> Bool {
        let parts = name.split(separator: ".")
        return parts.count >= 2 && !name.contains(" ") && name.first?.isLetter == true
    }
}
