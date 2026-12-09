import XCTest
@testable import BetterCleanerKit
@testable import BetterCleanerShared

/// Small thresholds so tests can use small files.
private let testThresholds = ScanThresholds(
    largeFileBytes: 1_000_000,
    oldFileAge: 365 * 86_400,
    oldFileMinimumBytes: 100_000,
    nodeModulesAge: 90 * 86_400
)
private let day: TimeInterval = 86_400

final class HomeFilesProviderTests: XCTestCase {
    var fixture: Fixture!

    override func setUpWithError() throws { fixture = try Fixture() }

    func scan(now: Date = Date(), lastUsed: [String: Date] = [:],
              exclusions: [URL] = []) async throws -> [ScanItem] {
        var context = fixture.context(now: now, thresholds: testThresholds, lastUsed: lastUsed)
        context.exclusions = ExclusionList(urls: exclusions)
        return try await HomeFilesProvider().scan(context: context)
    }

    func names(_ items: [ScanItem], _ category: CleanupCategory) -> Set<String> {
        Set(items.filter { $0.category == category }.map(\.displayName))
    }

    func testInstallers() async throws {
        try fixture.file("Downloads/App.dmg", in: fixture.home)
        try fixture.file("Desktop/Tool.pkg", in: fixture.home)
        try fixture.file("Downloads/MyApp-Setup.zip", in: fixture.home)
        try fixture.file("Downloads/photos.zip", in: fixture.home) // not an installer
        try fixture.file("Documents/Archive/Old.dmg", in: fixture.home)
        try fixture.file("Install macOS Sonoma.app/Contents/Info.plist", in: fixture.applications)

        let items = try await scan()
        XCTAssertEqual(names(items, .installers),
                       ["App.dmg", "Tool.pkg", "MyApp-Setup.zip", "Old.dmg", "Install macOS Sonoma"])
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.displayName, $0) })
        XCTAssertEqual(byName["App.dmg"]?.tier, .review)
        XCTAssertEqual(byName["Old.dmg"]?.tier, .risky)
        XCTAssertEqual(byName["Install macOS Sonoma"]?.tier, .review)
    }

    func testLargeFiles() async throws {
        try fixture.file("Movies/big.mov", bytes: 1_500_000, in: fixture.home)
        try fixture.file("Movies/small.mov", bytes: 200_000, in: fixture.home)
        try fixture.file("Documents/big.psd", bytes: 1_500_000, fill: 0x42, in: fixture.home) // not a duplicate of big.mov

        let items = try await scan()
        XCTAssertEqual(names(items, .largeOldFiles), ["big.mov", "big.psd"])
        let psd = items.first { $0.displayName == "big.psd" }
        XCTAssertEqual(psd?.tier, .risky)
        XCTAssertTrue(psd?.reason.hasPrefix("Large file in Documents") == true)
    }

    func testOldFilesUseTheNewestOfOpenedChangedAdded() async throws {
        try fixture.file("Movies/forgotten.mov", bytes: 200_000, in: fixture.home)
        try fixture.file("Movies/watched.mov", bytes: 200_000, in: fixture.home)
        try fixture.file("Movies/tiny.txt", bytes: 1000, in: fixture.home)
        let later = Date().addingTimeInterval(400 * day) // everything on disk is 400 days old then

        let items = try await scan(now: later, lastUsed: ["watched.mov": later.addingTimeInterval(-day)])
        XCTAssertEqual(names(items, .largeOldFiles), ["forgotten.mov"])
        XCTAssertTrue(items.first?.reason.contains("400 days") == true)
    }

    func testSkipsLibraryHiddenAndRepositoryFiles() async throws {
        try fixture.file("Library/Big/blob", bytes: 1_500_000, in: fixture.home)
        try fixture.file(".hidden/blob", bytes: 1_500_000, in: fixture.home)
        try fixture.file("Downloads/.secret.dmg", in: fixture.home)
        let repo = try fixture.directory("Code/app", in: fixture.home)
        try fixture.directory(".git", in: repo)
        try fixture.file("assets/video.mov", bytes: 1_500_000, in: repo)
        try fixture.file("release/App.dmg", in: repo)

        let items = try await scan()
        XCTAssertTrue(items.isEmpty, "\(items.map(\.url.path))")
    }

    func testProtectedAndExcludedLocations() async throws {
        try fixture.file("Music/Music/Library.blob", bytes: 1_500_000, in: fixture.home)
        try fixture.file("Music/Stems/mix.wav", bytes: 1_500_000, in: fixture.home) // ~/Music itself is walkable
        try fixture.file("Pictures/Photos Library.photoslibrary/db", bytes: 1_500_000, in: fixture.home)
        let keep = try fixture.file("Downloads/keep.dmg", in: fixture.home)
        try fixture.file("Downloads/other.dmg", in: fixture.home)
        let keepFolder = try fixture.directory("Downloads/Keep", in: fixture.home)
        try fixture.file("inner.dmg", in: keepFolder)

        let items = try await scan(exclusions: [keep, keepFolder])
        XCTAssertEqual(Set(items.map(\.displayName)), ["mix.wav", "other.dmg"])
    }

    func testNodeModulesOfStaleProjects() async throws {
        let repo = try fixture.directory("Code/web", in: fixture.home)
        try fixture.directory(".git", in: repo)
        try fixture.file("package.json", in: repo)
        try fixture.file("node_modules/left-pad/index.js", bytes: 50_000, in: repo)
        let noPackageJSON = try fixture.directory("Code/stray", in: fixture.home)
        try fixture.file("node_modules/x/index.js", in: noPackageJSON)

        let fresh = try await scan()
        XCTAssertTrue(names(fresh, .developerJunk).isEmpty)

        let stale = try await scan(now: Date().addingTimeInterval(200 * day))
        XCTAssertEqual(names(stale, .developerJunk), ["web › node_modules"])
        XCTAssertEqual(stale.first?.tier, .review)
        XCTAssertTrue(stale.first?.reason.contains("200 days") == true)
    }

    func testProjectActivityIgnoresNodeModules() throws {
        let project = try fixture.directory("p", in: fixture.home)
        try fixture.file("package.json", in: project)
        try fixture.age(project, to: Date().addingTimeInterval(-100 * day))
        try fixture.file("node_modules/a/b.js", in: project) // fresh, but ignored
        let activity = try XCTUnwrap(HomeFilesProvider.projectActivityDate(project))
        XCTAssertLessThan(activity, Date().addingTimeInterval(-99 * day))
    }
}

