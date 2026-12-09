import Foundation
import BetterCleanerShared

/// Moves a file or folder to the Trash. A protocol so tests never touch the real Trash.
public protocol Trasher: Sendable {
    /// Returns where the item ended up in the Trash, if known.
    func moveToTrash(_ url: URL) throws -> URL?
}

#if os(macOS)
public struct FileManagerTrasher: Trasher {
    public init() {}

    public func moveToTrash(_ url: URL) throws -> URL? {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return resulting as URL?
    }
}
#endif

public struct CleanedFile: Sendable {
    public let item: ScanItem
    public let trashedURL: URL?
}

public struct CleanFailure: Sendable {
    public let item: ScanItem
    public let message: String
}

public struct CleanOutcome: Sendable {
    public let date: Date
    public let cleaned: [CleanedFile]
    public let failures: [CleanFailure]

    public var freedBytes: Int64 { cleaned.reduce(0) { $0 + $1.item.size } }
}

public enum CleanError: LocalizedError, Equatable {
    case missing
    case protected
    case excluded
    case appRunning(String)
    case reportOnly
    case keptCopyMissing

    public var errorDescription: String? {
        switch self {
        case .missing: "The item no longer exists."
        case .protected: "The item is in a protected location and was left alone."
        case .excluded: "The item is on your exclusion list and was left alone."
        case let .appRunning(name): "\(name) is open. Quit it and clean again."
        case .reportOnly: "This item is shown for information only and can't be cleaned here."
        case .keptCopyMissing: "The copy being kept is gone or has changed, so this copy was left alone."
        }
    }
}

/// Moves approved items to the Trash. Never deletes anything outright.
/// Every item is checked again right before it is moved.
public struct Cleaner: Sendable {
    let neverTouch: NeverTouchList
    let exclusions: ExclusionList
    let runningApps: @Sendable () -> RunningApps
    let trasher: any Trasher

    /// - Parameter runningApps: called for every item, so an app opened mid-clean is still respected.
    public init(
        neverTouch: NeverTouchList,
        exclusions: ExclusionList = .empty,
        runningApps: @escaping @Sendable () -> RunningApps = { .none },
        trasher: any Trasher
    ) {
        self.neverTouch = neverTouch
        self.exclusions = exclusions
        self.runningApps = runningApps
        self.trasher = trasher
    }

    #if os(macOS)
    public init(
        neverTouch: NeverTouchList,
        exclusions: ExclusionList = .empty,
        runningApps: @escaping @Sendable () -> RunningApps = { .none }
    ) {
        self.init(neverTouch: neverTouch, exclusions: exclusions, runningApps: runningApps,
                  trasher: FileManagerTrasher())
    }
    #endif

    /// Runs off the main actor. Stops early (keeping what was done) if the task is cancelled.
    public func clean(
        _ items: [ScanItem],
        progress: (@Sendable (_ done: Int, _ total: Int) -> Void)? = nil
    ) async -> CleanOutcome {
        var cleaned: [CleanedFile] = []
        var failures: [CleanFailure] = []

        for (index, item) in items.enumerated() {
            if Task.isCancelled { break }
            do {
                try validate(item)
                let trashed = try trasher.moveToTrash(item.url)
                cleaned.append(CleanedFile(item: item, trashedURL: trashed))
            } catch {
                failures.append(CleanFailure(item: item, message: error.localizedDescription))
            }
            progress?(index + 1, items.count)
        }
        return CleanOutcome(date: Date(), cleaned: cleaned, failures: failures)
    }

    func validate(_ item: ScanItem) throws {
        let url = item.url
        guard !item.isReportOnly else { throw CleanError.reportOnly }
        // attributesOfItem doesn't follow symlinks, so a dangling link still counts as present.
        guard (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil else {
            throw CleanError.missing
        }
        guard !neverTouch.isProtected(url) else { throw CleanError.protected }
        guard !exclusions.isExcluded(url) else { throw CleanError.excluded }
        if let app = runningApps().blockingApp(for: item) { throw CleanError.appRunning(app) }
        if let kept = item.duplicateOf, !Self.isSameSizeFile(kept, as: url) {
            throw CleanError.keptCopyMissing
        }
    }

    /// The kept copy must still exist, still be a file, and still have the same size.
    static func isSameSizeFile(_ kept: URL, as copy: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        guard kept.standardizedFileURL != copy.standardizedFileURL,
              let a = try? kept.resourceValues(forKeys: keys), a.isRegularFile == true,
              let b = try? copy.resourceValues(forKeys: keys)
        else { return false }
        return a.fileSize == b.fileSize
    }
}
