import Foundation
#if canImport(CoreServices)
import CoreServices
#endif

/// When a file was last opened. A protocol so tests don't depend on Spotlight.
public protocol LastUsedDateReading: Sendable {
    func lastUsedDate(of url: URL) -> Date?
}

/// Reads `kMDItemLastUsedDate` from Spotlight. Returns nil when Spotlight doesn't know
/// (never opened, not indexed, or indexing is off for that folder).
public struct SpotlightLastUsedDates: LastUsedDateReading {
    public init() {}

    public func lastUsedDate(of url: URL) -> Date? {
        #if canImport(CoreServices)
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
        #else
        return nil
        #endif
    }
}

/// Fixed answers, for tests.
public struct FixedLastUsedDates: LastUsedDateReading {
    let dates: [String: Date]

    /// - Parameter dates: file name → last-used date.
    public init(_ dates: [String: Date] = [:]) { self.dates = dates }

    public func lastUsedDate(of url: URL) -> Date? { dates[url.lastPathComponent] }
}