final class DeveloperJunkProviderTests: XCTestCase {
    func testFixedLocations() async throws {
        let fixture = try Fixture()
        let dev = try fixture.directory("Library/Developer", in: fixture.home)
        try fixture.file("Xcode/DerivedData/MyApp-bxkdmqowpgsrafhcxuzhrxjxhtbh/Build/x", in: dev)
        try fixture.file("Xcode/Archives/2024-01-01/MyApp 1.0.xcarchive/Info.plist", in: dev)
        try fixture.file("Xcode/iOS DeviceSupport/17.2 (21C62)/Symbols/x", in: dev)
        try fixture.file("Library/Caches/Homebrew/downloads/x.tar.gz", in: fixture.home)
        try fixture.file(".npm/_cacache/index", in: fixture.home)
        try fixture.file("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", in: fixture.home)

        let items = try await DeveloperJunkProvider().scan(context: fixture.context())
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.displayName, $0) })

        XCTAssertEqual(Set(byName.keys), [
            "MyApp (DerivedData)", "MyApp 1.0", "iOS 17.2 (21C62)",
            "Homebrew cache", "npm cache", "Docker disk image",
        ])
        XCTAssertEqual(byName["MyApp (DerivedData)"]?.tier, .safe)
        XCTAssertEqual(byName["MyApp (DerivedData)"]?.ownerBundleID, "com.apple.dt.Xcode")
        XCTAssertEqual(byName["MyApp 1.0"]?.tier, .review)
        XCTAssertEqual(byName["iOS 17.2 (21C62)"]?.tier, .review)
        XCTAssertEqual(byName["Homebrew cache"]?.tier, .safe)
        XCTAssertEqual(byName["npm cache"]?.reason, "npm download cache. Packages are downloaded again when needed.")
        XCTAssertEqual(byName["Docker disk image"]?.isReportOnly, true)
        XCTAssertTrue(items.filter { $0.displayName != "Docker disk image" }.allSatisfy { !$0.isReportOnly })
    }

    func testUnavailableSimulatorsOnlyInsideDevicesFolder() async throws {
        let fixture = try Fixture()
        let devices = try fixture.directory("Library/Developer/CoreSimulator/Devices", in: fixture.home)
        let gone = try fixture.file("AAAA/data/x", in: devices).deletingLastPathComponent().deletingLastPathComponent()
        let ok = try fixture.file("BBBB/data/x", in: devices).deletingLastPathComponent().deletingLastPathComponent()
        let elsewhere = try fixture.file("Elsewhere/CCCC/data/x", in: fixture.root)
            .deletingLastPathComponent().deletingLastPathComponent()

        let context = fixture.context(simulators: [
            SimulatorDevice(name: "iPhone 14", runtime: "iOS 16.4", deviceDirectory: gone, isAvailable: false),
            SimulatorDevice(name: "iPhone 15", runtime: "iOS 17.2", deviceDirectory: ok, isAvailable: true),
            SimulatorDevice(name: "Rogue", runtime: "iOS 1.0", deviceDirectory: elsewhere, isAvailable: false),
        ])
        let items = try await DeveloperJunkProvider().scan(context: context)
        XCTAssertEqual(items.map(\.displayName), ["iPhone 14 (iOS 16.4)"])
        XCTAssertEqual(items.first?.tier, .safe)
    }

    func testCachesProviderLeavesPackageCachesToDeveloperJunk() {
        XCTAssertTrue(DeveloperJunkProvider.claimedCacheFolderNames.isSuperset(of: ["Homebrew", "pip", "Yarn"]))
        XCTAssertFalse(DeveloperJunkProvider.claimedCacheFolderNames.contains("_cacache"))
    }

    func testStripHashSuffix() {
        XCTAssertEqual(DeveloperJunkProvider.stripHashSuffix("MyApp-bxkdmqowpgsrafhcxuzhrxjxhtbh"), "MyApp")
        XCTAssertEqual(DeveloperJunkProvider.stripHashSuffix("My-App-bxkdmqowpgsrafhcxuzhrxjxhtbh"), "My-App")
        XCTAssertEqual(DeveloperJunkProvider.stripHashSuffix("Some-Folder"), "Some-Folder")
    }

    func testSimctlParsing() {
        let json = """
        {"devices": {
          "com.apple.CoreSimulator.SimRuntime.iOS-16-4": [
            {"name": "iPhone 14", "dataPath": "/Users/me/Library/Developer/CoreSimulator/Devices/AAAA/data",
             "isAvailable": false, "udid": "AAAA"}
          ],
          "com.apple.CoreSimulator.SimRuntime.watchOS-10-0": [
            {"name": "Watch", "dataPath": "/x/BBBB/data", "isAvailable": true}
          ]
        }}
        """
        let devices = SimctlSimulatorListing.parse(Data(json.utf8)).sorted { $0.name < $1.name }
        XCTAssertEqual(devices.map(\.name), ["Watch", "iPhone 14"].sorted())
        let iphone = devices.first { $0.name == "iPhone 14" }
        XCTAssertEqual(iphone?.runtime, "iOS 16.4")
        XCTAssertEqual(iphone?.isAvailable, false)
        XCTAssertEqual(iphone?.deviceDirectory.lastPathComponent, "AAAA")
        XCTAssertEqual(SimctlSimulatorListing.runtimeName("com.apple.CoreSimulator.SimRuntime.watchOS-10-0"),
                       "watchOS 10.0")
        XCTAssertTrue(SimctlSimulatorListing.parse(Data("not json".utf8)).isEmpty)
    }
}

