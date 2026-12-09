import Foundation

/// A folder where apps leave files named after their bundle ID (or, in a few places, their name).
struct LeftoverLocation: Sendable {
    enum Root: Sendable { case home, systemLibrary }

    let root: Root
    let path: String
    /// Shown to the user ("Preferences").
    let title: String
    /// Folders here may be named after the app ("Slack") rather than its bundle ID.
    let allowsNames: Bool
    /// Often shared between a developer's apps (group containers, updater agents such as
    /// com.google.keystone): any installed app from the same vendor counts as the owner.
    let vendorShared: Bool
    /// Part of the scan for leftovers; otherwise only used by the Uninstaller
    /// (Caches and Logs already have their own categories).
    let inLeftoverScan: Bool

    func url(in context: ScanContext) -> URL {
        let base = root == .home ? context.homeDirectory : context.systemLibraryDirectory
        return base.appending(path: path, directoryHint: .isDirectory)
    }

    var isSystemWide: Bool { root == .systemLibrary }

    static let all: [LeftoverLocation] = [
        .init(root: .home, path: "Library/Application Support", title: "Application Support",
              allowsNames: true, vendorShared: false, inLeftoverScan: true),
        .init(root: .home, path: "Library/Preferences", title: "Preferences",
              allowsNames: false, vendorShared: false, inLeftoverScan: true),
        .init(root: .home, path: "Library/Preferences/ByHost", title: "Preferences",
              allowsNames: false, vendorShared: false, inLeftoverScan: true),
        .init(root: .home, path: "Library/Containers", title: "Container",
              allowsNames: false, vendorShared: false, inLeftoverScan: true),
        .init(root: .home, path: "Library/Group Containers", title: "Shared container",
              allowsNames: false, vendorShared: true, inLeftoverScan: true),
        .init(root: .home, path: "Library/Application Scripts", title: "Application scripts",
              allowsNames: false, vendorShared: false, inLeftoverScan: true),
        .init(root: .home, path: "Library/Saved Application State", title: "Saved window state",
              allowsNames: false, vendorShared: false, inLeftoverScan: true),
        .init(root: .home, path: "Library/HTTPStorages", title: "Web storage",
              allowsNames: false, vendorShared: false, inLeftoverScan: true),
        .init(root: .home, path: "Library/WebKit", title: "Web data",
              allowsNames: false, vendorShared: false, inLeftoverScan: true),
        .init(root: .home, path: "Library/Cookies", title: "Cookies",
              allowsNames: false, vendorShared: false, inLeftoverScan: true),
        .init(root: .home, path: "Library/LaunchAgents", title: "Login agent",
              allowsNames: false, vendorShared: true, inLeftoverScan: true),
        .init(root: .systemLibrary, path: "LaunchDaemons", title: "Launch daemon",
              allowsNames: false, vendorShared: true, inLeftoverScan: true),
        .init(root: .systemLibrary, path: "LaunchAgents", title: "Login agent (all users)",
              allowsNames: false, vendorShared: true, inLeftoverScan: true),
        .init(root: .home, path: "Library/Caches", title: "Cache",
              allowsNames: true, vendorShared: false, inLeftoverScan: false),
        .init(root: .home, path: "Library/Logs", title: "Logs",
              allowsNames: true, vendorShared: false, inLeftoverScan: false),
    ]
}

/// Files left behind by apps that are no longer installed.
///
/// A file counts as a leftover only if:
/// - its name is a bundle ID that no installed app (or Launch Services, or macOS) owns, or
///   — in Application Support only — a name that matches no installed app (always Risky);
/// - nothing has changed it for `leftoverMinimumAge` (if something writes to it, its owner is around).
public struct AppLeftoversProvider: ScanProvider {
    public let categories: [CleanupCategory] = [.appLeftovers]

    public init() {}

