import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// An app found on disk.
public struct InstalledApp: Sendable, Hashable, Identifiable {
    public var id: URL { url }
    public let url: URL
    public let bundleID: String?
    /// Display name ("Google Chrome").
    public let name: String
    public let version: String?

    /// Apple's own apps are never offered for uninstalling.
    public var isApple: Bool {
        bundleID?.lowercased().hasPrefix("com.apple.") == true || url.path.hasPrefix("/System/")
    }

    public init(url: URL, bundleID: String?, name: String, version: String? = nil) {
        self.url = url
        self.bundleID = bundleID
        self.name = name
        self.version = version
    }

    /// Reads `Info.plist`. Returns nil if `url` isn't an app bundle.
    public init?(bundleAt url: URL) {
        guard url.pathExtension == "app" else { return nil }
        let plistURL = url.appending(path: "Contents/Info.plist")
        let info = (try? Data(contentsOf: plistURL))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        let fileName = url.deletingPathExtension().lastPathComponent
        let name = (info?["CFBundleDisplayName"] as? String) ?? (info?["CFBundleName"] as? String) ?? fileName
        self.init(
            url: url,
            bundleID: info?["CFBundleIdentifier"] as? String,
            name: name.isEmpty ? fileName : name,
            version: info?["CFBundleShortVersionString"] as? String
        )
    }
}

/// Asks the system whether an app with a bundle ID is installed anywhere (other volumes, Setapp, …).
public protocol AppLocating: Sendable {
    func isInstalled(bundleID: String) -> Bool
}

public struct LaunchServicesAppLocator: AppLocating {
    public init() {}

    public func isInstalled(bundleID: String) -> Bool {
        #if canImport(AppKit)
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
        #else
        return false
        #endif
    }
}

/// Fixed answers, for tests.
public struct FixedAppLocator: AppLocating {
    let installed: Set<String>
    public init(_ installed: Set<String> = []) { self.installed = Set(installed.map { $0.lowercased() }) }
    public func isInstalled(bundleID: String) -> Bool { installed.contains(bundleID.lowercased()) }
}

/// Everything known about installed apps, and the rules for deciding whether a leftover
/// file still has an owner. When in doubt, the answer is "owned" (not offered).
public struct AppInventory: Sendable {
    public let apps: [InstalledApp]
    let bundleIDs: Set<String>          // lowercased
    let normalizedNames: Set<String>    // "googlechrome"
    let nameTokens: Set<String>         // "google", "chrome", plus bundle-ID parts
    let vendors: Set<String>            // "com.google"
    let locator: any AppLocating

    public init(apps: [InstalledApp], locator: any AppLocating = FixedAppLocator()) {
        self.apps = apps
        self.locator = locator
        bundleIDs = Set(apps.compactMap { $0.bundleID?.lowercased() })
        normalizedNames = Set(apps.flatMap {
            [Self.normalizeName($0.name), Self.normalizeName($0.url.deletingPathExtension().lastPathComponent)]
        })
        var tokens = Set<String>()
        var vendors = Set<String>()
        for app in apps {
            for word in app.name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            where word.count >= 4 {
                tokens.insert(String(word))
            }
            if let id = app.bundleID?.lowercased() {
                let parts = id.split(separator: ".").map(String.init)
                for part in parts.dropFirst() where part.count >= 4 { tokens.insert(part) }
                if parts.count >= 2 { vendors.insert(parts[0] + "." + parts[1]) }
            }
        }
        nameTokens = tokens
        self.vendors = vendors
    }

    /// Finds `.app` bundles in `directories`, one folder level deep (e.g. /Applications/Utilities).
    public static func scan(_ directories: [URL], locator: any AppLocating = FixedAppLocator()) -> AppInventory {
        var apps: [InstalledApp] = []
        var seen = Set<String>()
        func visit(_ folder: URL, depth: Int) {
            for child in FileSystem.children(of: folder) {
                if let app = InstalledApp(bundleAt: child) {
                    if seen.insert(child.standardizedFileURL.path).inserted { apps.append(app) }
                } else if depth < 1,
                          (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    visit(child, depth: depth + 1)
                }
            }
        }
        for directory in directories { visit(directory, depth: 0) }
        return AppInventory(apps: apps, locator: locator)
    }

    // MARK: Ownership

