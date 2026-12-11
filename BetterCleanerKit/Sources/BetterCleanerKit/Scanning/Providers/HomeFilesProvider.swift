import Foundation

/// Walks the home folder once and finds:
/// - **installers**: `.dmg`, `.pkg`, `.mpkg`, `.xip`, and zips named like installers, plus
///   "Install macOS …" apps in /Applications;
/// - **large & old files**: at least the large-file size, or not opened for the old-file age
///   (and at least the old-file minimum size);
/// - **`node_modules`** of projects nobody has touched for a while (reported as developer junk);
/// - **duplicates**: regular files of at least the duplicate minimum size with identical content.
///   Files in a duplicate group are not also listed as installers or large files.
///
/// Skipped: `~/Library` and `~/Applications` (other categories cover them), hidden files and
/// folders, symlinks, protected and excluded paths, package contents (a package such as
/// `.app` counts as one file), and online-only files and folders (iCloud Drive's "Optimize Mac
/// Storage" and the like): they use no local space, and reading one would download it.
/// Inside a git repository only `node_modules` is looked at.
public struct HomeFilesProvider: ScanProvider {
    public let categories: [CleanupCategory] = [.installers, .largeOldFiles, .duplicates, .developerJunk]

    static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "xip"]
    static let installerZipWords = ["install", "setup"]
    static let skippedHomeFolders: Set<String> = ["library", "applications"]
    /// Folders never descended into while looking for files (regenerable or tool-managed).
    static let skippedFolderNames: Set<String> = ["node_modules", "deriveddata", "pods", ".build"]

    static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
        .contentModificationDateKey, .addedToDirectoryDateKey,
        .fileSizeKey, .creationDateKey, .mayShareFileContentKey,
    ]
    static let keySet = Set(keys)

    public init() {}

    public func scan(context: ScanContext) async throws -> [ScanItem] {
        var walker = Walker(context: context)
        let home = FileSystem.canonical(context.homeDirectory)
        try walker.walk(home, depth: 0, insideRepository: false)
        try walker.findMacOSInstallers()

        let groups = try DuplicateFinder.groups(in: walker.duplicateCandidates)
        let duplicates = groups.flatMap {
            Duplicates.items(for: $0, rules: context.rules, homeDirectory: context.homeDirectory)
        }
        // Files in a duplicate group are listed only under Duplicates, so the kept copy can't be
        // trashed from another category while its copies are being trashed as duplicates.
        let duplicateURLs = Set(duplicates.map(\.url))
        return walker.items.filter { !duplicateURLs.contains($0.url) } + duplicates
    }

    struct Walker {
        let context: ScanContext
        var items: [ScanItem] = []
        var duplicateCandidates: [DuplicateFile] = []
        var visited = 0

        init(context: ScanContext) { self.context = context }

        mutating func walk(_ directory: URL, depth: Int, insideRepository: Bool) throws {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: HomeFilesProvider.keys, options: [.skipsHiddenFiles]
            )) ?? []

            for child in children {
                visited += 1
                if visited % 1024 == 0 { try Task.checkCancellation() }

                guard let values = try? child.resourceValues(forKeys: HomeFilesProvider.keySet),
                      values.isSymbolicLink != true
                else { continue }
                let name = child.lastPathComponent
                let lowerName = name.lowercased()
                let path = child.path

                if depth == 0, HomeFilesProvider.skippedHomeFolders.contains(lowerName) { continue }

                let isDirectory = values.isDirectory == true
                let isPackage = values.isPackage == true

                if isDirectory, !isPackage {
                    // A folder whose listing is still in the cloud: listing it would download it.
                    if CloudFiles.isOnlineOnly(child) { continue }
                    if context.neverTouch.blocksDescending(canonicalPath: path)
                        || context.exclusions.blocksDescending(canonicalPath: path) { continue }
                    if lowerName == "node_modules" {
                        if canOffer(path) { try considerNodeModules(child) }
                        continue
                    }
                    if HomeFilesProvider.skippedFolderNames.contains(lowerName) { continue }
                    let isRepository = insideRepository
                        || FileSystem.exists(child.appending(path: ".git"))
                    try walk(child, depth: depth + 1, insideRepository: isRepository)
                    continue
                }

                // A file, or a package treated as one file. Nothing inside repositories.
                guard !insideRepository, canOffer(path) else { continue }
                if values.isRegularFile == true || isPackage {
                    try considerFile(child, name: name, values: values, isPackage: isPackage)
                }
            }
        }

        /// Full check for something that would become an item.
        func canOffer(_ canonicalPath: String) -> Bool {
            !context.neverTouch.isProtected(canonicalPath: canonicalPath)
                && !context.exclusions.isExcluded(canonicalPath: canonicalPath)
        }

        // MARK: Files

        mutating func considerFile(_ url: URL, name: String, values: URLResourceValues, isPackage: Bool) throws {
            let ext = url.pathExtension.lowercased()

            if !isPackage, values.isRegularFile == true,
               let logical = values.fileSize, Int64(logical) >= context.thresholds.duplicateMinimumBytes,
               !CloudFiles.isOnlineOnly(url) { // comparing contents would download it
                duplicateCandidates.append(DuplicateFile(
                    url: url,
                    logicalSize: Int64(logical),
                    allocatedSize: Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? logical),
                    created: values.creationDate,
                    modified: values.contentModificationDate,
                    mayShareContent: values.mayShareFileContent ?? false
                ))
            }

            if !isPackage, HomeFilesProvider.installerExtensions.contains(ext)
                || (ext == "zip" && HomeFilesProvider.isInstallerZip(name.lowercased())) {
                guard let measurement = try FileSystem.measure(url), measurement.bytes > 0 else { return }
                let candidate = ScanCandidate(url: url, category: .installers, size: measurement.bytes)
                items.append(context.makeItem(candidate, measurement: measurement))
                return
            }

            let thresholds = context.thresholds
            // Cheap size check before measuring packages or asking Spotlight.
            let quickSize = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            guard isPackage || quickSize >= min(thresholds.largeFileBytes, thresholds.oldFileMinimumBytes)
            else { return }

            guard let measurement = try FileSystem.measure(url) else { return }
            let size = measurement.bytes
            let lastUsed = context.lastUsedDates.lastUsedDate(of: url)
            // Newest of: opened, changed, or put in this folder (a fresh download of an old file isn't old).
            let reference = [lastUsed, values.contentModificationDate, values.addedToDirectoryDate, measurement.latestModification]
                .compactMap { $0 }.max()
            let age = reference.map { context.now.timeIntervalSince($0) } ?? 0

            let isLarge = size >= thresholds.largeFileBytes
            let isOld = size >= thresholds.oldFileMinimumBytes && age >= thresholds.oldFileAge
            guard isLarge || isOld else { return }

            var tags: Set<String> = []
            if isLarge { tags.insert("large") }
            if isOld { tags.insert("old") }
            let candidate = ScanCandidate(
                url: url, category: .largeOldFiles,
                ageDays: Int(age / 86_400), size: size, tags: tags
            )
            items.append(context.makeItem(candidate, measurement: measurement, date: reference))
        }

        // MARK: node_modules

        mutating func considerNodeModules(_ nodeModules: URL) throws {
            let project = nodeModules.deletingLastPathComponent()
            guard FileSystem.exists(project.appending(path: "package.json")) else { return }

            let activity = HomeFilesProvider.projectActivityDate(project)
            let age = activity.map { context.now.timeIntervalSince($0) } ?? .infinity
            guard age >= context.thresholds.nodeModulesAge else { return }

            guard let measurement = try FileSystem.measure(nodeModules),
                  measurement.bytes > 0,
                  !measurement.containsGitRepository
            else { return }

            let candidate = ScanCandidate(
                url: nodeModules, category: .developerJunk,
                ageDays: age.isFinite ? Int(age / 86_400) : nil,
                size: measurement.bytes, tags: ["node-modules"]
            )
            items.append(context.makeItem(
                candidate,
                displayName: "\(project.lastPathComponent) › node_modules",
                measurement: measurement,
                date: activity
            ))
        }

        // MARK: /Applications

        mutating func findMacOSInstallers() throws {
            for app in FileSystem.children(of: context.applicationsDirectory) {
                try Task.checkCancellation()
                let name = app.lastPathComponent
                guard name.hasPrefix("Install macOS"), app.pathExtension == "app",
                      !context.shouldSkip(app),
                      let measurement = try FileSystem.measure(app), measurement.bytes > 0
                else { continue }
                let candidate = ScanCandidate(
                    url: app, category: .installers,
                    ownerBundleID: Bundle(url: app)?.bundleIdentifier, size: measurement.bytes
                )
                items.append(context.makeItem(
                    candidate, displayName: app.deletingPathExtension().lastPathComponent,
                    measurement: measurement
                ))
            }
        }
    }

    static func isInstallerZip(_ lowerName: String) -> Bool {
        lowerName.hasSuffix(".app.zip") || installerZipWords.contains { lowerName.contains($0) }
    }

    /// Latest change in a project, ignoring `node_modules` and build output: the modification dates
    /// of its top two levels plus git's index and HEAD (updated on commit, checkout and pull).
    /// Editors that save by replacing files update the folder's date too.
    static func projectActivityDate(_ project: URL) -> Date? {
        let ignored: Set<String> = ["node_modules", ".git", "dist", "build", ".next", ".cache"]
        let fm = FileManager.default
        var dates: [Date] = []

        func modified(_ url: URL) -> Date? {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }

        for gitFile in [".git/index", ".git/HEAD"] {
            if let date = modified(project.appending(path: gitFile)) { dates.append(date) }
        }
        let topLevel = (try? fm.contentsOfDirectory(at: project, includingPropertiesForKeys: nil)) ?? []
        for entry in topLevel where !ignored.contains(entry.lastPathComponent) {
            if let date = modified(entry) { dates.append(date) }
            let second = (try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)) ?? []
            for inner in second where !ignored.contains(inner.lastPathComponent) {
                if let date = modified(inner) { dates.append(date) }
            }
        }
        return dates.max()
    }
}
