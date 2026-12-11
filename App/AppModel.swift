import AppKit
import Observation
import SwiftData
import BetterCleanerKit

enum CategoryStatus: Equatable {
    case idle
    case scanning
    case done
    case failed(String)
}

/// App-wide state: scan results, what's selected, exclusions, open apps, and cleaning.
@MainActor
@Observable
final class AppModel {
    private(set) var results: [CleanupCategory: [ScanItem]] = [:]
    private(set) var status: [CleanupCategory: CategoryStatus] = [:]
    var selection: Set<URL> = []

    private(set) var isScanning = false
    private(set) var isCleaning = false
    private(set) var cleaningProgress: (done: Int, total: Int)?
    private(set) var lastScanDate: Date?
    /// The scan that produced the current results was a Quick Scan.
    private(set) var lastScanWasQuick = false
    /// Totals from the last scan, kept across launches for the menu bar.
    private(set) var lastSummary: ScanSummary? = SummaryStore.load()
    private(set) var lastOutcome: CleanOutcome?

    private(set) var fullDiskAccess: FullDiskAccess.Status = FullDiskAccess.check()
    private(set) var diskSpace: DiskSpace? = DiskSpace.current()

    /// Folders and files the user never wants offered. Saved in UserDefaults.
    private(set) var exclusions: [URL] = ExclusionStore.load()
    /// Apps open right now; their items can't be selected.
    private(set) var runningApps: RunningApps = RunningAppsReader.current()
    /// The privileged helper that cleans system folders.
    let helper = HelperManager()

    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var diskSpaceTask: Task<Void, Never>?
    let scanner = DiskScanner.standard
    let quickScanner = DiskScanner.quick
    let ownBundleIDs = Set([Bundle.main.bundleIdentifier].compactMap { $0 })

