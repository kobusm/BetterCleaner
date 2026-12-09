import Foundation

enum PathNormalizer {
    /// Absolute, symlink-free, no trailing slash, lowercased (APFS is case-insensitive by default).
    static func normalize(_ path: String) -> String {
        var result = (path as NSString).standardizingPath
        if let resolved = realpath(result, nil) {
            result = String(cString: resolved)
            free(resolved)
        }
        while result.count > 1, result.hasSuffix("/") { result.removeLast() }
        return result.lowercased()
    }

    /// True if one normalized path is the other, or inside it, in either direction.
    /// Removing either one would remove (part of) the other.
    static func overlaps(_ a: String, _ b: String) -> Bool {
        a == b || a.hasPrefix(b == "/" ? "/" : b + "/") || b.hasPrefix(a == "/" ? "/" : a + "/")
    }
}