final class MilestoneThreeSafetyTests: XCTestCase {
    func testNodeModulesInsideRepositoryIsAllowedButSourceIsNot() throws {
        let fixture = try Fixture()
        let repo = try fixture.directory("Code/web", in: fixture.home)
        try fixture.directory(".git", in: repo)
        let nodeModules = try fixture.directory("node_modules", in: repo)
        let source = try fixture.file("src/index.js", in: repo)
        let list = NeverTouchList(homeDirectory: fixture.home)

        XCTAssertFalse(list.isProtected(nodeModules))
        XCTAssertTrue(list.isProtected(source))
        XCTAssertTrue(list.isProtected(nodeModules.appending(path: "pkg/index.js")))
        XCTAssertTrue(list.isProtected(repo.appending(path: ".git/node_modules")))
    }

    func testWalkChecksAllowStandardFoldersButNotProtectedOnes() throws {
        let fixture = try Fixture()
        let home = FileSystem.canonical(fixture.home)
        let list = NeverTouchList(homeDirectory: home)
        XCTAssertFalse(list.blocksDescending(canonicalPath: home.appending(path: "Downloads").path))
        XCTAssertFalse(list.blocksDescending(canonicalPath: home.appending(path: "Music").path))
        XCTAssertTrue(list.blocksDescending(canonicalPath: home.appending(path: "Music/Music").path))
        XCTAssertTrue(list.isProtected(canonicalPath: home.appending(path: "Downloads").path))
    }

