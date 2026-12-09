import XCTest
@testable import BetterCleanerKit
@testable import BetterCleanerShared

final class LeftoverNameTests: XCTestCase {
    func id(_ name: String) -> String? { AppInventory.bundleID(fromLeftoverName: name) }

    func testBundleIDsFromFileNames() {
        XCTAssertEqual(id("com.foo.App.plist"), "com.foo.App")
        XCTAssertEqual(id("com.foo.App.savedState"), "com.foo.App")
        XCTAssertEqual(id("com.foo.app.binarycookies"), "com.foo.app")
        XCTAssertEqual(id("com.foo.App.0A1B2C3D-1111-2222-3333-444455556666.plist"), "com.foo.App")
        XCTAssertEqual(id("group.com.foo.shared"), "com.foo.shared")
        XCTAssertEqual(id("ABCDE12345.com.foo.app"), "com.foo.app")
        XCTAssertEqual(id("io.foo"), "io.foo")
    }

    func testNamesThatAreNotBundleIDs() {
        XCTAssertNil(id("Google"))
        XCTAssertNil(id("zoom.us"))
        XCTAssertNil(id("UBF8T346G9.Office"))  // team-shared, owner unknowable
        XCTAssertNil(id(".GlobalPreferences.plist"))
        XCTAssertNil(id("loginwindow.plist"))
        XCTAssertNil(id("My App.plist"))
    }
}

final class AppInventoryTests: XCTestCase {
    let inventory = AppInventory(
        apps: [
            InstalledApp(url: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
                         bundleID: "com.google.Chrome", name: "Google Chrome"),
            InstalledApp(url: URL(fileURLWithPath: "/Applications/zoom.us.app"),
                         bundleID: "us.zoom.xos", name: "zoom.us"),
        ],
        locator: FixedAppLocator(["com.elsewhere.App"])
    )

    func testOwnsBundleID() {
        XCTAssertTrue(inventory.ownsBundleID("com.google.Chrome"))
        XCTAssertTrue(inventory.ownsBundleID("COM.GOOGLE.CHROME"))
        XCTAssertTrue(inventory.ownsBundleID("com.google.Chrome.helper"))
        XCTAssertFalse(inventory.ownsBundleID("com.google.Keystone"))
        XCTAssertTrue(inventory.ownsBundleID("com.google.Keystone", vendorCounts: true))
        XCTAssertTrue(inventory.ownsBundleID("com.apple.anything"))
        XCTAssertTrue(inventory.ownsBundleID("com.elsewhere.App"))
        XCTAssertFalse(inventory.ownsBundleID("com.gone.App"))
    }

    func testOwnsName() {
        XCTAssertTrue(inventory.ownsName("Google"))
        XCTAssertTrue(inventory.ownsName("Google Chrome"))
        XCTAssertTrue(inventory.ownsName("zoom.us"))
        XCTAssertTrue(inventory.ownsName("CrashReporter"))  // macOS
        XCTAssertTrue(inventory.ownsName("ab"))             // too short to judge
        XCTAssertFalse(inventory.ownsName("Slack"))
    }

    func testAppleAppsAreApple() {
        XCTAssertTrue(InstalledApp(url: URL(fileURLWithPath: "/System/Applications/Notes.app"),
                                   bundleID: "com.apple.Notes", name: "Notes").isApple)
        XCTAssertFalse(inventory.apps[0].isApple)
    }

    func testScanFindsAppsOneLevelDeep() throws {
        let fixture = try Fixture()
        try fixture.app("Top", bundleID: "com.example.top")
        try fixture.app("Nested", bundleID: "com.example.nested",
                        in: fixture.applications.appending(path: "Utilities"))
        let found = AppInventory.scan([fixture.applications])
        XCTAssertEqual(Set(found.apps.map(\.name)), ["Top", "Nested"])
        XCTAssertEqual(found.apps.first { $0.name == "Top" }?.version, "1.0")
    }
}

