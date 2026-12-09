import XCTest
@testable import BetterCleanerKit
@testable import BetterCleanerShared

final class DirectorySizerTests: XCTestCase {
    func testCountsFilesAndBytes() throws {
        let fixture = try Fixture()
        let dir = try fixture.directory("tree")
        try fixture.file("a.bin", bytes: 10_000, in: dir)
        try fixture.file("nested/b.bin", bytes: 20_000, in: dir)

        let m = try DirectorySizer.measure(dir)
        XCTAssertEqual(m.fileCount, 2)
        XCTAssertGreaterThanOrEqual(m.bytes, 30_000) // allocated size rounds up to blocks
        XCTAssertFalse(m.containsGitRepository)
        XCTAssertNotNil(m.latestModification)
    }

    func testSingleFile() throws {
        let fixture = try Fixture()
        let file = try fixture.file("one.bin", bytes: 5000)
        let m = try DirectorySizer.measure(file)
        XCTAssertEqual(m.fileCount, 1)
        XCTAssertGreaterThanOrEqual(m.bytes, 5000)
    }

    func testDetectsGitRepository() throws {
        let fixture = try Fixture()
        let dir = try fixture.directory("tree")
        try fixture.file("repo/.git/HEAD", in: dir)
        XCTAssertTrue(try DirectorySizer.measure(dir).containsGitRepository)
    }

    func testDoesNotFollowSymlinks() throws {
        let fixture = try Fixture()
        let big = try fixture.file("big.bin", bytes: 1_000_000)
        let dir = try fixture.directory("tree")
        try FileManager.default.createSymbolicLink(at: dir.appending(path: "link"), withDestinationURL: big)
        XCTAssertLessThan(try DirectorySizer.measure(dir).bytes, 1_000_000)
    }
}

final class ProviderTests: XCTestCase {
    func testCachesProvider() async throws {
        let fixture = try Fixture()
        let caches = try fixture.directory("Library/Caches", in: fixture.home)
        try fixture.file("com.example.App/data.db", bytes: 50_000, in: caches)
        try fixture.file("com.apple.Something/x", in: caches)
        try fixture.file("com.bettercleaner.app/x", in: caches) // the app itself
        try fixture.directory("com.empty.App", in: caches)
        try fixture.file("Homebrew/downloads/pkg.tar.gz", in: caches) // reported under Developer Junk

        let items = try await UserCachesProvider()
            .scan(context: fixture.context(ignoring: ["com.bettercleaner.app"]))
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.displayName, $0) })

        XCTAssertEqual(Set(byName.keys), ["com.example.App", "com.apple.Something"])
        XCTAssertEqual(byName["com.example.App"]?.tier, .safe)
        XCTAssertEqual(byName["com.example.App"]?.ownerBundleID, "com.example.App")
        XCTAssertEqual(byName["com.apple.Something"]?.tier, .review)
        XCTAssertTrue(items.allSatisfy { $0.category == .caches })
    }

    func testLogsProvider() async throws {
        let fixture = try Fixture()
        let logs = try fixture.directory("Library/Logs", in: fixture.home)
        try fixture.file("DiagnosticReports/App.ips", in: logs)
        try fixture.file("SomeApp/app.log", in: logs)

        let items = try await UserLogsProvider().scan(context: fixture.context())
        XCTAssertEqual(Set(items.map(\.displayName)), ["Crash Reports", "SomeApp"])
        XCTAssertTrue(items.allSatisfy { $0.tier == .safe })
    }

    func testTemporaryFilesOnlyOffersOldItems() async throws {
        let fixture = try Fixture()
        let now = Date()
        let old = try fixture.directory("old-folder", in: fixture.tmp)
        try fixture.file("a", in: old)
        try fixture.age(old, to: now.addingTimeInterval(-10 * 86_400))

        let mixed = try fixture.directory("mixed-folder", in: fixture.tmp)
        try fixture.file("stale", in: mixed)
        try fixture.age(mixed, to: now.addingTimeInterval(-10 * 86_400))
        try fixture.file("fresh", in: mixed) // touched now, so the folder is still in use

        try fixture.file("new-file", in: fixture.tmp)

        let items = try await TemporaryFilesProvider().scan(context: fixture.context(now: now))
        XCTAssertEqual(items.map(\.displayName), ["old-folder"])
        XCTAssertTrue(items[0].reason.contains("10 days"))
    }

    func testMissingFoldersGiveNoItems() async throws {
        let fixture = try Fixture()
        let caches = try await UserCachesProvider().scan(context: fixture.context())
        let logs = try await UserLogsProvider().scan(context: fixture.context())
        XCTAssertTrue(caches.isEmpty)
        XCTAssertTrue(logs.isEmpty)
    }
}

final class DiskScannerTests: XCTestCase {
    struct StubProvider: ScanProvider {
        let category: CleanupCategory
        let result: Result<[ScanItem], Error>
        var categories: [CleanupCategory] { [category] }
        func scan(context: ScanContext) async throws -> [ScanItem] { try result.get() }
    }

    struct Boom: LocalizedError { var errorDescription: String? { "boom" } }

    func testReportsEveryProvider() async throws {
        let fixture = try Fixture()
        let item = ScanItem(
            url: fixture.root.appending(path: "x"), displayName: "x", category: .caches,
            size: 1, fileCount: 1, lastModified: nil, tier: .safe, reason: ""
        )
        let scanner = DiskScanner(providers: [
            StubProvider(category: .caches, result: .success([item])),
            StubProvider(category: .logs, result: .failure(Boom())),
        ])

        var finished: [CleanupCategory: [ScanItem]] = [:]
        var failed: [CleanupCategory: String] = [:]
        for await event in scanner.scan(context: fixture.context()) {
            switch event {
            case .started: break
            case let .finished(category, items): finished[category] = items
            case let .failed(category, message): failed[category] = message
            }
        }
        XCTAssertEqual(finished[.caches], [item])
        XCTAssertEqual(failed[.logs], "boom")
    }
}