    init() {
        // Never download online-only (iCloud "Optimize Mac Storage") files while looking at them.
        CloudFiles.preventDownloads()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRunningApps() }
            })
        }
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshDiskSpace() }
            })
        }
        // Free space shown in the menu bar: refresh once a minute.
        diskSpaceTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                self?.refreshDiskSpace()
            }
        }
    }

    var categories: [CleanupCategory] { scanner.categories }

    // MARK: Derived values

    func items(in category: CleanupCategory) -> [ScanItem] { results[category] ?? [] }

    var allItems: [ScanItem] { categories.flatMap { items(in: $0) } }

    var hasResults: Bool { results.values.contains { !$0.isEmpty } }

    /// Space that could be freed here (report-only items like Docker's disk image don't count).
    func reclaimable(in category: CleanupCategory) -> Int64 {
        items(in: category).filter { !$0.isReportOnly }.reduce(0) { $0 + $1.size }
    }

    func reclaimable(tier: RiskTier) -> Int64 {
        allItems.filter { $0.tier == tier && !$0.isReportOnly }.reduce(0) { $0 + $1.size }
    }

    /// Selected and currently cleanable.
    var selectedItems: [ScanItem] {
        allItems.filter { selection.contains($0.id) && isSelectable($0) }
    }

    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.size } }

    // MARK: Selection

    /// Name of the open app that owns this item, if any.
    func blockingApp(for item: ScanItem) -> String? { runningApps.blockingApp(for: item) }

    /// Not report-only, not owned by an open app, and cleanable with the access we have.
    func isSelectable(_ item: ScanItem) -> Bool {
        !item.isReportOnly && blockingApp(for: item) == nil && (!item.needsAdmin || helper.isEnabled)
    }

    func isSelected(_ item: ScanItem) -> Bool {
        selection.contains(item.id) && isSelectable(item)
    }

    func setSelected(_ item: ScanItem, _ selected: Bool) {
        if selected, isSelectable(item) { selection.insert(item.id) } else { selection.remove(item.id) }
    }

    func select(_ items: [ScanItem], _ selected: Bool) {
        if selected {
            selection.formUnion(items.filter(isSelectable).map(\.id))
        } else {
            selection.subtract(items.map(\.id))
        }
    }

    /// The default: Safe checked, Review and Risky unchecked.
    func selectSafeOnly() {
        selection = Set(allItems.filter { $0.tier == .safe && isSelectable($0) }.map(\.id))
    }

    // MARK: Scanning

    /// - Parameter quick: only caches, logs, temp files and developer junk (see `DiskScanner.quick`).
    func startScan(quick: Bool = false) {
        guard !isScanning, !isCleaning else { return }
        isScanning = true
        lastScanWasQuick = quick
        results = [:]
        selection = []
        lastOutcome = nil
        let scanned = Set((quick ? quickScanner : scanner).categories)
        status = Dictionary(uniqueKeysWithValues: categories.map {
            ($0, scanned.contains($0) ? CategoryStatus.scanning : .idle)
        })
        refreshRunningApps()

        let context = ScanContext.live(
            ignoring: ownBundleIDs,
            exclusions: ExclusionList(urls: exclusions),
            thresholds: ScanSettings.thresholds()
        )
        let stream = (quick ? quickScanner : scanner).scan(context: context)
        scanTask = Task { [weak self] in
            for await event in stream {
                self?.apply(event)
            }
            self?.finishScan()
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        for (category, state) in status where state == .scanning { status[category] = .idle }
        isScanning = false
    }

    private func apply(_ event: ScanEvent) {
        switch event {
        case let .started(category):
            status[category] = .scanning
        case let .finished(category, items):
            results[category, default: []] += items
            sortResults(category)
            status[category] = .done
            select(items.filter { $0.tier == .safe }, true)
        case let .failed(category, message):
            status[category] = .failed(message)
        }
    }

    private func finishScan() {
        guard isScanning else { return } // cancelled
        isScanning = false
        scanTask = nil
        let now = Date()
        lastScanDate = now
        saveSummary(ScanSummary(date: now, isQuick: lastScanWasQuick, items: allItems))
        refreshDiskSpace()
    }

    private func saveSummary(_ summary: ScanSummary?) {
        lastSummary = summary
        SummaryStore.save(summary)
    }

    /// Biggest first. Duplicates stay together: groups by space saved, kept copy first.
    private func sortResults(_ category: CleanupCategory) {
        guard var items = results[category] else { return }
        if category == .duplicates {
            var savings: [String: Int64] = [:]
            for item in items where !item.isKeptDuplicate {
                savings[item.duplicateGroup ?? "", default: 0] += item.size
            }
            items.sort { a, b in
                let ga = a.duplicateGroup ?? "", gb = b.duplicateGroup ?? ""
                if ga != gb {
                    let sa = savings[ga] ?? 0, sb = savings[gb] ?? 0
                    return sa != sb ? sa > sb : ga < gb
                }
                if a.isKeptDuplicate != b.isKeptDuplicate { return a.isKeptDuplicate }
                return a.url.path < b.url.path
            }
        } else {
            items.sort { $0.size > $1.size }
        }
        results[category] = items
    }

    // MARK: Duplicates

    /// Makes `item` the copy that's kept in its duplicate group.
    func keepDuplicate(_ item: ScanItem) {
        guard item.duplicateGroup != nil, let items = results[.duplicates] else { return }
        results[.duplicates] = Duplicates.keep(
            item, in: items, rules: .bundled,
            homeDirectory: FileManager.default.homeDirectoryForCurrentUser
        )
        selection.remove(item.id)
        sortResults(.duplicates)
    }

    /// Drops kept copies whose group has no other copies left (e.g. after cleaning them).
    private func pruneLoneKeptDuplicates() {
        guard let items = results[.duplicates] else { return }
        var copies: [String: Int] = [:]
        for item in items where !item.isKeptDuplicate { copies[item.duplicateGroup ?? "", default: 0] += 1 }
        results[.duplicates] = items.filter { !$0.isKeptDuplicate || copies[$0.duplicateGroup ?? "", default: 0] > 0 }
    }

    // MARK: Cleaning

    func clean(recordingIn modelContext: ModelContext) {
        let items = selectedItems
        guard !items.isEmpty, !isCleaning, !isScanning else { return }
        isCleaning = true
        cleaningProgress = (0, items.count)

        helper.refresh() // it may have been removed or disallowed in System Settings since launch
        let context = ScanContext.live(ignoring: ownBundleIDs)
        let cleaner = Cleaner(
            neverTouch: context.neverTouch,
            exclusions: ExclusionList(urls: exclusions),
            runningApps: { RunningAppsReader.current() },
            trasher: AppTrasher(helperEnabled: helper.isEnabled)
        )
        Task {
            let outcome = await cleaner.clean(items) { done, total in
                Task { @MainActor [weak self] in self?.cleaningProgress = (done, total) }
            }
            HistoryRecorder.record(outcome, in: modelContext)

            let removed = Set(outcome.cleaned.map(\.item.id))
            for category in results.keys {
                results[category]?.removeAll { removed.contains($0.id) }
            }
            selection.subtract(removed)
            pruneLoneKeptDuplicates()
            if let summary = lastSummary { saveSummary(summary.removing(outcome.cleaned.map(\.item))) }
            lastOutcome = outcome
            isCleaning = false
            cleaningProgress = nil
            refreshDiskSpace()
        }
    }

    // MARK: Exclusions

    func addExclusions(_ urls: [URL]) {
        let existing = Set(exclusions.map(\.standardizedFileURL))
        let new = urls.map(\.standardizedFileURL).filter { !existing.contains($0) }
        guard !new.isEmpty else { return }
        exclusions.append(contentsOf: new)
        exclusions.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        ExclusionStore.save(exclusions)

        // Drop matching items from the current results right away.
        let list = ExclusionList(urls: new)
        for category in results.keys {
            results[category]?.removeAll { list.isExcluded($0.url) || ($0.duplicateOf.map { list.isExcluded($0) } ?? false) }
        }
        selection = selection.filter { !list.isExcluded($0) }
        pruneLoneKeptDuplicates()
    }

    /// Takes effect on the next scan.
    func removeExclusions(_ urls: Set<URL>) {
        exclusions.removeAll { urls.contains($0) }
        ExclusionStore.save(exclusions)
    }

    // MARK: System

    func refreshPermissions() {
        fullDiskAccess = FullDiskAccess.check()
        helper.refresh()
    }

    func refreshDiskSpace() {
        diskSpace = DiskSpace.current()
    }

    func refreshRunningApps() {
        let current = RunningAppsReader.current()
        if current != runningApps { runningApps = current }
    }

    /// Asks the app that owns `item` to quit (like ⌘Q, so it can save its work).
    func quitApp(owning item: ScanItem) {
        guard let owner = item.ownerBundleID?.lowercased() else { return }
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier?.lowercased(), !ownBundleIDs.map({ $0.lowercased() }).contains(id)
            else { continue }
            if id == owner || id.hasPrefix(owner + ".") || owner.hasPrefix(id + ".") {
                app.terminate()
            }
        }
    }

    /// Shows the app's own name for a bundle-ID folder ("com.google.Chrome" → "Google Chrome").
    func displayName(for item: ScanItem) -> String {
        item.title(appName: item.ownerBundleID.flatMap(AppNames.name(forBundleID:)))
    }
}

