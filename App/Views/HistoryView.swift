import SwiftUI
import SwiftData
import BetterCleanerKit

struct HistoryView: View {
    @Query(sort: \CleanupRun.date, order: .reverse) private var runs: [CleanupRun]

    var body: some View {
        Group {
            if runs.isEmpty {
                ContentUnavailableView(
                    "No cleanups yet",
                    systemImage: "clock",
                    description: Text("Everything BetterCleaner moves to the Trash is listed here.")
                )
            } else {
                List(runs) { run in
                    DisclosureGroup {
                        ForEach(run.entries.sorted { $0.bytes > $1.bytes }) { entry in
                            HistoryEntryRow(entry: entry)
                        }
                    } label: {
                        HStack {
                            Text(run.date, format: .dateTime.day().month().year().hour().minute())
                            Spacer()
                            Text("\(run.cleanedCount) items").foregroundStyle(.secondary)
                            Text(Bytes.string(run.freedBytes))
                                .monospacedDigit().frame(minWidth: 72, alignment: .trailing)
                            if run.failureCount > 0 {
                                Text("\(run.failureCount) failed").foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("History")
    }
}

private struct HistoryEntryRow: View {
    let entry: CleanedEntry

    private var trashedURL: URL? {
        guard let path = entry.trashedPath, FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    var body: some View {
        HStack {
            Image(systemName: entry.succeeded ? "trash" : "xmark.octagon")
                .foregroundStyle(entry.succeeded ? Color.secondary : Color.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.originalPath).lineLimit(1).truncationMode(.middle)
                if let error = entry.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.orange)
                } else if entry.trashedPath != nil, trashedURL == nil {
                    Text("No longer in the Trash").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let tier = entry.tier { TierBadge(tier: tier) }
            Text(Bytes.string(entry.bytes)).monospacedDigit().frame(minWidth: 72, alignment: .trailing)
        }
        .contextMenu {
            if let trashedURL {
                Button("Show in Trash") { NSWorkspace.shared.activateFileViewerSelecting([trashedURL]) }
            }
            Button("Copy Original Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.originalPath, forType: .string)
            }
        }
    }
}
