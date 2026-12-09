import SwiftUI
import BetterCleanerKit

/// The review screen: items grouped by category, Safe pre-checked, one Clean button.
struct ReviewListView: View {
    @Environment(AppModel.self) private var model
    let title: String
    let categories: [CleanupCategory]

    private var isEmpty: Bool { categories.allSatisfy { model.items(in: $0).isEmpty } }

    var body: some View {
        Group {
            if isEmpty {
                if model.isScanning {
                    ProgressView("Scanning…")
                } else if model.lastScanDate == nil {
                    ContentUnavailableView(
                        "Not scanned yet",
                        systemImage: "magnifyingglass",
                        description: Text("Run a scan from Overview (⌘R).")
                    )
                } else {
                    ContentUnavailableView(
                        "Nothing to clean",
                        systemImage: "sparkles",
                        description: Text("No items were found here.")
                    )
                }
            } else {
                List {
                    ForEach(categories) { category in
                        let items = model.items(in: category)
                        if !items.isEmpty {
                            Section {
                                ForEach(items) { ItemRow(item: $0) }
                            } header: {
                                CategoryHeader(category: category, items: items)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Button("Select Safe Only") { model.selectSafeOnly() }
                    Button("Select All") { model.select(model.allItems, true) }
                    Button("Select None") { model.selection = [] }
                } label: {
                    Label("Selection", systemImage: "checklist")
                }
                .disabled(!model.hasResults)
                CleanButton()
            }
        }
    }
}

private struct CategoryHeader: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory
    let items: [ScanItem]

    var body: some View {
        let allSelected = items.allSatisfy { model.isSelected($0) }
        HStack {
            Label(category.title, systemImage: category.systemImage)
            Text(Bytes.string(items.reduce(0) { $0 + $1.size })).foregroundStyle(.secondary)
            Spacer()
            Button(allSelected ? "Deselect All" : "Select All") {
                model.select(items, !allSelected)
            }
            .buttonStyle(.link)
            .font(.caption)
        }
    }
}

struct ItemRow: View {
    @Environment(AppModel.self) private var model
    let item: ScanItem

    var body: some View {
        HStack(spacing: 10) {
            Toggle("Select", isOn: Binding(
                get: { model.isSelected(item) },
                set: { model.setSelected(item, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)

            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.displayName(for: item)).lineLimit(1)
                Text(item.reason).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }

            Spacer(minLength: 12)

            if let date = item.lastModified {
                Text(date, format: .relative(presentation: .named))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(Bytes.string(item.size))
                .monospacedDigit()
                .frame(minWidth: 72, alignment: .trailing)
            TierBadge(tier: item.tier)
                .frame(width: 60, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .help("\(item.url.path)\n\(item.fileCount) files")
        .contextMenu {
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.url.path, forType: .string)
            }
        }
    }
}
