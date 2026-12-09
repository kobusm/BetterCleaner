import XCTest
@testable import BetterCleanerKit
@testable import BetterCleanerShared

final class DuplicateFinderTests: XCTestCase {
    var fixture: Fixture!

    override func setUpWithError() throws { fixture = try Fixture() }

    /// Writes `data` and returns a `DuplicateFile` for it.
    func file(_ name: String, _ data: Data, created: Date? = nil) throws -> DuplicateFile {
        let url = fixture.root.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        if let created {
            try FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: url.path)
        }
        let values = try url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return DuplicateFile(url: url, logicalSize: Int64(data.count), allocatedSize: Int64(data.count),
                             created: values.creationDate, modified: values.contentModificationDate)
    }

    func pattern(_ count: Int, seed: UInt8 = 0) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(seed)) })
    }

    func testFindsIdenticalFilesOnly() throws {
        let original = pattern(2_000_000)
        var middleChanged = original
        middleChanged[1_000_000] ^= 0xFF // same size, same first and last 64 KB

        let a = try file("a.bin", original)
        let b = try file("copy/b.bin", original)
        let c = try file("c.bin", middleChanged)
        let d = try file("d.bin", pattern(1_999_999))
        let e = try file("e.bin", pattern(100_000, seed: 7))
        let f = try file("f.bin", pattern(100_000, seed: 7))

        let groups = try DuplicateFinder.groups(in: [a, b, c, d, e, f])
        let sets = Set(groups.map { Set($0.files.map(\.url.lastPathComponent)) })
        XCTAssertEqual(sets, [["a.bin", "b.bin"], ["e.bin", "f.bin"]])

        // Hashes are real SHA-256 of the content, for small (partial = full) and big files.
        for group in groups {
            XCTAssertEqual(group.hash, try DuplicateFinder.fullHash(group.files[0].url))
            XCTAssertEqual(group.hash.count, 64)
        }
        // Biggest savings first.
        XCTAssertEqual(groups.first?.files.count, 2)
        XCTAssertEqual(groups.first?.files[0].logicalSize, 2_000_000)
    }

    func testHardLinksAreNotDuplicates() throws {
        let a = try file("a.bin", pattern(1_500_000))
        let linkURL = fixture.root.appending(path: "link.bin")
        try FileManager.default.linkItem(at: a.url, to: linkURL)
        let link = DuplicateFile(url: linkURL, logicalSize: a.logicalSize, allocatedSize: a.allocatedSize,
                                 created: a.created, modified: a.modified)
        XCTAssertTrue(try DuplicateFinder.groups(in: [a, link]).isEmpty)
    }

    func testOldestCopyComesFirst() throws {
        let data = pattern(1_200_000)
        let newer = try file("newer.bin", data, created: Date().addingTimeInterval(-10))
        let oldest = try file("deep/folder/oldest.bin", data, created: Date().addingTimeInterval(-1000))
        let group = try XCTUnwrap(DuplicateFinder.groups(in: [newer, oldest]).first)
        XCTAssertEqual(group.files.map(\.url.lastPathComponent), ["oldest.bin", "newer.bin"])
    }
}

final class DuplicateItemsTests: XCTestCase {
    let home = URL(fileURLWithPath: "/Users/test")

    func dupFile(_ path: String, shared: Bool = false) -> DuplicateFile {
        DuplicateFile(url: URL(fileURLWithPath: path), logicalSize: 5_000_000, allocatedSize: 5_000_000,
                      created: nil, modified: nil, mayShareContent: shared)
    }

    func makeItems() -> [ScanItem] {
        let group = DuplicateGroup(hash: "abc", files: [
            dupFile("/Users/test/Movies/trip.mov"),
            dupFile("/Users/test/Downloads/trip.mov"),
            dupFile("/Users/test/Documents/trip copy.mov"),
            dupFile("/Users/test/Desktop/trip clone.mov", shared: true),
        ])
        return Duplicates.items(for: group, rules: .bundled, homeDirectory: home)
    }

