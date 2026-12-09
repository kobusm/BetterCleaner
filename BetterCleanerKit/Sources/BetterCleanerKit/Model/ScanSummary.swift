import Foundation

/// What the last scan found, small enough to keep in UserDefaults for the menu bar.
public struct ScanSummary: Codable, Equatable, Sendable {
    public var date: Date
    /// Quick Scan skips the home-folder walk, so its totals are a lower bound.
    public var isQuick: Bool
    /// Bytes in every cleanable item (report-only items, like the kept copy of a duplicate, excluded).
    public var reclaimableBytes: Int64
    /// Bytes in Safe items alone: what a default clean would free.
    public var safeBytes: Int64

    public init(date: Date, isQuick: Bool, reclaimableBytes: Int64, safeBytes: Int64) {
        self.date = date
        self.isQuick = isQuick
        self.reclaimableBytes = reclaimableBytes
        self.safeBytes = safeBytes
    }

    public init(date: Date, isQuick: Bool, items: [ScanItem]) {
        let cleanable = items.filter { !$0.isReportOnly }
        self.init(
            date: date, isQuick: isQuick,
            reclaimableBytes: cleanable.reduce(0) { $0 + $1.size },
            safeBytes: cleanable.filter { $0.tier == .safe }.reduce(0) { $0 + $1.size }
        )
    }

    /// After cleaning: the same scan, minus what was moved to the Trash.
    public func removing(_ cleaned: [ScanItem]) -> ScanSummary {
        let removed = cleaned.filter { !$0.isReportOnly }
        var copy = self
        copy.reclaimableBytes = max(0, reclaimableBytes - removed.reduce(0) { $0 + $1.size })
        copy.safeBytes = max(0, safeBytes - removed.filter { $0.tier == .safe }.reduce(0) { $0 + $1.size })
        return copy
    }
}
