import Foundation
// Apps that import BetterCleanerKit also see NeverTouchList and the helper protocol.
@_exported import BetterCleanerShared

/// Limits the user can change in Settings › Scanning.
public struct ScanThresholds: Sendable, Equatable {
    /// Files at least this big are "large".
    public var largeFileBytes: Int64
    /// Files not opened for this long are "old"…
    public var oldFileAge: TimeInterval
    /// …but only if they're at least this big, so the list isn't thousands of tiny files.
    public var oldFileMinimumBytes: Int64
    /// `node_modules` is offered once its project hasn't changed for this long.
    public var nodeModulesAge: TimeInterval
    /// Smaller files are not checked for duplicates.
    public var duplicateMinimumBytes: Int64
    /// App leftovers changed more recently than this are left alone: something still uses them.
    public var leftoverMinimumAge: TimeInterval

    public init(
        largeFileBytes: Int64 = 500 * 1_000_000,
        oldFileAge: TimeInterval = 365 * 86_400,
        oldFileMinimumBytes: Int64 = 50 * 1_000_000,
        nodeModulesAge: TimeInterval = 90 * 86_400,
        duplicateMinimumBytes: Int64 = 1_000_000,
        leftoverMinimumAge: TimeInterval = 30 * 86_400
    ) {
        self.largeFileBytes = largeFileBytes
        self.oldFileAge = oldFileAge
        self.oldFileMinimumBytes = oldFileMinimumBytes
        self.nodeModulesAge = nodeModulesAge
        self.duplicateMinimumBytes = duplicateMinimumBytes
        self.leftoverMinimumAge = leftoverMinimumAge
    }

    public static let standard = ScanThresholds()
}

/// Everything a provider needs to know about the machine. Injected so tests can use a fake home folder.
public struct ScanContext: Sendable {
    public var homeDirectory: URL
    public var temporaryDirectory: URL
    /// Where "Install macOS …" apps are looked for.
    public var applicationsDirectory: URL
    /// Folders searched for installed apps (for app leftovers).
    public var appSearchDirectories: [URL]
    /// The system Library folder (`/Library`), for launch daemons and system caches and logs.
    public var systemLibraryDirectory: URL
    /// `/private/var`, for system logs and temporary files.
    public var systemVarDirectory: URL
    /// Asks Launch Services whether an app is installed anywhere else.
    public var appLocator: any AppLocating
    public var now: Date
    public var neverTouch: NeverTouchList
    public var exclusions: ExclusionList
    public var rules: RuleEngine
    public var thresholds: ScanThresholds
    public var lastUsedDates: any LastUsedDateReading
    public var simulators: any SimulatorListing
    /// Bundle IDs whose files are never offered (BetterCleaner itself).
    public var ignoredBundleIDs: Set<String>
    /// Temp items modified more recently than this are left alone.
    public var minimumTemporaryFileAge: TimeInterval

    public init(
        homeDirectory: URL,
        temporaryDirectory: URL,
        applicationsDirectory: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
        now: Date = Date(),
        neverTouch: NeverTouchList? = nil,
        exclusions: ExclusionList = .empty,
        rules: RuleEngine = .bundled,
        thresholds: ScanThresholds = .standard,
        lastUsedDates: any LastUsedDateReading = SpotlightLastUsedDates(),
        simulators: any SimulatorListing = SimctlSimulatorListing(),
        appSearchDirectories: [URL]? = nil,
        systemLibraryDirectory: URL = URL(fileURLWithPath: "/Library", isDirectory: true),
        systemVarDirectory: URL = URL(fileURLWithPath: "/private/var", isDirectory: true),
        appLocator: any AppLocating = LaunchServicesAppLocator(),
        ignoredBundleIDs: Set<String> = [],
        minimumTemporaryFileAge: TimeInterval = 3 * 24 * 60 * 60
    ) {
        self.homeDirectory = homeDirectory
        self.temporaryDirectory = temporaryDirectory
        self.applicationsDirectory = applicationsDirectory
        self.appSearchDirectories = appSearchDirectories ?? [
            applicationsDirectory,
            homeDirectory.appending(path: "Applications", directoryHint: .isDirectory),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
        ]
        self.systemLibraryDirectory = systemLibraryDirectory
        self.systemVarDirectory = systemVarDirectory
        self.appLocator = appLocator
        self.now = now
        self.neverTouch = neverTouch
            ?? NeverTouchList(homeDirectory: homeDirectory, temporaryDirectory: temporaryDirectory)
        self.exclusions = exclusions
        self.rules = rules
        self.thresholds = thresholds
        self.lastUsedDates = lastUsedDates
        self.simulators = simulators
        self.ignoredBundleIDs = ignoredBundleIDs
        self.minimumTemporaryFileAge = minimumTemporaryFileAge
    }

