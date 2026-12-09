import XCTest
@testable import BetterCleanerKit
@testable import BetterCleanerShared

final class RuleEngineTests: XCTestCase {
    let home = URL(fileURLWithPath: "/Users/test")

    func classify(_ path: String, _ category: CleanupCategory, days: Int? = nil,
                  engine: RuleEngine = .bundled) -> Classification {
        engine.classify(
            ScanCandidate(url: URL(fileURLWithPath: path), category: category, ageDays: days),
            homeDirectory: home
        )
    }

    func testBundledTableLoads() {
        XCTAssertFalse(RuleEngine.bundled.rules.isEmpty)
        let ids = RuleEngine.bundled.rules.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "rule ids must be unique")
    }

    func testEveryCategoryHasACatchAllRule() {
        for category in CleanupCategory.allCases {
            let result = classify("/x/some-unknown-item", category)
            XCTAssertNotNil(result.ruleID, "no catch-all rule for \(category)")
        }
    }

    func testBundledCacheRules() {
        XCTAssertEqual(classify("/Users/test/Library/Caches/com.example.App", .caches).tier, .safe)
        XCTAssertEqual(classify("/Users/test/Library/Caches/com.apple.Music", .caches).ruleID, "caches.apple")
        XCTAssertEqual(classify("/Users/test/Library/Caches/CloudKit", .caches).ruleID,
                       "caches.apple-account-services")
    }

    func testBundledLogAndTempRules() {
        XCTAssertEqual(classify("/Users/test/Library/Logs/DiagnosticReports", .logs).ruleID, "logs.crash-reports")
        let temp = classify("/var/folders/x/T/blob", .temporaryFiles, days: 12)
        XCTAssertEqual(temp.tier, .safe)
        XCTAssertEqual(temp.reason, "Temporary item, untouched for 12 days.")
    }

    func testFirstMatchWinsAndConditionsCombine() {
        let engine = RuleEngine(rules: [
            RiskRule(id: "dmg-in-downloads", extensions: ["DMG"], pathGlobs: ["~/Downloads/*"],
                     tier: .review, reason: "{name} is an installer"),
            RiskRule(id: "any-dmg", extensions: ["dmg"], tier: .risky, reason: "dmg"),
        ])
        let inDownloads = classify("/Users/test/Downloads/Foo.dmg", .caches, engine: engine)
        XCTAssertEqual(inDownloads.ruleID, "dmg-in-downloads")
        XCTAssertEqual(inDownloads.reason, "Foo.dmg is an installer")
        XCTAssertEqual(classify("/Users/test/Desktop/Foo.dmg", .caches, engine: engine).ruleID, "any-dmg")
    }

    func testNoMatchFallsBackToReview() {
        let engine = RuleEngine(rules: [RiskRule(id: "logs-only", categories: [.logs], tier: .safe, reason: "")])
        XCTAssertEqual(classify("/x", .caches, engine: engine), RuleEngine.fallback)
    }

    func testDecodingRejectsUnknownTier() {
        let json = #"{"version":1,"rules":[{"id":"x","tier":"yolo","reason":""}]}"#
        XCTAssertThrowsError(try RuleEngine(jsonData: Data(json.utf8)))
    }
}

final class ExclusionListTests: XCTestCase {
    func testExcludesPathItsContentsAndItsParents() throws {
        let fixture = try Fixture()
        let keep = try fixture.directory("Library/Caches/com.foo/keep", in: fixture.home)
        let list = ExclusionList(urls: [keep])

        XCTAssertTrue(list.isExcluded(keep))
        XCTAssertTrue(list.isExcluded(keep.appending(path: "a.bin")))
        XCTAssertTrue(list.isExcluded(keep.deletingLastPathComponent())) // com.foo contains it
        XCTAssertFalse(list.isExcluded(fixture.home.appending(path: "Library/Caches/com.bar")))
        XCTAssertFalse(list.isExcluded(fixture.home.appending(path: "Library/Caches/com.foo-other")))
    }

    func testProvidersSkipExcludedItems() async throws {
        let fixture = try Fixture()
        let caches = try fixture.directory("Library/Caches", in: fixture.home)
        let excluded = try fixture.file("com.keep/x", in: caches).deletingLastPathComponent()
        try fixture.file("com.clean/x", in: caches)

        var context = fixture.context()
        context.exclusions = ExclusionList(urls: [excluded])
        let items = try await UserCachesProvider().scan(context: context)
        XCTAssertEqual(items.map(\.displayName), ["com.clean"])
    }
}

final class RunningAppsTests: XCTestCase {
    func item(owner: String?) -> ScanItem {
        ScanItem(url: URL(fileURLWithPath: "/x"), displayName: "x", category: .caches, size: 1,
                 fileCount: 1, lastModified: nil, tier: .safe, reason: "", ownerBundleID: owner)
    }

    func testMatching() {
        let running = RunningApps(["com.apple.Safari": "Safari", "com.google.Chrome.helper": "Chrome Helper"])
        XCTAssertEqual(running.blockingApp(for: item(owner: "com.apple.safari")), "Safari")
        XCTAssertEqual(running.blockingApp(for: item(owner: "com.apple.Safari.SafeBrowsing")), "Safari")
        XCTAssertEqual(running.blockingApp(for: item(owner: "com.google.Chrome")), "Chrome Helper")
        XCTAssertNil(running.blockingApp(for: item(owner: "com.apple.SafariTechnologyPreview")))
        XCTAssertNil(running.blockingApp(for: item(owner: nil)))
        XCTAssertNil(RunningApps.none.blockingApp(for: item(owner: "com.apple.Safari")))
    }
}

final class CleanerGuardTests: XCTestCase {
    func testRefusesExcludedAndRunningAppItems() async throws {
        let fixture = try Fixture()
        let excluded = try fixture.directory("Library/Caches/com.keep", in: fixture.home)
        let running = try fixture.directory("Library/Caches/com.running.App", in: fixture.home)
        let free = try fixture.directory("Library/Caches/com.free", in: fixture.home)
        let trasher = FakeTrasher()
        let cleaner = Cleaner(
            neverTouch: NeverTouchList(homeDirectory: fixture.home),
            exclusions: ExclusionList(urls: [excluded]),
            runningApps: { RunningApps(["com.running.App": "Running"]) },
            trasher: trasher
        )
        func item(_ url: URL) -> ScanItem {
            ScanItem(url: url, displayName: url.lastPathComponent, category: .caches, size: 1,
                     fileCount: 1, lastModified: nil, tier: .safe, reason: "",
                     ownerBundleID: url.lastPathComponent)
        }

        let outcome = await cleaner.clean([item(excluded), item(running), item(free)])
        XCTAssertEqual(trasher.trashed, [free])
        XCTAssertEqual(outcome.failures.map(\.message), [
            CleanError.excluded.errorDescription!,
            CleanError.appRunning("Running").errorDescription!,
        ])
    }
}
