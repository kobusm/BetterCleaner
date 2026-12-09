import Foundation

public enum PrivilegedTrashError: LocalizedError, Equatable {
    case invalidPath
    case outsideAllowedLocations
    case protected
    case systemIntegrityProtected
    case missing
    case trashUnavailable
    case differentVolume
    case failed(Int32)

    public var errorDescription: String? {
        switch self {
        case .invalidPath: "The helper only accepts plain absolute paths."
        case .outsideAllowedLocations: "The helper only removes items from system cache, log, launch and app folders."
        case .protected: "The item is in a protected location and was left alone."
        case .systemIntegrityProtected: "macOS protects this item (System Integrity Protection)."
        case .missing: "The item no longer exists."
        case .trashUnavailable: "Your Trash folder couldn't be used."
        case .differentVolume: "The item is on a different disk from your Trash."
        case let .failed(code): "Moving failed: \(String(cString: strerror(code)))"
        }
    }
}

/// Where the root helper may act, and the checks it makes before every move.
/// The helper never relies on the app's checks; this is the whole of its judgement.
public struct PrivilegedTrashPolicy: Sendable {
    public struct Root: Sendable {
        public let path: String
        /// Only `.app` bundles, at most one folder deep (`/Applications/Utilities/X.app`).
        public let appsOnly: Bool

        public init(_ path: String, appsOnly: Bool = false) {
            self.path = path
            self.appsOnly = appsOnly
        }
    }

    public static let standardRoots: [Root] = [
        Root("/Library/Caches"),
        Root("/Library/Logs"),
        Root("/Library/LaunchDaemons"),
        Root("/Library/LaunchAgents"),
        Root("/private/var/log"),
        Root("/private/var/tmp"),
        Root("/Applications", appsOnly: true),
    ]

    /// Never inspect more than this many items for SIP flags; bigger trees are refused.
    static let maximumTreeSize = 1_000_000

    let roots: [(path: String, appsOnly: Bool)]
    let neverTouch: NeverTouchList

    /// - Parameter callerHome: the home folder of the user who asked, so their protected folders
    ///   (Keychains, Mail, …) are respected too.
    public init(callerHome: URL, roots: [Root] = standardRoots) {
        self.roots = roots.map { (PathNormalizer.normalize($0.path), $0.appsOnly) }
        self.neverTouch = NeverTouchList(homeDirectory: callerHome)
    }

    /// Validates `path` and returns its canonical parent folder and name.
    /// The parent is resolved with `realpath`, so symlinks can't lead outside the allowed folders.
    public func check(_ path: String) throws -> (parent: String, name: String) {
        guard path.hasPrefix("/"), !path.contains("\0") else { throw PrivilegedTrashError.invalidPath }
        let components = path.split(separator: "/")
        guard let last = components.last, last != ".", last != "..",
              !components.contains(where: { $0 == ".." || $0 == "." })
        else { throw PrivilegedTrashError.invalidPath }
        let name = String(last)

        let rawParent = (path as NSString).deletingLastPathComponent
        guard let resolved = realpath(rawParent, nil) else { throw PrivilegedTrashError.missing }
        let parent = String(cString: resolved)
        free(resolved)
        let full = (parent as NSString).appendingPathComponent(name)
        let lowerFull = full.lowercased()

        guard let root = roots.first(where: { lowerFull.hasPrefix($0.path + "/") }) else {
            throw PrivilegedTrashError.outsideAllowedLocations
        }
        if root.appsOnly {
            let depth = lowerFull.dropFirst(root.path.count + 1).split(separator: "/").count
            guard name.lowercased().hasSuffix(".app"), depth <= 2 else {
                throw PrivilegedTrashError.outsideAllowedLocations
            }
        }

        var info = stat()
        guard lstat(full, &info) == 0 else { throw PrivilegedTrashError.missing }
        guard !neverTouch.isProtected(URL(fileURLWithPath: full)) else { throw PrivilegedTrashError.protected }
        guard !Self.hasRestrictedFlag(full) else { throw PrivilegedTrashError.systemIntegrityProtected }
        return (parent, name)
    }