/// Reads open apps from NSWorkspace. Safe to call from any thread.
enum RunningAppsReader {
    static func current() -> RunningApps {
        var apps: [String: String] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier else { continue }
            apps[id] = app.localizedName ?? id
        }
        return RunningApps(apps)
    }
}

/// Scan limits from Settings › Scanning, stored in UserDefaults.
enum ScanSettings {
    static let largeFileMBKey = "largeFileMB"
    static let oldFileMonthsKey = "oldFileMonths"
    static let oldFileMinimumMBKey = "oldFileMinimumMB"
    static let nodeModulesDaysKey = "nodeModulesDays"
    static let duplicateMinimumMBKey = "duplicateMinimumMB"

    static let defaultLargeFileMB = 500
    static let defaultOldFileMonths = 12
    static let defaultOldFileMinimumMB = 50
    static let defaultNodeModulesDays = 90
    static let defaultDuplicateMinimumMB = 1

    static func thresholds(_ defaults: UserDefaults = .standard) -> ScanThresholds {
        func value(_ key: String, _ fallback: Int) -> Int {
            (defaults.object(forKey: key) as? Int).map { max($0, 1) } ?? fallback
        }
        return ScanThresholds(
            largeFileBytes: Int64(value(largeFileMBKey, defaultLargeFileMB)) * 1_000_000,
            oldFileAge: Double(value(oldFileMonthsKey, defaultOldFileMonths)) * 30.4375 * 86_400,
            oldFileMinimumBytes: Int64(value(oldFileMinimumMBKey, defaultOldFileMinimumMB)) * 1_000_000,
            nodeModulesAge: Double(value(nodeModulesDaysKey, defaultNodeModulesDays)) * 86_400,
            duplicateMinimumBytes: Int64(value(duplicateMinimumMBKey, defaultDuplicateMinimumMB)) * 1_000_000
        )
    }
}

/// Keeps the last scan's totals in UserDefaults so the menu bar can show them after a relaunch.
enum SummaryStore {
    private static let key = "lastScanSummary"

    static func load() -> ScanSummary? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(ScanSummary.self, from: $0) }
    }

    static func save(_ summary: ScanSummary?) {
        if let summary, let data = try? JSONEncoder().encode(summary) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

/// Persists the exclusion list as paths in UserDefaults.
enum ExclusionStore {
    private static let key = "exclusions"

    static func load() -> [URL] {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).map { URL(fileURLWithPath: $0) }
    }

    static func save(_ urls: [URL]) {
        UserDefaults.standard.set(urls.map(\.path), forKey: key)
    }
}

@MainActor
enum AppNames {
    private static var cache: [String: String?] = [:]

    static func name(forBundleID bundleID: String) -> String? {
        if let cached = cache[bundleID] { return cached }
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path) }
            .map { $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 }
        cache[bundleID] = name
        return name
    }
}
