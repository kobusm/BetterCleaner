import XCTest
@testable import BetterCleanerKit
@testable import BetterCleanerShared

final class CleanerTests: XCTestCase {
    var fixture: Fixture!
    var trasher: FakeTrasher!
    var cleaner: Cleaner!

    override func setUpWithError() throws {
        fixture = try Fixture()
        trasher = FakeTrasher()
        cleaner = Cleaner(
            neverTouch: NeverTouchList(homeDirectory: fixture.home, temporaryDirectory: fixture.tmp),
            trasher: trasher
        )
    }

    func item(_ url: URL, size: Int64 = 100) -> ScanItem {
        ScanItem(url: url, displayName: url.lastPathComponent, category: .caches,
                 size: size, fileCount: 1, lastModified: nil, tier: .safe, reason: "")
    }

    func testTrashesValidItems() async throws {
        let a = try fixture.file("Library/Caches/com.a/x", in: fixture.home).deletingLastPathComponent()
        let b = try fixture.file("Library/Caches/com.b/x", in: fixture.home).deletingLastPathComponent()

        let outcome = await cleaner.clean([item(a, size: 100), item(b, size: 250)])
        XCTAssertEqual(trasher.trashed, [a, b])
        XCTAssertEqual(outcome.freedBytes, 350)
        XCTAssertTrue(outcome.failures.isEmpty)
        XCTAssertEqual(outcome.cleaned.first?.trashedURL?.lastPathComponent, "com.a")
    }

    func testRefusesProtectedItemsEvenIfAsked() async throws {
        let keychains = try fixture.directory("Library/Keychains", in: fixture.home)
        let caches = fixture.home.appending(path: "Library/Caches")

        let outcome = await cleaner.clean([item(keychains), item(caches)])
        XCTAssertTrue(trasher.trashed.isEmpty)
        XCTAssertEqual(outcome.failures.count, 2)
        XCTAssertEqual(outcome.freedBytes, 0)
    }

    func testSkipsMissingItems() async throws {
        let gone = fixture.home.appending(path: "Library/Caches/com.gone")
        let outcome = await cleaner.clean([item(gone)])
        XCTAssertTrue(trasher.trashed.isEmpty)
        XCTAssertEqual(outcome.failures.first?.message, CleanError.missing.errorDescription)
    }

    func testRecordsTrashFailures() async throws {
        let a = try fixture.directory("Library/Caches/com.a", in: fixture.home)
        trasher.failWith = CocoaError(.fileWriteNoPermission)
        let outcome = await cleaner.clean([item(a)])
        XCTAssertEqual(outcome.failures.count, 1)
        XCTAssertTrue(outcome.cleaned.isEmpty)
    }

    func testReportsProgress() async throws {
        let a = try fixture.directory("Library/Caches/com.a", in: fixture.home)
        let b = try fixture.directory("Library/Caches/com.b", in: fixture.home)
        let calls = LockedArray()
        _ = await cleaner.clean([item(a), item(b)]) { done, total in calls.append("\(done)/\(total)") }
        XCTAssertEqual(calls.values, ["1/2", "2/2"])
    }
}

final class LockedArray: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    var values: [String] { lock.withLock { storage } }
    func append(_ value: String) { lock.withLock { storage.append(value) } }
}
