import Foundation
import CryptoKit

/// A file considered for duplicate matching.
public struct DuplicateFile: Sendable, Equatable {
    public let url: URL
    /// Logical size: what's compared.
    public let logicalSize: Int64
    /// Bytes on disk: what removing a copy frees (shown to the user).
    public let allocatedSize: Int64
    public let created: Date?
    public let modified: Date?
    /// APFS clones share storage, so removing one may free little space.
    public let mayShareContent: Bool

    public init(url: URL, logicalSize: Int64, allocatedSize: Int64, created: Date?, modified: Date?,
                mayShareContent: Bool = false) {
        self.url = url
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.created = created
        self.modified = modified
        self.mayShareContent = mayShareContent
    }
}

/// Two or more files with identical content. `files[0]` is the default copy to keep (the oldest).
public struct DuplicateGroup: Sendable, Equatable {
    /// SHA-256 of the content, hex.
    public let hash: String
    public let files: [DuplicateFile]
}

/// Finds files with identical content, cheapest test first:
/// 1. same logical size;
/// 2. same SHA-256 of the first and last 64 KB;
/// 3. same SHA-256 of the whole file.
/// Hard links (one file, several names) count once, since removing a name frees nothing.
public enum DuplicateFinder {
    public static let partialChunk = 64 * 1024

    public static func groups(in files: [DuplicateFile]) throws -> [DuplicateGroup] {
        // Stage 0: drop online-only files (reading them would download them) and extra names
        // of the same inode.
        var seenInodes = Set<FileIdentity>()
        let unique = files.filter { file in
            guard !CloudFiles.isOnlineOnly(file.url), let identity = FileIdentity(file.url) else { return false }
            return seenInodes.insert(identity).inserted
        }

        // Stage 1: size.
        let bySize = Dictionary(grouping: unique, by: \.logicalSize).values.filter { $0.count > 1 }

        var groups: [DuplicateGroup] = []
        for sameSize in bySize {
            try Task.checkCancellation()
            // Stage 2: first and last 64 KB. For files up to two chunks this reads the whole
            // file in order, so the partial hash *is* the full hash.
            let coversWholeFile = sameSize[0].logicalSize <= Int64(2 * partialChunk)
            for (partial, samePartial) in try bucket(sameSize, key: { try partialHash($0.url, size: $0.logicalSize) }) {
                if coversWholeFile {
                    groups.append(DuplicateGroup(hash: partial, files: sortedKeeperFirst(samePartial)))
                    continue
                }
                // Stage 3: the whole file.
                for (full, same) in try bucket(samePartial, key: { try fullHash($0.url) }) {
                    groups.append(DuplicateGroup(hash: full, files: sortedKeeperFirst(same)))
                }
            }
        }
        // Biggest savings first.
        return groups.sorted { savings($0) > savings($1) }
    }

    static func savings(_ group: DuplicateGroup) -> Int64 {
        group.files.dropFirst().reduce(0) { $0 + $1.allocatedSize }
    }

    /// Oldest first (creation date, then modification date), then shortest path, then by path.
    static func sortedKeeperFirst(_ files: [DuplicateFile]) -> [DuplicateFile] {
        files.sorted { a, b in
            let aDate = a.created ?? a.modified ?? .distantFuture
            let bDate = b.created ?? b.modified ?? .distantFuture
            if aDate != bDate { return aDate < bDate }
            if a.url.path.count != b.url.path.count { return a.url.path.count < b.url.path.count }
            return a.url.path < b.url.path
        }
    }

    /// Groups by key, dropping files that can't be read and buckets of one.
    private static func bucket(
        _ files: [DuplicateFile], key: (DuplicateFile) throws -> String
    ) throws -> [String: [DuplicateFile]] {
        var buckets: [String: [DuplicateFile]] = [:]
        for file in files {
            try Task.checkCancellation()
            do {
                buckets[try key(file), default: []].append(file)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue // unreadable: leave it out
            }
        }
        return buckets.filter { $0.value.count > 1 }
    }

    static func partialHash(_ url: URL, size: Int64) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        hasher.update(data: try handle.read(upToCount: partialChunk) ?? Data())
        if size > Int64(partialChunk) {
            let tailStart = max(Int64(partialChunk), size - Int64(partialChunk))
            try handle.seek(toOffset: UInt64(tailStart))
            hasher.update(data: try handle.readToEnd() ?? Data())
        }
        return hex(hasher.finalize())
    }

    static func fullHash(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            let chunk = try autoreleasepool { try handle.read(upToCount: 1 << 20) }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hex(hasher.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Device + inode: the same file under two names (hard link) has the same identity.
struct FileIdentity: Hashable {
    let device: UInt64
    let inode: UInt64

    init?(_ url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        device = UInt64(truncatingIfNeeded: info.st_dev)
        inode = UInt64(truncatingIfNeeded: info.st_ino)
    }
}
