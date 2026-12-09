import Foundation
@testable import BetterCleanerKit

/// A throwaway folder tree under the system temp dir, deleted when the fixture is released.
final class Fixture {
    let root: URL
    var home: URL { root.appending(path: "home", directoryHint: .isDirectory) }
    var tmp: URL { root.appending(path: "tmp", directoryHint: .isDirectory) }
    var applications: URL { root.appending(path: "Applications", directoryHint: .isDirectory) }

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "bettercleaner-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func file(_ relative: String, bytes: Int = 4096, fill: UInt8 = 0x41, in base: URL? = nil) throws -> URL {
        let url = (base ?? root).appending(path: relative)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data(repeating: fill, count: bytes).write(to: url)
        return url
    }

    @discardableResult
    func directory(_ relative: String, in base: URL? = nil) throws -> URL {
        let url = (base ?? root).appending(path: relative, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Sets the modification date of `url` and everything inside it.
    func age(_ url: URL, to date: Date) throws {
        let fm = FileManager.default
        var all = [url]
        if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: nil) {
            for case let child as URL in enumerator { all.append(child) }
        }
        for item in all {
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: item.path)
        }
    }

    /// Hermetic: never asks Spotlight or runs xcrun.
    func context(
        now: Date = Date(),
        ignoring: Set<String> = [],
        thresholds: ScanThresholds = .standard,
        lastUsed: [String: Date] = [:],
        simulators: [SimulatorDevice] = []
    ) -> ScanContext {
        ScanContext(
            homeDirectory: home, temporaryDirectory: tmp, applicationsDirectory: applications,
            now: now, thresholds: thresholds,
            lastUsedDates: FixedLastUsedDates(lastUsed),
            simulators: FixedSimulatorListing(simulators),
            ignoredBundleIDs: ignoring
        )
    }
}

/// Records what would have been trashed instead of touching the real Trash.
final class FakeTrasher: Trasher, @unchecked Sendable {
    private let lock = NSLock()
    private var _trashed: [URL] = []
    var failWith: Error?

    var trashed: [URL] { lock.withLock { _trashed } }

    func moveToTrash(_ url: URL) throws -> URL? {
        if let failWith { throw failWith }
        lock.withLock { _trashed.append(url) }
        return URL(fileURLWithPath: "/fake/.Trash").appending(path: url.lastPathComponent)
    }
}