    /// Is something named after this bundle ID still in use by an installed app?
    /// Apple IDs always count as owned. `vendorCounts` treats any app from the same
    /// vendor as the owner (used for shared group containers).
    public func ownsBundleID(_ rawID: String, vendorCounts: Bool = false) -> Bool {
        let id = rawID.lowercased()
        if id.hasPrefix("com.apple.") || id == "com.apple" { return true }
        if bundleIDs.contains(id) { return true }
        if bundleIDs.contains(where: { id.hasPrefix($0 + ".") || $0.hasPrefix(id + ".") }) { return true }
        if vendorCounts {
            let parts = id.split(separator: ".")
            if parts.count >= 2, vendors.contains(parts[0] + "." + parts[1]) { return true }
        }
        return locator.isInstalled(bundleID: rawID)
    }

    /// Is a folder called `name` (not a bundle ID) likely to belong to an installed app or to macOS?
    public func ownsName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasPrefix("com.apple") || Self.systemFolderNames.contains(lower) { return true }
        let normalized = Self.normalizeName(name)
        guard normalized.count >= 3 else { return true } // too short to judge
        if normalizedNames.contains(where: { $0.contains(normalized) || normalized.contains($0) && $0.count >= 4 }) {
            return true
        }
        let words = lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return words.contains { nameTokens.contains($0) }
    }

    /// Folders in `~/Library/Application Support` and friends that macOS itself uses.
    static let systemFolderNames: Set<String> = [
        "addressbook", "animoji", "appstore", "callhistorydb", "callhistorytransactions", "clouddocs",
        "crashreporter", "differentialprivacy", "diskimages", "dock", "facetime", "fileprovider",
        "icloud", "knowledge", "mobilesync", "quick look", "syncservices", "accountsd", "icdd",
        "networkserviceproxy", "familysettings", "homeenergyd", "stickers", "siri", "spotlight",
        "photos", "music", "tv", "podcasts", "books", "safari", "maps", "notes", "reminders",
        "calendars", "contacts", "mail", "messages", "shortcuts", "weather", "stocks", "voicememos",
        "videosubscribersaccount", "identityservices", "askpermission", "screentime", "coredata",
        "cloudkit", "geoservices", "keyboardservices", "audio", "sharedfilelist", "trial",
        "dmd", "gamekit", "imagecapture", "printers", "managed items", "storeassetd",
    ]

    /// "Google Chrome" → "googlechrome"
    static func normalizeName(_ name: String) -> String {
        String(name.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    // MARK: Identifiers in file names

    /// Extracts a bundle ID from a leftover's file or folder name, or nil if it isn't one.
    /// Handles `.plist`, `.savedState`, `.binarycookies`, ByHost UUID suffixes,
    /// `group.` prefixes, and team-ID prefixes ("ABCDE12345.com.foo.app").
    public static func bundleID(fromLeftoverName name: String) -> String? {
        var id = name
        for suffix in [".plist", ".savedstate", ".binarycookies", ".db"] where id.lowercased().hasSuffix(suffix) {
            id = String(id.dropLast(suffix.count))
        }
        var parts = id.split(separator: ".").map(String.init)
        if let last = parts.last, isUUIDOrHardwareID(last), parts.count > 2 { parts.removeLast() } // ByHost
        if parts.first == "group" { parts.removeFirst() }
        if let first = parts.first, isTeamID(first) {
            // "TEAMID.Office" is shared by a developer's apps; the owner can't be told from the name.
            guard parts.count >= 3 else { return nil }
            parts.removeFirst()
        }
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty && !$0.contains(" ") }),
              parts[0].first?.isLetter == true,
              // "zoom.us" is a name, not a reverse-DNS ID.
              parts.count >= 3 || topLevelDomains.contains(parts[0].lowercased())
        else { return nil }
        return parts.joined(separator: ".")
    }

    static let topLevelDomains: Set<String> = [
        "com", "org", "net", "io", "co", "app", "dev", "me", "info", "edu", "gov", "ai", "eu",
        "de", "uk", "us", "fr", "jp", "ru", "cn", "ch", "nl", "se", "no", "it", "es", "ca", "au",
        "at", "be", "dk", "fi", "pl", "br", "in", "tv", "cc", "sh", "is", "so", "cz", "kr", "nz",
    ]

    static func isTeamID(_ s: String) -> Bool {
        s.count == 10 && s.allSatisfy { ($0.isUppercase || $0.isNumber) && $0.isASCII }
    }

    static func isUUIDOrHardwareID(_ s: String) -> Bool {
        let hex = s.filter(\.isHexDigit)
        return s.count >= 12 && hex.count >= s.count - 4 && s.contains("-") || (s.count == 12 && hex.count == 12)
    }
}
