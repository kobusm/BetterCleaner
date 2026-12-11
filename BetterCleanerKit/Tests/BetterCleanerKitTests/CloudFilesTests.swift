import XCTest
@testable import BetterCleanerKit

/// Real online-only files need a File Provider (iCloud Drive), which a hermetic test can't set
/// up, so these cover the flag check and the download policy.
final class CloudFilesTests: XCTestCase {
    func testDatalessFlagIsOnlineOnly() {
        XCTAssertTrue(CloudFiles.isOnlineOnly(flags: UInt32(SF_DATALESS)))
        XCTAssertTrue(CloudFiles.isOnlineOnly(flags: UInt32(SF_DATALESS) | UInt32(UF_HIDDEN)))
        XCTAssertFalse(CloudFiles.isOnlineOnly(flags: 0))
        XCTAssertFalse(CloudFiles.isOnlineOnly(flags: UInt32(UF_HIDDEN)))
    }

    func testLocalAndMissingFilesAreNotOnlineOnly() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "CloudFilesTests-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "local.bin")
        try Data(repeating: 7, count: 4096).write(to: file)

        XCTAssertFalse(CloudFiles.isOnlineOnly(file))
        XCTAssertFalse(CloudFiles.isOnlineOnly(dir))
        XCTAssertFalse(CloudFiles.isOnlineOnly(dir.appending(path: "missing")))
    }

    /// Regression: a full scan could wait forever on an iCloud download while hashing an
    /// online-only file for duplicates. Starting a scan must switch downloads off.
    func testScanSwitchesDownloadsOff() {
        _ = DiskScanner(providers: []).scan(context: .live())
        XCTAssertTrue(CloudFiles.downloadsPrevented)
        XCTAssertTrue(CloudFiles.preventDownloads(), "setting it again is fine")
    }
}