    /// The real machine, for the logged-in user.
    public static func live(
        ignoring bundleIDs: Set<String> = [],
        exclusions: ExclusionList = .empty,
        thresholds: ScanThresholds = .standard
    ) -> ScanContext {
        ScanContext(
            homeDirectory: FileManager.default.homeDirectoryForCurrentUser,
            temporaryDirectory: FileManager.default.temporaryDirectory,
            exclusions: exclusions,
            thresholds: thresholds,
            ignoredBundleIDs: bundleIDs
        )
    }

    /// Protected or excluded by the user: never measured, never offered.
    public func shouldSkip(_ url: URL) -> Bool {
        neverTouch.isProtected(url) || exclusions.isExcluded(url)
    }

    /// Classifies a candidate with the rule table and builds the item.
    /// - Parameter date: overrides the measured modification date (e.g. Spotlight's last-opened date).
    public func makeItem(
        _ candidate: ScanCandidate,
        displayName: String? = nil,
        measurement: DirectoryMeasurement,
        date: Date? = nil,
        isReportOnly: Bool = false
    ) -> ScanItem {
        let classification = rules.classify(candidate, homeDirectory: homeDirectory)
        return ScanItem(
            url: candidate.url,
            displayName: displayName ?? candidate.name,
            category: candidate.category,
            size: measurement.bytes,
            fileCount: measurement.fileCount,
            lastModified: date ?? measurement.latestModification,
            tier: classification.tier,
            reason: classification.reason,
            ownerBundleID: candidate.ownerBundleID,
            isReportOnly: isReportOnly,
            tags: candidate.tags,
            needsAdmin: !FileSystem.canCurrentUserMove(candidate.url)
        )
    }
}

/// Finds items for one or more categories. Add a category by adding a provider
/// (or teaching an existing one, if it already walks the right folders).
public protocol ScanProvider: Sendable {
    /// Every category this provider can return items for.
    var categories: [CleanupCategory] { get }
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

    static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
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

    /// Whether this user could move `url` to the Trash without admin rights.
    /// Mirrors the kernel's rename checks: write access to the parent folder, the sticky-bit
    /// owner rule (as in /private/var/tmp), and write access to a folder being moved.
    static func canCurrentUserMove(_ url: URL) -> Bool {
        let path = url.path
        let parent = url.deletingLastPathComponent().path
        var item = stat()
        var folder = stat()
        guard lstat(path, &item) == 0, stat(parent, &folder) == 0 else { return true } // gone: let cleaning report it
        let uid = getuid()
        if uid == 0 { return true }
        guard access(parent, W_OK) == 0 else { return false }
        if folder.st_mode & S_ISVTX != 0, folder.st_uid != uid, item.st_uid != uid { return false }
        if (item.st_mode & S_IFMT) == S_IFDIR, access(path, W_OK) != 0 { return false }
        return true
    }

    /// Resolves symlinks (e.g. /var → /private/var) so walked paths are canonical.
    static func canonical(_ url: URL) -> URL {
        guard let resolved = realpath(url.path, nil) else { return url.standardizedFileURL }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }
}