    /// `SF_RESTRICTED`: set by macOS on files System Integrity Protection guards.
    static let restrictedFlag: UInt32 = 0x0008_0000

    /// Cheap check of the item itself only, for scanning: SIP-protected items aren't offered.
    public static func isRestricted(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return info.st_flags & restrictedFlag != 0
    }

    /// True if the item, or anything inside it, is SIP-protected (or the tree is too big to check).
    static func hasRestrictedFlag(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return true }
        if info.st_flags & restrictedFlag != 0 { return true }
        guard (info.st_mode & S_IFMT) == S_IFDIR else { return false }

        guard let enumerator = FileManager.default.enumerator(atPath: path) else { return true }
        var count = 0
        while let relative = enumerator.nextObject() as? String {
            count += 1
            if count > maximumTreeSize { return true }
            var child = stat()
            guard lstat((path as NSString).appendingPathComponent(relative), &child) == 0 else { continue }
            if child.st_flags & restrictedFlag != 0 { return true }
        }
        return false
    }
}

/// Moves checked items into a user's Trash folder using file descriptors, so nothing can be
/// swapped for a symlink between the check and the move.
public struct PrivilegedTrashMover: Sendable {
    let policy: PrivilegedTrashPolicy
    let trashDirectory: String
    let trashOwner: uid_t

    /// - Parameters:
    ///   - trashDirectory: normally `~/.Trash` of the caller.
    ///   - trashOwner: the caller's user ID; the Trash folder must belong to them.
    public init(policy: PrivilegedTrashPolicy, trashDirectory: String, trashOwner: uid_t) {
        self.policy = policy
        self.trashDirectory = trashDirectory
        self.trashOwner = trashOwner
    }

    /// Returns the path the item now has in the Trash.
    public func move(_ path: String) throws -> String {
        let (parent, name) = try policy.check(path)

        let trashFD = open(trashDirectory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard trashFD >= 0 else { throw PrivilegedTrashError.trashUnavailable }
        defer { close(trashFD) }
        var trashInfo = stat()
        guard fstat(trashFD, &trashInfo) == 0, trashInfo.st_uid == trashOwner,
              (trashInfo.st_mode & S_IFMT) == S_IFDIR
        else { throw PrivilegedTrashError.trashUnavailable }

        let parentFD = open(parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard parentFD >= 0 else { throw PrivilegedTrashError.missing }
        defer { close(parentFD) }
        // The folder we opened must still be the folder we checked.
        guard Self.path(of: parentFD).map({ $0.lowercased() == parent.lowercased() }) == true else {
            throw PrivilegedTrashError.outsideAllowedLocations
        }
        var itemInfo = stat()
        guard fstatat(parentFD, name, &itemInfo, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw PrivilegedTrashError.missing
        }

        let (base, ext) = Self.split(name)
        for attempt in 1...10_000 {
            let candidate = attempt == 1 ? name : "\(base) \(attempt)\(ext)"
            if renameatx_np(parentFD, name, trashFD, candidate, UInt32(RENAME_EXCL)) == 0 {
                return (trashDirectory as NSString).appendingPathComponent(candidate)
            }
            switch errno {
            case EEXIST: continue
            case EXDEV: throw PrivilegedTrashError.differentVolume
            case ENOENT: throw PrivilegedTrashError.missing
            default: throw PrivilegedTrashError.failed(errno)
            }
        }
        throw PrivilegedTrashError.failed(EEXIST)
    }

    /// "Report.pdf" → ("Report", ".pdf"); "Foo.app" → ("Foo", ".app"); "README" → ("README", "")
    static func split(_ name: String) -> (String, String) {
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty, name.count > ext.count + 1 else { return (name, "") }
        return ((name as NSString).deletingPathExtension, "." + ext)
    }

    static func path(of fd: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &buffer) != -1 else { return nil }
        return String(cString: buffer)
    }
}
