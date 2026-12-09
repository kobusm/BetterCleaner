import AppKit
import Observation
import SwiftData
import BetterCleanerKit

/// State for the Uninstaller: installed apps, the removal plan for the selected one, and removing it.
@MainActor
@Observable
final class UninstallerModel {
    private(set) var apps: [InstalledApp] = []
    private(set) var sizes: [URL: Int64] = [:]
    private(set) var isLoadingApps = false

    var selectedAppURL: URL?
    var searchText = ""

    private(set) var plan: [ScanItem] = []
    private(set) var planError: String?
    private(set) var isPlanning = false
    var planSelection: Set<URL> = []

    private(set) var isUninstalling = false
    private(set) var message: String?

    @ObservationIgnored private var sizeTask: Task<Void, Never>?
    @ObservationIgnored private var planTask: Task<Void, Never>?

    var selectedApp: InstalledApp? { apps.first { $0.url == selectedAppURL } }

    var filteredApps: [InstalledApp] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return apps }
        return apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var selectedPlanItems: [ScanItem] { plan.filter { planSelection.contains($0.id) && canSelect($0) } }
    var selectedPlanBytes: Int64 { selectedPlanItems.reduce(0) { $0 + $1.size } }

    // MARK: Apps

    func loadApps(ownBundleIDs: Set<String>) {
        guard !isLoadingApps else { return }
        isLoadingApps = true
        let home = FileManager.default.homeDirectoryForCurrentUser
        let directories = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appending(path: "Applications", directoryHint: .isDirectory),
        ]
        let own = Set(ownBundleIDs.map { $0.lowercased() })

        Task {
            let found = await Task.detached(priority: .userInitiated) {
                AppInventory.scan(directories).apps
                    .filter { !$0.isApple && !own.contains($0.bundleID?.lowercased() ?? "") }
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            }.value
            apps = found
            isLoadingApps = false
            measureSizes()
        }
    }

    /// Fills in app sizes one by one in the background.
    private func measureSizes() {
        sizeTask?.cancel()
        let urls = apps.map(\.url)
        sizeTask = Task { [weak self] in
            for url in urls {
                if Task.isCancelled { return }
                let bytes = await Task.detached(priority: .utility) {
                    (try? DirectorySizer.measure(url))?.bytes
                }.value
                if let bytes { self?.sizes[url] = bytes }
            }
        }
    }

    // MARK: Plan

    /// Whether the privileged helper is installed; items needing admin rights are off without it.
    var helperEnabled = false

    func canSelect(_ item: ScanItem) -> Bool { !item.needsAdmin || helperEnabled }

    func loadPlan(exclusions: [URL], ownBundleIDs: Set<String>) {
        planTask?.cancel()
        plan = []
        planSelection = []
        planError = nil
        message = nil
        guard let app = selectedApp else { return }
        isPlanning = true

        let context = ScanContext.live(ignoring: ownBundleIDs, exclusions: ExclusionList(urls: exclusions))
        planTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try AppUninstaller.plan(for: app, context: context) }
            }.value
            guard let self, !Task.isCancelled, self.selectedAppURL == app.url else { return }
            switch result {
            case let .success(items):
                plan = items
                // Default: everything except Risky.
                planSelection = Set(items.filter { $0.tier != .risky && canSelect($0) }.map(\.id))
            case let .failure(error):
                planError = error.localizedDescription
            }
            isPlanning = false
        }
    }

    func isPlanItemSelected(_ item: ScanItem) -> Bool { planSelection.contains(item.id) }

    func setPlanItem(_ item: ScanItem, selected: Bool) {
        if selected, canSelect(item) { planSelection.insert(item.id) } else { planSelection.remove(item.id) }
    }

    // MARK: Uninstalling

    /// Asks the app to quit, then moves the selected items to the Trash and records them in History.
    func uninstall(exclusions: [URL], ownBundleIDs: Set<String>, modelContext: ModelContext) {
        guard let app = selectedApp, !isUninstalling else { return }
        let items = selectedPlanItems
        guard !items.isEmpty else { return }
        isUninstalling = true
        message = nil

        Task {
            if let bundleID = app.bundleID, !(await quit(bundleID: bundleID)) {
                message = "\(app.name) didn't quit. Quit it yourself, then try again."
                isUninstalling = false
                return
            }

            let context = ScanContext.live(ignoring: ownBundleIDs)
            let cleaner = Cleaner(
                neverTouch: context.neverTouch,
                exclusions: ExclusionList(urls: exclusions),
                runningApps: { RunningAppsReader.current() },
                trasher: AppTrasher(helperEnabled: helperEnabled)
            )
            let outcome = await cleaner.clean(items)
            HistoryRecorder.record(outcome, in: modelContext)

            let appRemoved = outcome.cleaned.contains { $0.item.url == app.url }
            if outcome.failures.isEmpty {
                message = "Moved \(app.name) and \(outcome.cleaned.count - (appRemoved ? 1 : 0)) related items "
                    + "(\(ByteCountFormatter.string(fromByteCount: outcome.freedBytes, countStyle: .file))) to the Trash."
            } else {
                message = "Moved \(outcome.cleaned.count) items to the Trash. \(outcome.failures.count) couldn't be "
                    + "moved (see History)."
            }

            let removed = Set(outcome.cleaned.map(\.item.id))
            plan.removeAll { removed.contains($0.id) }
            planSelection.subtract(removed)
            if appRemoved {
                apps.removeAll { $0.url == app.url }
                selectedAppURL = nil
                plan = []
            }
            isUninstalling = false
        }
    }

    /// Sends Quit (like ⌘Q) and waits up to 10 seconds.
    private func quit(bundleID: String) async -> Bool {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard !running.isEmpty else { return true }
        for app in running { app.terminate() }
        for _ in 0..<40 {
            if running.allSatisfy(\.isTerminated) { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return running.allSatisfy(\.isTerminated)
    }
}
