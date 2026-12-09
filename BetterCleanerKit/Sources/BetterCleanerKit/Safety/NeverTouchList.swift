import Foundation

/// Hard-coded places BetterCleaner must never offer or move. The user cannot override this.
///
/// A path is protected if it:
/// - is, is inside, or *contains* a protected location (so `~/Library` itself is protected);
/// - is one of the standard folders (home, Documents, Caches root, …) itself;
/// - has a library/keychain/backup bundle anywhere in its path;
/// - is inside a git repository, or is a folder that holds one.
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
    ]

    public init(homeDirectory: URL, temporaryDirectory: URL? = nil, additionalProtectedPaths: [URL] = []) {
        func home(_ relative: String) -> String {
            relative.isEmpty ? homeDirectory.path : homeDirectory.appending(path: relative).path
        }
        homePath = Self.normalize(homeDirectory.path)
        protectedTrees = (Self.homeRelativeTrees.map(home)
            + Self.absoluteTrees
            + additionalProtectedPaths.map(\.path)).map(Self.normalize)
        var structural = Self.homeRelativeStructural.map(home) + Self.absoluteStructural
        if let temporaryDirectory { structural.append(temporaryDirectory.path) }
        structuralPaths = Set(structural.map(Self.normalize))
    }

    public func isProtected(_ url: URL) -> Bool {
        let path = Self.normalize(url.path)
        if structuralPaths.contains(path) { return true }

        let components = path.split(separator: "/").map(String.init)
        for component in components {
            if Self.protectedComponents.contains(component) { return true }
            if Self.protectedExtensions.contains((component as NSString).pathExtension) { return true }
        }
        for tree in protectedTrees {
            if path == tree || path.hasPrefix(tree + "/") || tree.hasPrefix(path + "/") { return true }
        }
        return isInGitRepository(url)
    }

    /// True if `url` or any parent below the home folder (or below `/` outside home) holds a `.git` entry.
    /// Home itself is not checked, so a dotfiles repo at `~` doesn't block everything.
    func isInGitRepository(_ url: URL) -> Bool {
        var current = url.standardizedFileURL
        while true {
            let path = Self.normalize(current.path)
            if path == "/" || path == homePath { return false }
            if FileManager.default.fileExists(atPath: current.appending(path: ".git").path) { return true }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { return false }
            current = parent
        }
    }

    /// Absolute, symlink-free, no trailing slash, lowercased.
    static func normalize(_ path: String) -> String {
        var result = (path as NSString).standardizingPath
        if let resolved = realpath(result, nil) {
            result = String(cString: resolved)
            free(resolved)
        }
        while result.count > 1, result.hasSuffix("/") { result.removeLast() }
        return result.lowercased()
    }
}
