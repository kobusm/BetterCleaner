import SwiftUI
import BetterCleanerKit

/// "Clean 1.2 GB" → confirmation sheet → move to Trash.
struct CleanButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var modelContext
    @State private var confirming = false

    var body: some View {
        Group {
            if model.isCleaning, let progress = model.cleaningProgress {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Moving \(progress.done)/\(progress.total)…").monospacedDigit()
                }
            } else {
                Button {
                    confirming = true
                } label: {
                    Label("Clean \(Bytes.string(model.selectedBytes))", systemImage: "trash")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.selection.isEmpty || model.isScanning)
            }
        }
        .sheet(isPresented: $confirming) {
            CleanConfirmationView(items: model.selectedItems) {
                model.clean(recordingIn: modelContext)
            }
        }
    }
}

struct CleanConfirmationView: View {
    @Environment(\.dismiss) private var dismiss
    let items: [ScanItem]
    let onConfirm: () -> Void

    private func items(_ tier: RiskTier) -> [ScanItem] { items.filter { $0.tier == tier } }
    private var total: Int64 { items.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Move \(items.count) items to the Trash?").font(.title2.weight(.semibold))

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                ForEach(RiskTier.allCases, id: \.self) { tier in
                    let tierItems = items(tier)
                    if !tierItems.isEmpty {
                        GridRow {
                            TierBadge(tier: tier)
                            Text("\(tierItems.count) items")
                            Text(Bytes.string(tierItems.reduce(0) { $0 + $1.size }))
                                .monospacedDigit()
                                .gridColumnAlignment(.trailing)
                        }
                    }
                }
                Divider()
                GridRow {
                    Text("Total").bold()
                    Text("")
                    Text(Bytes.string(total)).bold().monospacedDigit()
                }
            }

            if !items(.risky).isEmpty || !items(.review).isEmpty {
                Label("You've included items marked Review or Risky. Check them before continuing.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Items go to the Trash. You can put them back until you empty it.")
                Text("Quit apps whose caches you're cleaning first, so they don't misbehave.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Move to Trash") {
                    onConfirm()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}

struct TierBadge: View {
    let tier: RiskTier

    var color: Color {
        switch tier {
        case .safe: .green
        case .review: .orange
        case .risky: .red
        }
    }

    var body: some View {
        Text(tier.title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
    }
}

enum Bytes {
    static func string(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Short form for the menu bar: "128 GB", "4.2 GB", "1.3 TB" (decimal units, like Finder).
    static func compact(_ bytes: Int64) -> String {
        let gb = Double(bytes) / 1_000_000_000
        if gb >= 1_000 { return (gb / 1_000).formatted(.number.precision(.fractionLength(1))) + " TB" }
        if gb >= 10 { return gb.formatted(.number.precision(.fractionLength(0))) + " GB" }
        return gb.formatted(.number.precision(.fractionLength(1))) + " GB"
    }
}
