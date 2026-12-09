import XCTest
@testable import BetterCleanerKit
@testable import BetterCleanerShared

final class NeverTouchListTests: XCTestCase {
    var fixture: Fixture!
    var list: NeverTouchList!

    override func setUpWithError() throws {
        fixture = try Fixture()
        list = NeverTouchList(homeDirectory: fixture.home, temporaryDirectory: fixture.tmp)
    }

    func testOrdinaryCacheFolderIsAllowed() throws {
        let cache = try fixture.directory("Library/Caches/com.example.App", in: fixture.home)
        XCTAssertFalse(list.isProtected(cache))
    }

    func testProtectedTreesAndTheirContents() {
        for relative in ["Library/Keychains", "Library/Keychains/login.keychain-db",
                         ".ssh/id_ed25519", "Library/Mobile Documents/com~apple~CloudDocs/a.txt",
                         "Library/Mail/V10", "Library/Messages/chat.db"] {
            XCTAssertTrue(list.isProtected(fixture.home.appending(path: relative)), relative)
        }
    }

    func testAncestorsOfProtectedTreesAreProtected() {
        XCTAssertTrue(list.isProtected(fixture.home))
        XCTAssertTrue(list.isProtected(fixture.home.appending(path: "Library")))
        XCTAssertTrue(list.isProtected(fixture.home.appending(path: "Music")))
    }

    func testStructuralFoldersThemselvesAreProtected() {
        XCTAssertTrue(list.isProtected(fixture.home.appending(path: "Library/Caches")))
        XCTAssertTrue(list.isProtected(fixture.home.appending(path: "Downloads")))
        XCTAssertTrue(list.isProtected(fixture.tmp))
        XCTAssertTrue(list.isProtected(URL(fileURLWithPath: "/")))
        XCTAssertTrue(list.isProtected(URL(fileURLWithPath: "/Applications")))
    }

    func testLibraryBundlesAnywhereAreProtected() {
        XCTAssertTrue(list.isProtected(fixture.home.appending(path: "Downloads/Old Photos Library.photoslibrary")))
        XCTAssertTrue(list.isProtected(fixture.tmp.appending(path: "x/My.musiclibrary/db")))
    }

    func testSystemPathsAreProtected() {
        XCTAssertTrue(list.isProtected(URL(fileURLWithPath: "/System/Library/Caches/foo")))
        XCTAssertTrue(list.isProtected(URL(fileURLWithPath: "/usr/lib/libz.dylib")))
    }

    func testComparisonIsCaseInsensitive() {
        XCTAssertTrue(list.isProtected(fixture.home.appending(path: "library/KEYCHAINS")))
        XCTAssertTrue(list.isProtected(URL(fileURLWithPath: "/system/library")))
    }

    func testGitRepositoriesAreProtected() throws {
        let repo = try fixture.directory("Library/Caches/some-tool/checkout", in: fixture.home)
        try fixture.directory(".git", in: repo)
        try fixture.file("src/main.swift", in: repo)

        XCTAssertTrue(list.isProtected(repo))
        XCTAssertTrue(list.isProtected(repo.appending(path: "src/main.swift")))
        XCTAssertTrue(list.isProtected(repo.appending(path: ".git/config")))
    }

    func testGitRepoAtHomeDoesNotProtectEverything() throws {
        try fixture.directory(".git", in: fixture.home)
        let cache = try fixture.directory("Library/Caches/com.example.App", in: fixture.home)
        XCTAssertFalse(list.isProtected(cache))
    }

    func testAdditionalPaths() throws {
        let extra = try fixture.directory("Library/Caches/com.keep.me", in: fixture.home)
        let custom = NeverTouchList(homeDirectory: fixture.home, additionalProtectedPaths: [extra])
        XCTAssertTrue(custom.isProtected(extra.appending(path: "file")))
    }
}