    func testCleanerRefusesReportOnlyItems() async throws {
        let fixture = try Fixture()
        let image = try fixture.file("Docker.raw", in: fixture.home)
        let trasher = FakeTrasher()
        let cleaner = Cleaner(neverTouch: NeverTouchList(homeDirectory: fixture.home), trasher: trasher)
        let item = ScanItem(url: image, displayName: "Docker", category: .developerJunk, size: 1,
                            fileCount: 1, lastModified: nil, tier: .risky, reason: "", isReportOnly: true)
        let outcome = await cleaner.clean([item])
        XCTAssertTrue(trasher.trashed.isEmpty)
        XCTAssertEqual(outcome.failures.first?.message, CleanError.reportOnly.errorDescription)
    }

    func testRuleTagsAndSizePlaceholder() {
        let engine = RuleEngine(rules: [
            RiskRule(id: "old", tags: ["old"], tier: .review, reason: "old, {size}"),
            RiskRule(id: "rest", tier: .safe, reason: "rest"),
        ])
        let home = URL(fileURLWithPath: "/Users/test")
        let old = engine.classify(ScanCandidate(url: URL(fileURLWithPath: "/a"), category: .largeOldFiles,
                                                size: 2_000_000, tags: ["old", "large"]), homeDirectory: home)
        XCTAssertEqual(old.ruleID, "old")
        XCTAssertTrue(old.reason.hasPrefix("old, 2"))
        let plain = engine.classify(ScanCandidate(url: URL(fileURLWithPath: "/a"), category: .largeOldFiles,
                                                  tags: ["large"]), homeDirectory: home)
        XCTAssertEqual(plain.ruleID, "rest")
    }
}

final class DiskScannerAggregationTests: XCTestCase {
    struct Provider: ScanProvider {
        let categories: [CleanupCategory]
        let result: Result<[ScanItem], Error>
        func scan(context: ScanContext) async throws -> [ScanItem] { try result.get() }
    }

    struct Boom: Error {}

    func item(_ name: String, _ category: CleanupCategory) -> ScanItem {
        ScanItem(url: URL(fileURLWithPath: "/\(name)"), displayName: name, category: category, size: 1,
                 fileCount: 1, lastModified: nil, tier: .safe, reason: "")
    }

    func testCategoryFinishesOnceAfterAllItsProviders() async throws {
        let fixture = try Fixture()
        let scanner = DiskScanner(providers: [
            Provider(categories: [.developerJunk], result: .success([item("a", .developerJunk)])),
            Provider(categories: [.installers, .developerJunk],
                     result: .success([item("b", .developerJunk), item("c", .installers)])),
            Provider(categories: [.logs], result: .failure(Boom())),
            Provider(categories: [.caches], result: .failure(Boom())),
            Provider(categories: [.caches], result: .success([item("d", .caches)])),
        ])
        XCTAssertEqual(scanner.categories, [.caches, .logs, .installers, .developerJunk])

        var finished: [CleanupCategory: [String]] = [:]
        var finishCount: [CleanupCategory: Int] = [:]
        var failed: Set<CleanupCategory> = []
        for await event in scanner.scan(context: fixture.context()) {
            switch event {
            case .started: break
            case let .finished(category, items):
                finished[category] = items.map(\.displayName).sorted()
                finishCount[category, default: 0] += 1
            case let .failed(category, _):
                failed.insert(category)
            }
        }
        XCTAssertEqual(finished[.developerJunk], ["a", "b"])
        XCTAssertEqual(finished[.installers], ["c"])
        XCTAssertEqual(finished[.caches], ["d"]) // one of two providers failed: still finished
        XCTAssertEqual(failed, [.logs])
        XCTAssertTrue(finishCount.values.allSatisfy { $0 == 1 })
    }
}