    func testKeptCopyIsLockedAndOthersPointAtIt() {
        let items = makeItems()
        let kept = items[0]
        XCTAssertTrue(kept.isReportOnly)
        XCTAssertTrue(kept.isKeptDuplicate)
        XCTAssertNil(kept.duplicateOf)

        for copy in items.dropFirst() {
            XCTAssertFalse(copy.isReportOnly)
            XCTAssertEqual(copy.duplicateOf, kept.url)
            XCTAssertEqual(copy.duplicateGroup, "abc")
            XCTAssertEqual(copy.category, .duplicates)
        }
        XCTAssertEqual(items[1].tier, .review)
        XCTAssertEqual(items[1].reason, "Same content as ~/Movies/trip.mov.")
        XCTAssertEqual(items[2].tier, .risky) // in Documents
        XCTAssertTrue(items[3].reason.contains("APFS"))
    }

    func testKeepAnotherCopy() {
        let items = makeItems()
        let other = ScanItem(url: URL(fileURLWithPath: "/x"), displayName: "x", category: .caches, size: 1,
                             fileCount: 1, lastModified: nil, tier: .safe, reason: "")
        let swapped = Duplicates.keep(items[1], in: items + [other], rules: .bundled, homeDirectory: home)

        XCTAssertEqual(swapped.count, 5)
        XCTAssertTrue(swapped[1].isKeptDuplicate)
        XCTAssertFalse(swapped[0].isReportOnly)
        XCTAssertEqual(swapped[0].duplicateOf, items[1].url)
        XCTAssertEqual(swapped[0].reason, "Same content as ~/Downloads/trip.mov.")
        XCTAssertEqual(swapped[2].duplicateOf, items[1].url)
        XCTAssertTrue(swapped[3].tags.contains(Duplicates.mayShareTag)) // extra tags survive
        XCTAssertEqual(swapped[4], other)
    }
}

final class HomeFilesDuplicatesTests: XCTestCase {
    func testDuplicatesAreFoundAndNotListedTwice() async throws {
        let fixture = try Fixture()
        try fixture.file("Movies/clip.mov", bytes: 1_500_000, fill: 0x51, in: fixture.home)
        try fixture.file("Downloads/clip.mov", bytes: 1_500_000, fill: 0x51, in: fixture.home)
        try fixture.file("Downloads/small-a.txt", bytes: 500_000, fill: 0x52, in: fixture.home) // under 1 MB
        try fixture.file("Downloads/small-b.txt", bytes: 500_000, fill: 0x52, in: fixture.home)
        let repo = try fixture.directory("Code/app", in: fixture.home)
        try fixture.directory(".git", in: repo)
        try fixture.file("clip.mov", bytes: 1_500_000, fill: 0x51, in: repo) // inside a repo: ignored

        let thresholds = ScanThresholds(largeFileBytes: 1_000_000)
        let items = try await HomeFilesProvider().scan(context: fixture.context(thresholds: thresholds))

        let duplicates = items.filter { $0.category == .duplicates }
        XCTAssertEqual(duplicates.count, 2)
        XCTAssertEqual(duplicates.filter(\.isKeptDuplicate).count, 1)
        XCTAssertTrue(items.filter { $0.category == .largeOldFiles }.isEmpty, "copies are listed only once")
    }
}

final class DuplicateCleaningTests: XCTestCase {
    func testCopyIsOnlyTrashedWhileKeptCopyIsIntact() async throws {
        let fixture = try Fixture()
        let kept = try fixture.file("Movies/a.mov", bytes: 20_000, in: fixture.home)
        let copy = try fixture.file("Downloads/a.mov", bytes: 20_000, in: fixture.home)
        let orphan = try fixture.file("Downloads/b.mov", bytes: 20_000, in: fixture.home)
        let trasher = FakeTrasher()
        let cleaner = Cleaner(neverTouch: NeverTouchList(homeDirectory: fixture.home), trasher: trasher)

        func item(_ url: URL, of original: URL) -> ScanItem {
            ScanItem(url: url, displayName: url.lastPathComponent, category: .duplicates, size: 1,
                     fileCount: 1, lastModified: nil, tier: .review, reason: "",
                     duplicateGroup: "h", duplicateOf: original)
        }

        let outcome = await cleaner.clean([
            item(copy, of: kept),
            item(orphan, of: fixture.home.appending(path: "Movies/gone.mov")),
            item(kept, of: kept), // pointing at itself is never allowed
        ])
        XCTAssertEqual(trasher.trashed, [copy])
        XCTAssertEqual(outcome.failures.count, 2)
        XCTAssertTrue(outcome.failures.allSatisfy { $0.message == CleanError.keptCopyMissing.errorDescription })
    }
}
