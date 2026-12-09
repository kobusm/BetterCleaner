import Foundation

/// A single answer from another process (the helper, over XPC), waited for with a time limit.
/// The first `deliver` wins; later ones are ignored. Without a limit, a helper that macOS
/// refuses to start (for example one not allowed in Login Items) leaves the caller waiting forever.
public final class HelperReply<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private let arrived = DispatchSemaphore(value: 0)
    private var result: Result<Value, Error>?

    public init() {}

    /// Stores the answer and wakes the waiter. Safe to call from any thread, any number of times.
    public func deliver(_ result: Result<Value, Error>) {
        lock.lock()
        let isFirst = self.result == nil
        if isFirst { self.result = result }
        lock.unlock()
        if isFirst { arrived.signal() }
    }

    /// Blocks until an answer arrives or `timeout` seconds pass. Call off the main thread.
    /// - Returns: the answer, or nil if none came in time.
    public func wait(timeout: TimeInterval) -> Result<Value, Error>? {
        guard arrived.wait(timeout: .now() + timeout) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return result
    }
}

/// Remembers, for one cleanup, that the helper didn't answer, so the remaining items fail at
/// once instead of each waiting for the full time limit.
public final class HelperGate: @unchecked Sendable {
    private let lock = NSLock()
    private var failure: String?

    public init() {}

    /// Why the helper is being skipped, or nil while it's still worth asking.
    public var skipReason: String? {
        lock.lock()
        defer { lock.unlock() }
        return failure
    }

    public func markUnreachable(_ reason: String) {
        lock.lock()
        if failure == nil { failure = reason }
        lock.unlock()
    }
}
