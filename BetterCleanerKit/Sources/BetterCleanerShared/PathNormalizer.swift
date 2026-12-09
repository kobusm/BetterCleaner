import Foundation

package enum PathNormalizer {
    /// Absolute, symlink-free, no trailing slash, lowercased (APFS is case-insensitive by default).
    /// For a path that doesn't exist (yet), the deepest existing folder is resolved and the rest appended,
    /// so `/var/x/missing` and `/private/var/x/missing` normalize the same way.
    package static func normalize(_ path: String) -> String {
        var result = resolve((path as NSString).standardizingPath)
        while result.count > 1, result.hasSuffix("/") { result.removeLast() }
        return result.lowercased()
    }

    private static func resolve(_ path: String) -> String {
        if let resolved = realpath(path, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        let parent = (path as NSString).deletingLastPathComponent
        guard !parent.isEmpty, parent != path else { return path }
        return (resolve(parent) as NSString).appendingPathComponent((path as NSString).lastPathComponent)
    }

    /// True if one normalized path is the other, or inside it, in either direction.
    /// Removing either one would remove (part of) the other.
    package static func overlaps(_ a: String, _ b: String) -> Bool {
        a == b || a.hasPrefix(b == "/" ? "/" : b + "/") || b.hasPrefix(a == "/" ? "/" : a + "/")
    }
}
