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

/// App-wide state: scan results, what's selected, and cleaning.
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
    private(set) var lastOutcome: CleanOutcome?

    private(set) var fullDiskAccess: FullDiskAccess.Status = FullDiskAccess.check()
    private(set) var diskSpace: DiskSpace? = DiskSpace.current()

    @ObservationIgnored private var scanTask: Task<Void, Never>?
    let scanner = DiskScanner.standard
    let context = ScanContext.live(
        ignoring: Set([Bundle.main.bundleIdentifier].compactMap { $0 })
    )

    var categories: [CleanupCategory] { scanner.categories }

    // MARK: Derived values

    func items(in category: CleanupCategory) -> [ScanItem] { results[category] ?? [] }

    var allItems: [ScanItem] { categories.flatMap { items(in: $0) } }

    var hasResults: Bool { results.values.contains { !$0.isEmpty } }

    func reclaimable(in category: CleanupCategory) -> Int64 {
        items(in: category).reduce(0) { $0 + $1.size }
    }

    func reclaimable(tier: RiskTier) -> Int64 {
        allItems.filter { $0.tier == tier }.reduce(0) { $0 + $1.size }
    }

    var selectedItems: [ScanItem] { allItems.filter { selection.contains($0.id) } }

    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.size } }

    // MARK: Selection

    func isSelected(_ item: ScanItem) -> Bool { selection.contains(item.id) }

    func setSelected(_ item: ScanItem, _ selected: Bool) {
        if selected { selection.insert(item.id) } else { selection.remove(item.id) }
    }

    func select(_ items: [ScanItem], _ selected: Bool) {
        let ids = items.map(\.id)
        if selected { selection.formUnion(ids) } else { selection.subtract(ids) }
    }

    /// The default: Safe checked, Review and Risky unchecked.
    func selectSafeOnly() {
        selection = Set(allItems.filter { $0.tier == .safe }.map(\.id))
    }

    // MARK: Scanning

    func startScan() {
        guard !isScanning, !isCleaning else { return }
        isScanning = true
        results = [:]
        selection = []
        lastOutcome = nil
        status = Dictionary(uniqueKeysWithValues: categories.map { ($0, .scanning) })

        let stream = scanner.scan(context: context)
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
            results[category]?.sort { $0.size > $1.size }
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
        lastScanDate = Date()
        refreshDiskSpace()
    }

    // MARK: Cleaning

    func clean(recordingIn modelContext: ModelContext) {
        let items = selectedItems
        guard !items.isEmpty, !isCleaning, !isScanning else { return }
        isCleaning = true
        cleaningProgress = (0, items.count)

        let cleaner = Cleaner(neverTouch: context.neverTouch)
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
            lastOutcome = outcome
            isCleaning = false
            cleaningProgress = nil
            refreshDiskSpace()
        }
    }

    // MARK: System

    func refreshPermissions() {
        fullDiskAccess = FullDiskAccess.check()
    }

    func refreshDiskSpace() {
        diskSpace = DiskSpace.current()
    }

    /// Shows the app's own name for a bundle-ID folder ("com.google.Chrome" → "Google Chrome").
    func displayName(for item: ScanItem) -> String {
        guard let bundleID = item.ownerBundleID, let name = AppNames.name(forBundleID: bundleID) else {
            return item.displayName
        }
        return name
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
