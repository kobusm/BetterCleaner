import Foundation

public enum ScanEvent: Sendable {
    case started(CleanupCategory)
    /// Sent once per category, after every provider that covers it has finished.
    case finished(CleanupCategory, [ScanItem])
    /// Sent instead of `finished` when every provider for the category failed.
    case failed(CleanupCategory, String)
}

/// What one provider's task sends back.
struct ProviderOutcome: Sendable {
    let covered: [CleanupCategory]
    let result: Result<[ScanItem], Error>
}

/// Runs all providers in parallel and reports progress as a stream.
/// Cancelling the consuming task (or dropping the stream) cancels the scan.
public struct DiskScanner: Sendable {
    public let providers: [any ScanProvider]

    public init(providers: [any ScanProvider]) {
        self.providers = providers
    }

    /// Categories covered, in sidebar order.
    public var categories: [CleanupCategory] {
        let covered = Set(providers.flatMap(\.categories))
        return CleanupCategory.allCases.filter(covered.contains)
    }

    public static let standard = DiskScanner(providers: [
        UserCachesProvider(),
        UserLogsProvider(),
        TemporaryFilesProvider(),
        DeveloperJunkProvider(),
        HomeFilesProvider(),
        AppLeftoversProvider(),
        SystemFilesProvider(),
    ])

    /// Quick Scan (menu bar): caches, logs, temp files and developer junk only. Skips the walk of
    /// the whole home folder (installers, large & old files, duplicates) and app leftovers,
    /// so it takes seconds rather than minutes.
    public static let quick = DiskScanner(providers: [
        UserCachesProvider(),
        UserLogsProvider(),
        TemporaryFilesProvider(),
        DeveloperJunkProvider(),
        SystemFilesProvider(),
    ])

    public func scan(context: ScanContext) -> AsyncStream<ScanEvent> {
        let providers = self.providers
        let categories = self.categories
        // Never download online-only files while looking at them (see CloudFiles).
        CloudFiles.preventDownloads()
        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                var pending: [CleanupCategory: Int] = [:]
                var collected: [CleanupCategory: [ScanItem]] = [:]
                var errors: [CleanupCategory: String] = [:]
                var succeeded: Set<CleanupCategory> = []
                for provider in providers {
                    for category in provider.categories { pending[category, default: 0] += 1 }
                }
                for category in categories { continuation.yield(.started(category)) }

                var reported: Set<CleanupCategory> = []

                // One plain task per provider, each sending its result (with the categories it
                // covers) into a stream. Deliberately not a task group: with Swift 6.4.2, release
                // builds returned wrong or no results from `withTaskGroup` here (results charged to
                // the first provider, or none at all), while debug builds were fine. That left Quick
                // Scan spinners running forever. DiskScannerTests also runs under `swift test -c release`.
                let (results, sink) = AsyncStream<ProviderOutcome>.makeStream()
                let workers = providers.map { provider in
                    let covered = provider.categories
                    return Task.detached(priority: .userInitiated) {
                        do {
                            sink.yield(ProviderOutcome(covered: covered, result: .success(try await provider.scan(context: context))))
                        } catch {
                            sink.yield(ProviderOutcome(covered: covered, result: .failure(error)))
                        }
                    }
                }
                var remaining = workers.count
                if remaining == 0 { sink.finish() }

                await withTaskCancellationHandler {
                    for await outcome in results {
                        remaining -= 1
                        if remaining == 0 { sink.finish() }
                        if Task.isCancelled { continue }
                        switch outcome.result {
                        case let .success(items):
                            for item in items { collected[item.category, default: []].append(item) }
                            succeeded.formUnion(outcome.covered)
                        case let .failure(error):
                            if error is CancellationError { continue } // answered by the check below
                            for category in outcome.covered {
                                errors[category] = error.localizedDescription
                            }
                        }
                        for category in outcome.covered {
                            pending[category, default: 1] -= 1
                            guard pending[category] == 0 else { continue }
                            reported.insert(category)
                            if succeeded.contains(category) {
                                continuation.yield(.finished(category, collected[category] ?? []))
                            } else {
                                continuation.yield(.failed(category, errors[category] ?? "Scan failed"))
                            }
                        }
                    }
                } onCancel: {
                    for worker in workers { worker.cancel() }
                    sink.finish()
                }

                // Every started category gets an answer, so the UI never spins forever.
                if !Task.isCancelled {
                    for category in categories where !reported.contains(category) {
                        continuation.yield(.failed(category, "The scan stopped before this category finished."))
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
