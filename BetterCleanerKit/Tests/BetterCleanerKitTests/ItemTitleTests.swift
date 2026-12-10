import XCTest
@testable import BetterCleanerKit

final class ItemTitleTests: XCTestCase {
    private func item(_ name: String, owner: String?) -> ScanItem {
        ScanItem(url: URL(fileURLWithPath: "/tmp/\(name)"), displayName: name, category: .caches,
                 size: 1, fileCount: 1, lastModified: nil, tier: .safe, reason: "", ownerBundleID: owner)
    }

    func testBundleIDFolderShowsAppName() {
        XCTAssertEqual(item("com.apple.Safari", owner: "com.apple.Safari").title(appName: "Safari"), "Safari")
        XCTAssertEqual(item("com.Apple.safari", owner: "com.apple.Safari").title(appName: "Safari"), "Safari")
    }

    /// Regression: every Developer Junk row read "Xcode", because any item owned by an app showed
    /// the app's name instead of its own ("iOS 27.2.1 (24B156)", "MyApp (DerivedData)").
    func testOwnNameKeptWhenItIsNotTheBundleID() {
        let xcode = "com.apple.dt.Xcode"
        XCTAssertEqual(item("iPhone17,1 27.2.1 (24B156)", owner: xcode).title(appName: "Xcode"), "iPhone17,1 27.2.1 (24B156)")
        XCTAssertEqual(item("MyApp (DerivedData)", owner: xcode).title(appName: "Xcode"), "MyApp (DerivedData)")
    }

    func testNoAppNameOrOwnerKeepsOwnName() {
        XCTAssertEqual(item("com.docker.docker", owner: "com.docker.docker").title(appName: nil), "com.docker.docker")
        XCTAssertEqual(item("Homebrew cache", owner: nil).title(appName: "Anything"), "Homebrew cache")
    }
}
