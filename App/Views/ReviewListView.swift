import SwiftUI
import QuickLook
import BetterCleanerKit

/// The review screen: items grouped by category, Safe pre-checked, one Clean button.
struct ReviewListView: View {
    @Environment(AppModel.self) private var model
    let title: String
    let categories: [CleanupCategory]
    @State private var quickLookURL: URL?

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
                                ForEach(items) { item in
                                    ItemRow(item: item) { quickLookURL = item.url }
                                }
                            } header: {
                                CategoryHeader(category: category, items: items)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
        .quickLookPreview($quickLookURL)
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
        let selectable = items.filter { model.isSelectable($0) }
        let allSelected = !selectable.isEmpty && selectable.allSatisfy { model.isSelected($0) }
        HStack {
            Label(category.title, systemImage: category.systemImage)
            Text(Bytes.string(items.reduce(0) { $0 + $1.size })).foregroundStyle(.secondary)
            Spacer()
            if !selectable.isEmpty {
                Button(allSelected ? "Deselect All" : "Select All") {
                    model.select(selectable, !allSelected)
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
    }
}

struct ItemRow: View {
    @Environment(AppModel.self) private var model
    let item: ScanItem
    let onQuickLook: () -> Void

    var body: some View {
        let blockingApp = model.blockingApp(for: item)
        HStack(spacing: 10) {
            Toggle("Select", isOn: Binding(
                get: { model.isSelected(item) },
                set: { model.setSelected(item, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .disabled(!model.isSelectable(item))

            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(model.displayName(for: item)).lineLimit(1)
                if let blockingApp, !item.isReportOnly {
                    Text("\(blockingApp) is open. Quit it to clean this.")
                        .font(.caption).foregroundStyle(.orange).lineLimit(1)
                } else if item.needsAdmin, !model.helper.isEnabled {
                    Text("Needs the BetterCleaner helper (Settings › Helper).")
                        .font(.caption).foregroundStyle(.orange).lineLimit(1)
                } else {
                    Text(item.reason).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }

            Spacer(minLength: 12)

            if let date = item.lastModified {
                Text(date, format: .relative(presentation: .named))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(Bytes.string(item.size))
                .monospacedDigit()
                .frame(minWidth: 72, alignment: .trailing)
            Group {
                if item.isKeptDuplicate {
                    Label("Kept", systemImage: "lock.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                } else if item.isReportOnly {
                    Text("Info only")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                } else {
                    TierBadge(tier: item.tier)
                }
            }
            .frame(width: 60, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .opacity(model.isSelectable(item) ? 1 : 0.55)
        .help("\(item.url.path)\n\(item.fileCount) files")
        .contextMenu {
            Button("Quick Look", action: onQuickLook)
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.url.path, forType: .string)
            }
            Divider()
            if item.duplicateGroup != nil, !item.isKeptDuplicate {
                Button("Keep This Copy Instead") { model.keepDuplicate(item) }
            }
            if let blockingApp, !item.isReportOnly {
                Button("Quit \(blockingApp)") { model.quitApp(owning: item) }
            }
            Button("Always Ignore") { model.addExclusions([item.url]) }
        }
    }
}
