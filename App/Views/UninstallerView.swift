import SwiftUI
import BetterCleanerKit

/// Pick an app on the left; see and remove it and its files on the right.
struct UninstallerView: View {
    @Environment(UninstallerModel.self) private var uninstaller
    @Environment(AppModel.self) private var model
    @Environment(\.modelContext) private var modelContext
    @State private var confirming = false

    var body: some View {
        @Bindable var uninstaller = uninstaller
        HSplitView {
            appList
                .frame(minWidth: 240, idealWidth: 280, maxWidth: 380)
            planPane
                .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Uninstaller")
        .searchable(text: $uninstaller.searchText, placement: .toolbar, prompt: "Search apps")
        .task {
            if uninstaller.apps.isEmpty { uninstaller.loadApps(ownBundleIDs: model.ownBundleIDs) }
        }
        .onAppear { uninstaller.helperEnabled = model.helper.isEnabled }
        .onChange(of: model.helper.isEnabled) { uninstaller.helperEnabled = model.helper.isEnabled }
        .onChange(of: uninstaller.selectedAppURL) {
            uninstaller.loadPlan(exclusions: model.exclusions, ownBundleIDs: model.ownBundleIDs)
        }
        .sheet(isPresented: $confirming) {
            if let app = uninstaller.selectedApp {
                UninstallConfirmationView(app: app, items: uninstaller.selectedPlanItems) {
                    uninstaller.uninstall(exclusions: model.exclusions, ownBundleIDs: model.ownBundleIDs,
                                          modelContext: modelContext)
                }
            }
        }
    }

    private var appList: some View {
        @Bindable var uninstaller = uninstaller
        return Group {
            if uninstaller.isLoadingApps {
                ProgressView("Finding apps…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(uninstaller.filteredApps, selection: $uninstaller.selectedAppURL) { app in
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                            .resizable().frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name).lineLimit(1)
                            if let version = app.version {
                                Text(version).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if let size = uninstaller.sizes[app.url] {
                            Text(Bytes.string(size)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    .tag(app.url)
                }
            }
        }
    }

    @ViewBuilder private var planPane: some View {
        if let message = uninstaller.message, uninstaller.selectedApp == nil {
            ContentUnavailableView("Done", systemImage: "checkmark.circle", description: Text(message))
        } else if let app = uninstaller.selectedApp {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                        .resizable().frame(width: 48, height: 48)
                    VStack(alignment: .leading) {
                        Text(app.name).font(.title2.weight(.semibold))
                        Text(app.bundleID ?? "No bundle identifier").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding()

                Divider()

                if uninstaller.isPlanning {
                    ProgressView("Looking for related files…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = uninstaller.planError {
                    ContentUnavailableView("Can't remove this app", systemImage: "nosign",
                                           description: Text(error))
                } else {
                    List(uninstaller.plan) { item in
                        PlanRow(item: item)
                    }
                }

                Divider()

                HStack {
                    if let message = uninstaller.message {
                        Text(message).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer()
                    if uninstaller.isUninstalling {
                        ProgressView().controlSize(.small)
                        Text("Removing…")
                    } else {
                        Button("Uninstall \(Bytes.string(uninstaller.selectedPlanBytes))…", role: .destructive) {
                            confirming = true
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(uninstaller.planSelection.isEmpty || uninstaller.isPlanning
                                  || uninstaller.planError != nil)
                    }
                }
                .padding()
            }
        } else {
            ContentUnavailableView("Choose an app", systemImage: "app.dashed",
                                   description: Text("Apps that come with macOS aren't listed."))
        }
    }
}

private struct PlanRow: View {
    @Environment(UninstallerModel.self) private var uninstaller
    let item: ScanItem

    var body: some View {
        HStack(spacing: 10) {
            Toggle("Select", isOn: Binding(
                get: { uninstaller.isPlanItemSelected(item) },
                set: { uninstaller.setPlanItem(item, selected: $0) }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .disabled(!uninstaller.canSelect(item))

            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable().frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayName).lineLimit(1).truncationMode(.middle)
                if uninstaller.canSelect(item) {
                    Text(item.reason).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text("Needs the BetterCleaner helper (Settings › Helper).")
                        .font(.caption).foregroundStyle(.orange).lineLimit(1)
                }
            }
            Spacer()
            Text(Bytes.string(item.size)).monospacedDigit().frame(minWidth: 72, alignment: .trailing)
            TierBadge(tier: item.tier).frame(width: 60, alignment: .trailing)
        }
        .help(item.url.path)
        .contextMenu {
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        }
    }
}

private struct UninstallConfirmationView: View {
    @Environment(\.dismiss) private var dismiss
    let app: InstalledApp
    let items: [ScanItem]
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Remove \(app.name)?").font(.title2.weight(.semibold))
            Text("\(items.count) items, \(Bytes.string(items.reduce(0) { $0 + $1.size })), will be moved to the Trash.")
            if items.contains(where: { $0.tier == .risky }) {
                Label("You've included items marked Risky. Check them before continuing.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            Text("\(app.name) will be asked to quit first. You can put everything back from the Trash until you empty it.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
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