    public func scan(context: ScanContext) async throws -> [ScanItem] {
        let inventory = AppInventory.scan(context.appSearchDirectories, locator: context.appLocator)
        let ignored = Set(context.ignoredBundleIDs.map { $0.lowercased() })
        var items: [ScanItem] = []

        for location in LeftoverLocation.all where location.inLeftoverScan {
            for child in FileSystem.children(of: location.url(in: context)) {
                try Task.checkCancellation()
                let name = child.lastPathComponent
                if child.lastPathComponent == "ByHost" { continue } // scanned as its own location

                var tags: Set<String> = location.isSystemWide ? ["system"] : []
                let id = AppInventory.bundleID(fromLeftoverName: name)
                if let id {
                    if ignored.contains(id.lowercased()) { continue }
                    if inventory.ownsBundleID(id, vendorCounts: location.vendorShared) { continue }
                } else if location.allowsNames {
                    if inventory.ownsName(name) { continue }
                    tags.insert("name-only")
                } else {
                    continue
                }

                if context.shouldSkip(child) { continue }
                guard let measurement = try FileSystem.measure(child),
                      measurement.bytes > 0,
                      !measurement.containsGitRepository
                else { continue }
                if let modified = measurement.latestModification,
                   context.now.timeIntervalSince(modified) < context.thresholds.leftoverMinimumAge {
                    continue
                }

                let candidate = ScanCandidate(
                    url: child, category: .appLeftovers, ownerBundleID: id,
                    size: measurement.bytes, tags: tags,
                    placeholders: ["location": location.title, "app": id ?? name]
                )
                items.append(context.makeItem(
                    candidate, displayName: "\(id ?? name) — \(location.title)", measurement: measurement
                ))
            }
        }
        return items
    }
}

/// Builds the list of what removing one app would remove: the app and its related files.
public enum AppUninstaller {
    public enum PlanError: LocalizedError, Equatable {
        case appleApp
        case bettercleaner
        case protectedLocation

        public var errorDescription: String? {
            switch self {
            case .appleApp: "Apps that come with macOS can't be removed."
            case .bettercleaner: "BetterCleaner can't remove itself. Drag it to the Trash instead."
            case .protectedLocation: "This app is in a protected location."
            }
        }
    }

    /// Related files: names that are the app's bundle ID or start with it (helpers, groups,
    /// team-prefixed containers), plus folders named exactly like the app (Risky).
    /// Containers shared with the developer's other apps are not included.
    public static func plan(for app: InstalledApp, context: ScanContext) throws -> [ScanItem] {
        guard !app.isApple else { throw PlanError.appleApp }
        let appID = app.bundleID?.lowercased()
        if let appID, context.ignoredBundleIDs.contains(where: { $0.lowercased() == appID }) {
            throw PlanError.bettercleaner
        }
        guard !context.neverTouch.isProtected(app.url) else { throw PlanError.protectedLocation }

        var items: [ScanItem] = []
        let placeholders = ["app": app.name]

        if let measurement = try FileSystem.measure(app.url) {
            let candidate = ScanCandidate(url: app.url, category: .uninstaller, ownerBundleID: app.bundleID,
                                          size: measurement.bytes, tags: ["app-bundle"],
                                          placeholders: placeholders.merging(["location": "App"]) { $1 })
            items.append(context.makeItem(candidate, displayName: app.url.lastPathComponent,
                                          measurement: measurement))
        }

        let appName = AppInventory.normalizeName(app.name)
        for location in LeftoverLocation.all {
            for child in FileSystem.children(of: location.url(in: context)) {
                try Task.checkCancellation()
                let name = child.lastPathComponent
                var tags: Set<String> = location.isSystemWide ? ["system"] : []

                if let appID, let id = AppInventory.bundleID(fromLeftoverName: name)?.lowercased(),
                   id == appID || id.hasPrefix(appID + ".") {
                    // matched by bundle ID
                } else if location.allowsNames, appName.count >= 3,
                          AppInventory.normalizeName(name) == appName {
                    tags.insert("name-only")
                } else {
                    continue
                }

                guard !context.shouldSkip(child),
                      let measurement = try FileSystem.measure(child),
                      !measurement.containsGitRepository
                else { continue }
                let candidate = ScanCandidate(
                    url: child, category: .uninstaller, ownerBundleID: app.bundleID,
                    size: measurement.bytes, tags: tags,
                    placeholders: placeholders.merging(["location": location.title]) { $1 }
                )
                items.append(context.makeItem(
                    candidate, displayName: "\(name) — \(location.title)", measurement: measurement
                ))
            }
        }
        return items
    }
}
