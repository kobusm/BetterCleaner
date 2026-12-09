import Foundation
import SwiftData
import BetterCleanerKit

/// One press of the Clean button.
@Model
final class CleanupRun {
    var date: Date
    var freedBytes: Int64
    var cleanedCount: Int
    var failureCount: Int
    @Relationship(deleteRule: .cascade, inverse: \CleanedEntry.run)
    var entries: [CleanedEntry] = []

    init(date: Date, freedBytes: Int64, cleanedCount: Int, failureCount: Int) {
        self.date = date
        self.freedBytes = freedBytes
        self.cleanedCount = cleanedCount
        self.failureCount = failureCount
    }
}

/// One item in a run: either moved to the Trash (`trashedPath`) or failed (`errorMessage`).
@Model
final class CleanedEntry {
    var originalPath: String
    var trashedPath: String?
    var bytes: Int64
    var categoryRaw: String
    var tierRaw: Int
    var errorMessage: String?
    var run: CleanupRun?

    init(originalPath: String, trashedPath: String?, bytes: Int64,
         category: CleanupCategory, tier: RiskTier, errorMessage: String?) {
        self.originalPath = originalPath
        self.trashedPath = trashedPath
        self.bytes = bytes
        self.categoryRaw = category.rawValue
        self.tierRaw = tier.rawValue
        self.errorMessage = errorMessage
    }

    var category: CleanupCategory? { CleanupCategory(rawValue: categoryRaw) }
    var tier: RiskTier? { RiskTier(rawValue: tierRaw) }
    var succeeded: Bool { errorMessage == nil }
}

@MainActor
enum HistoryRecorder {
    static func record(_ outcome: CleanOutcome, in context: ModelContext) {
        guard !outcome.cleaned.isEmpty || !outcome.failures.isEmpty else { return }
        let run = CleanupRun(
            date: outcome.date,
            freedBytes: outcome.freedBytes,
            cleanedCount: outcome.cleaned.count,
            failureCount: outcome.failures.count
        )
        context.insert(run)

        for file in outcome.cleaned {
            let entry = CleanedEntry(
                originalPath: file.item.url.path, trashedPath: file.trashedURL?.path,
                bytes: file.item.size, category: file.item.category, tier: file.item.tier,
                errorMessage: nil
            )
            context.insert(entry)
            run.entries.append(entry)
        }
        for failure in outcome.failures {
            let entry = CleanedEntry(
                originalPath: failure.item.url.path, trashedPath: nil,
                bytes: failure.item.size, category: failure.item.category, tier: failure.item.tier,
                errorMessage: failure.message
            )
            context.insert(entry)
            run.entries.append(entry)
        }
        try? context.save()
    }
}
