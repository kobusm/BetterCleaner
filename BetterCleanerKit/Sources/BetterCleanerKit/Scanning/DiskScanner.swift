import Foundation

public enum ScanEvent: Sendable {
    case started(CleanupCategory)
    case finished(CleanupCategory, [ScanItem])
    case failed(CleanupCategory, String)
}

/// Runs all providers in parallel and reports progress as a stream.
/// Cancelling the consuming task (or dropping the stream) cancels the scan.
public struct DiskScanner: Sendable {
    public let providers: [any ScanProvider]

    public init(providers: [any ScanProvider]) {
        self.providers = providers
    }

    public var categories: [CleanupCategory] {
        var seen = Set<CleanupCategory>()
        return providers.map(\.category).filter { seen.insert($0).inserted }
    }

    /// Milestone 1: user-level caches, logs and temp files.
    public static let standard = DiskScanner(providers: [
        UserCachesProvider(),
        UserLogsProvider(),
        TemporaryFilesProvider(),
    ])

    public func scan(context: ScanContext) -> AsyncStream<ScanEvent> {
        let providers = self.providers
        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                await withTaskGroup(of: Void.self) { group in
                    for provider in providers {
                        group.addTask {
                            continuation.yield(.started(provider.category))
                            do {
                                let items = try await provider.scan(context: context)
                                continuation.yield(.finished(provider.category, items))
                            } catch is CancellationError {
                                // Scan was cancelled; report nothing.
                            } catch {
                                continuation.yield(.failed(provider.category, error.localizedDescription))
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
