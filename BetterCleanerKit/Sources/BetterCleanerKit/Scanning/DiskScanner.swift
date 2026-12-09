import Foundation

public enum ScanEvent: Sendable {
    case started(CleanupCategory)
    /// Sent once per category, after every provider that covers it has finished.
    case finished(CleanupCategory, [ScanItem])
    /// Sent instead of `finished` when every provider for the category failed.
    case failed(CleanupCategory, String)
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

                await withTaskGroup(of: (Int, Result<[ScanItem], Error>).self) { group in
                    for (index, provider) in providers.enumerated() {
                        group.addTask {
                            do {
                                return (index, .success(try await provider.scan(context: context)))
                            } catch {
                                return (index, .failure(error))
                            }
                        }
                    }

                    for await (index, result) in group {
                        if Task.isCancelled { continue }
                        let provider = providers[index]
                        switch result {
                        case let .success(items):
                            for item in items { collected[item.category, default: []].append(item) }
                            succeeded.formUnion(provider.categories)
                        case let .failure(error):
                            if error is CancellationError { continue }
                            for category in provider.categories {
                                errors[category] = error.localizedDescription
                            }
                        }
                        for category in provider.categories {
                            pending[category, default: 1] -= 1
                            guard pending[category] == 0 else { continue }
                            if succeeded.contains(category) {
                                continuation.yield(.finished(category, collected[category] ?? []))
                            } else {
                                continuation.yield(.failed(category, errors[category] ?? "Scan failed"))
                            }
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
