import XCTest
@testable import BetterCleanerKit

final class QuickScanTests: XCTestCase {
    func testQuickScanSkipsSlowCategories() {
        let quick = Set(DiskScanner.quick.categories)
        XCTAssertEqual(quick, [.caches, .logs, .temporaryFiles, .developerJunk])
        XCTAssertTrue(quick.isSubset(of: Set(DiskScanner.standard.categories)))
    }

    func testQuickScanFindsCaches() async throws {
        let fixture = try Fixture()
        try fixture.file("Library/Caches/com.example.app/blob", bytes: 20_000, in: fixture.home)
        var found: [ScanItem] = []
        for await event in DiskScanner.quick.scan(context: fixture.context()) {
            if case let .finished(_, items) = event { found += items }
        }
        XCTAssertEqual(found.map(\.displayName), ["com.example.app"])
    }

    private func item(_ name: String, _ size: Int64, _ tier: RiskTier, reportOnly: Bool = false) -> ScanItem {
        ScanItem(url: URL(fileURLWithPath: "/tmp/\(name)"), displayName: name, category: .caches,
                 size: size, fileCount: 1, lastModified: nil, tier: tier, reason: "",
                 isReportOnly: reportOnly)
    }

    func testSummaryTotals() {
        let items = [item("a", 100, .safe), item("b", 50, .review), item("c", 1_000, .safe, reportOnly: true)]
        let summary = ScanSummary(date: Date(), isQuick: true, items: items)
        XCTAssertEqual(summary.reclaimableBytes, 150)
        XCTAssertEqual(summary.safeBytes, 100)

        let after = summary.removing([items[0]])
        XCTAssertEqual(after.reclaimableBytes, 50)
        XCTAssertEqual(after.safeBytes, 0)
        XCTAssertEqual(after.removing(items).reclaimableBytes, 0, "never negative")
    }

    func testSummaryRoundTrips() throws {
        let summary = ScanSummary(date: Date(timeIntervalSince1970: 1_000), isQuick: false,
                                  reclaimableBytes: 5, safeBytes: 3)
        let data = try JSONEncoder().encode(summary)
        XCTAssertEqual(try JSONDecoder().decode(ScanSummary.self, from: data), summary)
    }
}
