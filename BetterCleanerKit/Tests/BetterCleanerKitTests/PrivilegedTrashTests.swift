import XCTest
@testable import BetterCleanerKit
@testable import BetterCleanerShared

/// The helper's own checks, run as the current user against fixture folders standing in for
/// /Library/Caches, /Applications and ~/.Trash.
final class PrivilegedTrashTests: XCTestCase {
    var fixture: Fixture!
    var caches: URL!
    var apps: URL!
    var trash: URL!
    var policy: PrivilegedTrashPolicy!

    override func setUpWithError() throws {
        fixture = try Fixture()
        caches = try fixture.directory("SystemLibrary/Caches")
        apps = try fixture.directory("Applications")
        trash = try fixture.directory(".Trash", in: fixture.home)
        policy = PrivilegedTrashPolicy(callerHome: fixture.home, roots: [
            .init(caches.path),
            .init(apps.path, appsOnly: true),
        ])
    }

    override func tearDown() {
        fixture = nil
    }

    private var mover: PrivilegedTrashMover {
        PrivilegedTrashMover(policy: policy, trashDirectory: trash.path, trashOwner: getuid())
    }

    private func assertRefused(_ path: String, _ expected: PrivilegedTrashError,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try policy.check(path), file: file, line: line) { error in
            XCTAssertEqual(error as? PrivilegedTrashError, expected, file: file, line: line)
        }
    }

    // MARK: Policy

    func testAcceptsItemInsideAllowedFolder() throws {
        let item = try fixture.directory("com.example.app", in: caches)
        let (parent, name) = try policy.check(item.path)
        XCTAssertEqual(name, "com.example.app")
        XCTAssertEqual(parent.lowercased(), PathNormalizer.normalize(caches.path))
    }

    func testRefusesTheAllowedFolderItselfAndOutsidePaths() throws {
        assertRefused(caches.path, .outsideAllowedLocations)
        let elsewhere = try fixture.file("elsewhere.bin", in: fixture.home)
        assertRefused(elsewhere.path, .outsideAllowedLocations)
    }

    func testRefusesRelativeAndDotDotPaths() throws {
        try fixture.directory("a", in: caches)
        assertRefused("relative/path", .invalidPath)
        assertRefused(caches.path + "/a/../../../home", .invalidPath)
        assertRefused(caches.path + "/./a", .invalidPath)
        assertRefused(caches.path + "/a/..", .invalidPath)
    }

    func testSymlinkedParentCannotEscape() throws {
        let outside = try fixture.directory("Secret", in: fixture.home)
        try fixture.file("data.bin", in: outside)
        let link = caches.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        // The parent resolves to ~/Secret, which isn't an allowed folder.
        assertRefused(link.path + "/data.bin", .outsideAllowedLocations)
    }

    func testSymlinkItemItselfIsMovedNotFollowed() throws {
        let outside = try fixture.file("keep.bin", in: fixture.home)
        let link = caches.appending(path: "pointer")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        _ = try mover.move(link.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path), "the target must be untouched")
    }

    func testApplicationsOnlyTakesAppBundles() throws {
        let app = try fixture.app("Tool", bundleID: "com.example.tool")
        let nested = try fixture.app("Other", bundleID: "com.example.other", in: apps.appending(path: "Utilities"))
        let loose = try fixture.file("readme.txt", in: apps)
        XCTAssertNoThrow(try policy.check(app.path))
        XCTAssertNoThrow(try policy.check(nested.path))
        assertRefused(loose.path, .outsideAllowedLocations)
        assertRefused(app.appending(path: "Contents/binary").path, .outsideAllowedLocations)
    }

    func testRefusesMissingItems() {
        assertRefused(caches.path + "/nothing-here", .missing)
        assertRefused(caches.path + "/no-folder/nothing-here", .missing)
    }

    func testRefusesProtectedItems() throws {
        let repo = try fixture.directory("project", in: caches)
        try fixture.directory(".git", in: repo)
        assertRefused(repo.path, .protected)
    }

    // MARK: Mover

    func testMovesIntoTrashWithFinderStyleNames() throws {
        let first = try fixture.file("report.log", bytes: 10, in: caches)
        let destination = try mover.move(first.path)
        XCTAssertEqual(destination, trash.appending(path: "report.log").path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination))

        let second = try fixture.file("report.log", bytes: 20, in: caches)
        let secondDestination = try mover.move(second.path)
        XCTAssertEqual(secondDestination, trash.appending(path: "report 2.log").path)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: destination)).count, 10, "first copy untouched")
    }

    func testMovesFolders() throws {
        let folder = try fixture.directory("com.example.cache", in: caches)
        try fixture.file("a/b.bin", in: folder)
        let destination = try mover.move(folder.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination + "/a/b.bin"))
    }

    func testRefusesTrashOwnedBySomeoneElse() throws {
        let item = try fixture.file("x.bin", in: caches)
        let wrongOwner = PrivilegedTrashMover(policy: policy, trashDirectory: trash.path, trashOwner: getuid() + 1)
        XCTAssertThrowsError(try wrongOwner.move(item.path)) { error in
            XCTAssertEqual(error as? PrivilegedTrashError, .trashUnavailable)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.path))
    }

    func testRefusesSymlinkedTrash() throws {
        let item = try fixture.file("x.bin", in: caches)
        let elsewhere = try fixture.directory("NotTrash", in: fixture.home)
        let fakeTrash = fixture.home.appending(path: "FakeTrash")
        try FileManager.default.createSymbolicLink(at: fakeTrash, withDestinationURL: elsewhere)
        let linked = PrivilegedTrashMover(policy: policy, trashDirectory: fakeTrash.path, trashOwner: getuid())
        XCTAssertThrowsError(try linked.move(item.path)) { error in
            XCTAssertEqual(error as? PrivilegedTrashError, .trashUnavailable)
        }
    }

    func testNameSplitting() {
        XCTAssertTrue(PrivilegedTrashMover.split("Report.pdf") == ("Report", ".pdf"))
        XCTAssertTrue(PrivilegedTrashMover.split("Foo.app") == ("Foo", ".app"))
        XCTAssertTrue(PrivilegedTrashMover.split("README") == ("README", ""))
        XCTAssertTrue(PrivilegedTrashMover.split(".hidden") == (".hidden", ""))
    }

    // MARK: Scanning side

    func testCanCurrentUserMove() throws {
        try XCTSkipIf(getuid() == 0, "root can move anything")
        let writable = try fixture.file("mine.bin", in: fixture.home)
        XCTAssertTrue(FileSystem.canCurrentUserMove(writable))

        let locked = try fixture.directory("Locked", in: fixture.home)
        let inside = try fixture.file("inside.bin", in: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        XCTAssertFalse(FileSystem.canCurrentUserMove(inside))
        XCTAssertFalse(FileSystem.canCurrentUserMove(locked), "moving a folder needs write access to the folder")
    }

    func testSystemFilesProvider() async throws {
        let now = Date()
        let old = now.addingTimeInterval(-10 * 86_400)
        try fixture.directory("com.example.updater", in: caches)
        try fixture.file("com.example.updater/blob", bytes: 50_000, in: caches)
        try fixture.file("DiagnosticReports/a.ips", bytes: 5_000, in: fixture.systemLibrary.appending(path: "Logs"))

        let varLog = fixture.systemVar.appending(path: "log")
        try fixture.file("system.log", bytes: 500_000, in: varLog)
        try fixture.file("system.log.0.gz", bytes: 500_000, in: varLog)
        try fixture.file("wifi.log.1", bytes: 200_000, in: varLog)
        try fixture.file("tiny.log.2.gz", bytes: 1_000, in: varLog)

        let varTmp = fixture.systemVar.appending(path: "tmp")
        let stale = try fixture.file("stale.pkg", bytes: 9_000, in: varTmp)
        try fixture.age(stale, to: old)
        try fixture.file("fresh.tmp", bytes: 9_000, in: varTmp)

        let items = try await SystemFilesProvider().scan(context: fixture.context(now: now))
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.url.lastPathComponent, $0) })

        XCTAssertEqual(Set(byName.keys),
                       ["com.example.updater", "DiagnosticReports", "system.log.0.gz", "wifi.log.1", "stale.pkg"])
        XCTAssertEqual(byName["com.example.updater"]?.category, .caches)
        XCTAssertEqual(byName["com.example.updater"]?.tier, .review)
        XCTAssertEqual(byName["DiagnosticReports"]?.displayName, "System Crash Reports")
        XCTAssertEqual(byName["DiagnosticReports"]?.tier, .safe)
        XCTAssertEqual(byName["system.log.0.gz"]?.category, .logs)
        XCTAssertEqual(byName["stale.pkg"]?.category, .temporaryFiles)
        XCTAssertEqual(byName["stale.pkg"]?.reason.contains("10 days"), true)
        XCTAssertTrue(items.allSatisfy { $0.tags.contains(SystemFilesProvider.systemTag) })
        // Fixture files belong to the current user, so no helper is needed for them.
        XCTAssertTrue(items.allSatisfy { !$0.needsAdmin })
    }

    func testRotatedLogNames() {
        XCTAssertTrue(SystemFilesProvider.isRotatedLog("system.log.0.gz"))
        XCTAssertTrue(SystemFilesProvider.isRotatedLog("install.log.3"))
        XCTAssertTrue(SystemFilesProvider.isRotatedLog("wifi.log.bz2"))
        XCTAssertFalse(SystemFilesProvider.isRotatedLog("system.log"))
        XCTAssertFalse(SystemFilesProvider.isRotatedLog("asl"))
        XCTAssertFalse(SystemFilesProvider.isRotatedLog("123"))
    }

    func testCodeSigningRequirementRejectsOddTeamIDs() {
        XCTAssertNotNil(CodeSigning.requirement(identifier: "com.bettercleaner.app", team: "ABCDE12345"))
        XCTAssertNil(CodeSigning.requirement(identifier: "com.bettercleaner.app", team: "abc\" or true"))
        XCTAssertNil(CodeSigning.requirement(identifier: "com.bettercleaner.app", team: ""))
    }
}
