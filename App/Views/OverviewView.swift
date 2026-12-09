import SwiftUI
import BetterCleanerKit

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    let onReview: () -> Void
    let onShowOnboarding: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                DiskUsageCard(space: model.diskSpace)

                if model.fullDiskAccess != .granted {
                    FullDiskAccessBanner(onShowOnboarding: onShowOnboarding)
                }

                scanControls

                GroupBox("Categories") {
                    VStack(spacing: 8) {
                        ForEach(model.categories) { category in
                            CategoryStatusRow(category: category)
                            if category != model.categories.last { Divider() }
                        }
                    }
                    .padding(6)
                }

                if model.hasResults {
                    GroupBox("Reclaimable by risk") {
                        HStack(spacing: 24) {
                            ForEach(RiskTier.allCases, id: \.self) { tier in
                                VStack(alignment: .leading, spacing: 4) {
                                    TierBadge(tier: tier)
                                    Text(Bytes.string(model.reclaimable(tier: tier)))
                                        .font(.title3.weight(.semibold)).monospacedDigit()
                                }
                            }
                            Spacer()
                        }
                        .padding(6)
                    }

                    HStack {
                        Button("Review Items…", action: onReview)
                        Spacer()
                        CleanButton()
                    }
                }

                if let outcome = model.lastOutcome { LastCleanSummary(outcome: outcome) }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .navigationTitle("Overview")
    }

    private var scanControls: some View {
        HStack(spacing: 12) {
            if model.isScanning {
                Button("Stop", role: .cancel) { model.cancelScan() }
                ProgressView().controlSize(.small)
                Text("Scanning…").foregroundStyle(.secondary)
            } else {
                Button {
                    model.startScan()
                } label: {
                    Label(model.hasResults ? "Scan Again" : "Scan", systemImage: "magnifyingglass")
                        .padding(.horizontal, 8)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(model.isCleaning)

                Button("Quick Scan") { model.startScan(quick: true) }
                    .controlSize(.large)
                    .disabled(model.isCleaning)
                    .help("Caches, logs, temporary files and developer junk only. Takes a few seconds.")

                if let date = model.lastScanDate {
                    Text("Last \(model.lastScanWasQuick ? "quick scan" : "scan") \(date, format: .relative(presentation: .named))")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct DiskUsageCard: View {
    let space: DiskSpace?

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                if let space {
                    HStack {
                        Text("Macintosh HD").font(.headline)
                        Spacer()
                        Text("\(Bytes.string(space.available)) free of \(Bytes.string(space.total))")
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                    ProgressView(value: Double(space.used), total: Double(max(space.total, 1)))
                        .tint(Double(space.available) / Double(max(space.total, 1)) < 0.1 ? Color.red : Color.accentColor)
                } else {
                    Text("Disk space unavailable").foregroundStyle(.secondary)
                }
            }
            .padding(6)
        }
    }
}

private struct FullDiskAccessBanner: View {
    @Environment(AppModel.self) private var model
    let onShowOnboarding: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.shield").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Full Disk Access is off").font(.headline)
                Text("BetterCleaner can't see some caches and app data, so results will be incomplete.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Set Up…", action: onShowOnboarding)
        }
        .padding(12)
        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct CategoryStatusRow: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory

    var body: some View {
        HStack {
            Label(category.title, systemImage: category.systemImage)
            Spacer()
            switch model.status[category] ?? .idle {
            case .idle:
                Text("Not scanned").foregroundStyle(.secondary)
            case .scanning:
                ProgressView().controlSize(.small)
            case .done:
                let items = model.items(in: category)
                Text("\(items.count) items").foregroundStyle(.secondary)
                Text(Bytes.string(model.reclaimable(in: category)))
                    .monospacedDigit().frame(minWidth: 80, alignment: .trailing)
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).lineLimit(1)
            }
        }
    }
}

private struct LastCleanSummary: View {
    let outcome: CleanOutcome

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: outcome.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(outcome.failures.isEmpty ? .green : .orange)
            Text("Moved \(outcome.cleaned.count) items (\(Bytes.string(outcome.freedBytes))) to the Trash.")
            if !outcome.failures.isEmpty {
                Text("\(outcome.failures.count) couldn't be moved — see History.").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }
}