final class AppLeftoversProviderTests: XCTestCase {
    func testFindsOnlyUnownedUntouchedLeftovers() async throws {
        let fixture = try Fixture()
        try fixture.app("Google Chrome", bundleID: "com.google.Chrome")
        let library = try fixture.directory("Library", in: fixture.home)
        // Owned:
        try fixture.file("Application Support/Google/x", in: library)
        try fixture.file("Preferences/com.google.Chrome.plist", in: library)
        try fixture.file("Group Containers/group.com.google.shared/x", in: library)
        try fixture.file("LaunchAgents/com.google.keystone.agent.plist", in: library)
        try fixture.file("Preferences/com.elsewhere.App.plist", in: library)   // Launch Services knows it
        try fixture.file("Preferences/com.bettercleaner.app.plist", in: library) // ourselves
        try fixture.file("Application Support/CrashReporter/x", in: library)    // macOS
        // Leftovers:
        try fixture.file("Application Support/Slack/x", in: library)
        try fixture.file("Application Support/com.gone.App/x", in: library)
        try fixture.file("Preferences/com.gone.App.plist", in: library)
        try fixture.file("Containers/com.gone.App/Data/x", in: library)
        try fixture.file("Saved Application State/com.gone.App.savedState/x", in: library)
        try fixture.file("LaunchDaemons/com.gone.helper.plist", in: fixture.systemLibrary)
        // Caches have their own category:
        try fixture.file("Caches/com.gone.App/x", in: library)

        func scan(now: Date) async throws -> [ScanItem] {
            try await AppLeftoversProvider().scan(context: fixture.context(
                now: now, ignoring: ["com.bettercleaner.app"], installedElsewhere: ["com.elsewhere.App"]
            ))
        }

        let recent = try await scan(now: Date())
        XCTAssertTrue(recent.isEmpty, "recently changed files still have an owner")

        let items = try await scan(now: Date().addingTimeInterval(60 * 86_400))
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.displayName, $0) })
        XCTAssertEqual(Set(byName.keys), [
            "Slack — Application Support",
            "com.gone.App — Application Support",
            "com.gone.App — Preferences",
            "com.gone.App — Container",
            "com.gone.App — Saved window state",
            "com.gone.helper — Launch daemon",
        ])
        XCTAssertEqual(byName["Slack — Application Support"]?.tier, .risky)
        XCTAssertEqual(byName["com.gone.helper — Launch daemon"]?.tier, .risky)
        XCTAssertEqual(byName["com.gone.App — Preferences"]?.tier, .review)
        XCTAssertEqual(byName["com.gone.App — Preferences"]?.ownerBundleID, "com.gone.App")
        XCTAssertEqual(byName["com.gone.App — Container"]?.reason,
                       "Container for com.gone.App, which isn't installed and hasn't used it for a while.")
    }
}

final class AppUninstallerTests: XCTestCase {
    func testPlanIncludesAppAndFilesTiedToIt() async throws {
        let fixture = try Fixture()
        let appURL = try fixture.app("Notes Pro", bundleID: "com.example.notespro")
        let app = try XCTUnwrap(InstalledApp(bundleAt: appURL))
        let library = try fixture.directory("Library", in: fixture.home)
        try fixture.file("Application Support/com.example.notespro/db", in: library)
        try fixture.file("Caches/com.example.notespro/x", in: library)
        try fixture.file("Preferences/com.example.notespro.plist", in: library)
        try fixture.file("Containers/com.example.notespro.ShareExtension/x", in: library)
        try fixture.file("Group Containers/ABCDE12345.com.example.notespro.shared/x", in: library)
        try fixture.file("Application Support/Notes Pro/x", in: library)
        try fixture.file("Logs/NotesPro/x.log", in: library)
        try fixture.file("LaunchDaemons/com.example.notespro.helper.plist", in: fixture.systemLibrary)
        // Not included:
        try fixture.file("Preferences/com.example.other.plist", in: library)
        try fixture.file("Group Containers/group.com.example.shared/x", in: library)
        try fixture.file("Application Support/Notes/x", in: library)

        let items = try AppUninstaller.plan(for: app, context: fixture.context())
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.displayName, $0) })
        XCTAssertEqual(Set(byName.keys), [
            "Notes Pro.app",
            "com.example.notespro — Application Support",
            "com.example.notespro — Cache",
            "com.example.notespro.plist — Preferences",
            "com.example.notespro.ShareExtension — Container",
            "ABCDE12345.com.example.notespro.shared — Shared container",
            "Notes Pro — Application Support",
            "NotesPro — Logs",
            "com.example.notespro.helper.plist — Launch daemon",
        ])
        XCTAssertEqual(byName["Notes Pro.app"]?.reason, "The app itself.")
        XCTAssertEqual(byName["Notes Pro — Application Support"]?.tier, .risky)
        XCTAssertEqual(byName["com.example.notespro.helper.plist — Launch daemon"]?.tier, .risky)
        XCTAssertEqual(byName["com.example.notespro — Cache"]?.tier, .review)
        XCTAssertTrue(items.allSatisfy { $0.category == .uninstaller && $0.ownerBundleID == "com.example.notespro" })
    }

    func testRefusesAppleAppsAndItself() throws {
        let fixture = try Fixture()
        let notes = InstalledApp(url: URL(fileURLWithPath: "/System/Applications/Notes.app"),
                                 bundleID: "com.apple.Notes", name: "Notes")
        XCTAssertThrowsError(try AppUninstaller.plan(for: notes, context: fixture.context())) {
            XCTAssertEqual($0 as? AppUninstaller.PlanError, .appleApp)
        }
        let selfApp = try XCTUnwrap(InstalledApp(bundleAt: try fixture.app("BetterCleaner", bundleID: "com.bettercleaner.app")))
        XCTAssertThrowsError(try AppUninstaller.plan(
            for: selfApp, context: fixture.context(ignoring: ["com.bettercleaner.app"])
        )) {
            XCTAssertEqual($0 as? AppUninstaller.PlanError, .bettercleaner)
        }
    }
}
