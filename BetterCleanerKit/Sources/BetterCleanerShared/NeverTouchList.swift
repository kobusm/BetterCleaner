import Foundation

/// Hard-coded places BetterCleaner must never offer or move. The user cannot override this.
///
/// A path is protected if it:
/// - is, is inside, or *contains* a protected location (so `~/Library` itself is protected);
/// - is one of the standard folders (home, Documents, Caches root, …) itself;
/// - has a library/keychain/backup bundle anywhere in its path;
/// - is inside a git repository, or is a folder that holds one (except `node_modules`, see below).
///
/// Paths are compared case-insensitively (APFS default) after resolving symlinks.
public struct NeverTouchList: Sendable {
    /// Protected subtrees (normalized, lowercased).
    let protectedTrees: [String]
    /// Folders that may hold cleanable items but must never be removed themselves.
    let structuralPaths: Set<String>
    let homePath: String

    static let protectedExtensions: Set<String> = [
        "photoslibrary", "photolibrary", "migratedphotolibrary", "aplibrary",
        "musiclibrary", "tvlibrary", "keychain", "keychain-db", "backupdb",
    ]
    static let protectedComponents: Set<String> = [
        ".git", "backups.backupdb", ".mobilebackups", ".trash", ".trashes",
    ]

    static let homeRelativeTrees = [
        "Library/Keychains",
        "Library/Mail",
        "Library/Messages",
        "Library/Mobile Documents", // iCloud Drive
        "Library/CloudStorage", // Dropbox, Google Drive, OneDrive, …
        "Library/Application Support/MobileSync", // iPhone/iPad backups
        "Library/Containers/com.apple.mail",
        "Library/Group Containers/group.com.apple.notes",
        "Music/Music",
        "Music/iTunes",
        "Movies/TV",
        ".ssh",
        ".gnupg",
    ]
    static let absoluteTrees = [
        "/System", "/bin", "/sbin",
        "/usr/bin", "/usr/sbin", "/usr/lib", "/usr/libexec", "/usr/share",
        "/private/var/db", "/Library/Keychains", "/Library/Apple",
    ]
    static let homeRelativeStructural = [
        "", "Library", "Library/Caches", "Library/Logs", "Library/Application Support",
        "Library/Preferences", "Library/Containers", "Library/Group Containers",
        "Desktop", "Documents", "Downloads", "Pictures", "Music", "Movies", "Public", "Applications",
    ]
    static let absoluteStructural = [
        "/", "/Applications", "/Library", "/Library/Caches", "/Library/Logs",
        "/Users", "/private", "/private/var", "/private/tmp", "/private/var/folders", "/Volumes",
        "/private/var/log", "/private/var/tmp", "/Library/LaunchAgents", "/Library/LaunchDaemons",
        "/Library/Application Support", "/Library/Preferences",
    ]

    public init(homeDirectory: URL, temporaryDirectory: URL? = nil, additionalProtectedPaths: [URL] = []) {
        func home(_ relative: String) -> String {
            relative.isEmpty ? homeDirectory.path : homeDirectory.appending(path: relative).path
        }
        homePath = PathNormalizer.normalize(homeDirectory.path)
        protectedTrees = (Self.homeRelativeTrees.map(home)
            + Self.absoluteTrees
            + additionalProtectedPaths.map(\.path)).map(PathNormalizer.normalize)
        var structural = Self.homeRelativeStructural.map(home) + Self.absoluteStructural
        if let temporaryDirectory { structural.append(temporaryDirectory.path) }
        structuralPaths = Set(structural.map(PathNormalizer.normalize))
    }

    /// Folders that are always regenerable, even inside a git repository (they're normally
    /// git-ignored). Only the git-repository rule is relaxed for them; every other rule still applies.
    static let regenerableFolderNames: Set<String> = ["node_modules"]

    public func isProtected(_ url: URL) -> Bool {
        let path = PathNormalizer.normalize(url.path)
        if isProtected(normalizedPath: path) { return true }
        if Self.regenerableFolderNames.contains(url.lastPathComponent.lowercased()) { return false }
        return isInGitRepository(url)
    }

    /// Fast check for a path that is already absolute and symlink-free, as produced by walking
    /// from a canonical folder. Skips the git-repository check: the caller tracks that itself.
    public func isProtected(canonicalPath: String) -> Bool {
        var path = canonicalPath.lowercased()
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return isProtected(normalizedPath: path)
    }

    /// For walking: may the walk go *into* this canonical folder? Unlike `isProtected`, standard
    /// folders (Downloads, Documents, …) and parents of protected folders (`~/Music`) are fine to
    /// look inside; only protected locations themselves and their contents are not.
    public func blocksDescending(canonicalPath: String) -> Bool {
        var path = canonicalPath.lowercased()
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        for component in path.split(separator: "/") {
            if Self.protectedComponents.contains(String(component)) { return true }
            if Self.protectedExtensions.contains((String(component) as NSString).pathExtension) { return true }
        }
        return protectedTrees.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    private func isProtected(normalizedPath path: String) -> Bool {
        if structuralPaths.contains(path) { return true }
        for component in path.split(separator: "/") {
            if Self.protectedComponents.contains(String(component)) { return true }
            if Self.protectedExtensions.contains((String(component) as NSString).pathExtension) { return true }
        }
        return protectedTrees.contains { PathNormalizer.overlaps($0, path) }
    }

    /// True if `url` or any parent below the home folder (or below `/` outside home) holds a `.git` entry.
    /// Home itself is not checked, so a dotfiles repo at `~` doesn't block everything.
    func isInGitRepository(_ url: URL) -> Bool {
        var current = url.standardizedFileURL
        while true {
            let path = PathNormalizer.normalize(current.path)
            if path == "/" || path == homePath { return false }
            if FileManager.default.fileExists(atPath: current.appending(path: ".git").path) { return true }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { return false }
            current = parent
        }
    }

    /// Human-readable list for the Settings window.
    public static let protectedLocationDescriptions: [String] =
        homeRelativeTrees.map { "~/" + $0 }
        + absoluteTrees
        + [
            "Photos, Music and TV libraries, wherever they are",
            "Keychains and Time Machine backups",
            "Git repositories and any folder that contains one",
            "The Trash",
        ]
}
