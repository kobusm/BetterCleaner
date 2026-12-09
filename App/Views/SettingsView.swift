import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers
import BetterCleanerKit

/// ⌘, — exclusions the user manages, and the built-in list they can't change.
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            ScanningSettings()
                .tabItem { Label("Scanning", systemImage: "magnifyingglass") }
            ExclusionsSettings()
                .tabItem { Label("Exclusions", systemImage: "eye.slash") }
            ProtectedSettings()
                .tabItem { Label("Protected", systemImage: "lock.shield") }
            HelperSettings()
                .tabItem { Label("Helper", systemImage: "key") }
        }
        .frame(width: 560, height: 480)
    }
}

private struct ScanningSettings: View {
    @AppStorage(ScanSettings.largeFileMBKey) private var largeFileMB = ScanSettings.defaultLargeFileMB
    @AppStorage(ScanSettings.oldFileMonthsKey) private var oldFileMonths = ScanSettings.defaultOldFileMonths
    @AppStorage(ScanSettings.oldFileMinimumMBKey) private var oldFileMinimumMB = ScanSettings.defaultOldFileMinimumMB
    @AppStorage(ScanSettings.nodeModulesDaysKey) private var nodeModulesDays = ScanSettings.defaultNodeModulesDays
    @AppStorage(ScanSettings.duplicateMinimumMBKey) private var duplicateMinimumMB = ScanSettings.defaultDuplicateMinimumMB

    var body: some View {
        Form {
            Section("Large & Old Files") {
                Picker("Large means at least", selection: $largeFileMB) {
                    ForEach([100, 250, 500, 1000, 2000, 5000], id: \.self) { Text(Self.megabytes($0)).tag($0) }
                }
                Picker("Old means not opened for", selection: $oldFileMonths) {
                    ForEach([3, 6, 12, 24, 36], id: \.self) { Text(Self.duration(months: $0)).tag($0) }
                }
                Picker("Only list old files bigger than", selection: $oldFileMinimumMB) {
                    ForEach([10, 50, 100, 250], id: \.self) { Text(Self.megabytes($0)).tag($0) }
                }
            }
            Section("Duplicates") {
                Picker("Only compare files bigger than", selection: $duplicateMinimumMB) {
                    ForEach([1, 10, 50, 100], id: \.self) { Text(Self.megabytes($0)).tag($0) }
                }
            }
            Section("Developer Junk") {
                Picker("Offer node_modules of projects untouched for", selection: $nodeModulesDays) {
                    ForEach([30, 60, 90, 180, 365], id: \.self) { Text("\($0) days").tag($0) }
                }
            }
            Section {
                Button("Restore Defaults") {
                    largeFileMB = ScanSettings.defaultLargeFileMB
                    oldFileMonths = ScanSettings.defaultOldFileMonths
                    oldFileMinimumMB = ScanSettings.defaultOldFileMinimumMB
                    nodeModulesDays = ScanSettings.defaultNodeModulesDays
                    duplicateMinimumMB = ScanSettings.defaultDuplicateMinimumMB
                }
            } footer: {
                Text("Changes apply to the next scan.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    static func duration(months: Int) -> String {
        guard months % 12 == 0 else { return "\(months) months" }
        let years = months / 12
        return years == 1 ? "1 year" : "\(years) years"
    }

    static func megabytes(_ mb: Int) -> String {
        mb >= 1000 ? "\(mb / 1000) GB" : "\(mb) MB"
    }
}

private struct ExclusionsSettings: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Set<URL> = []
    @State private var importing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("BetterCleaner never offers these files and folders, or anything inside them.")
                .foregroundStyle(.secondary)

            List(selection: $selection) {
                ForEach(model.exclusions, id: \.self) { url in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                            .resizable().frame(width: 16, height: 16)
                        Text(url.path).lineLimit(1).truncationMode(.middle)
                        if !FileManager.default.fileExists(atPath: url.path) {
                            Text("missing").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(url)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .overlay {
                if model.exclusions.isEmpty {
                    Text("No exclusions. Add folders here, or right-click an item and choose Always Ignore.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding()
                }
            }
            .onDeleteCommand { removeSelected() }

            HStack(spacing: 0) {
                Button { importing = true } label: { Image(systemName: "plus").frame(width: 20) }
                Button { removeSelected() } label: { Image(systemName: "minus").frame(width: 20) }
                    .disabled(selection.isEmpty)
                Spacer()
                Text("Removing an exclusion takes effect on the next scan.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(20)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder, .item],
                      allowsMultipleSelection: true) { result in
            if case let .success(urls) = result { model.addExclusions(urls) }
        }
    }

    private func removeSelected() {
        model.removeExclusions(selection)
        selection = []
    }
}

private struct ProtectedSettings: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("These are never scanned or moved, whatever you select. This list can't be changed.")
                .foregroundStyle(.secondary)
            List(NeverTouchList.protectedLocationDescriptions, id: \.self) { location in
                Label(location, systemImage: "lock")
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
        }
        .padding(20)
    }
}

/// Install, check and remove the privileged helper.
private struct HelperSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let helper = model.helper
        Form {
            Section {
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        Image(systemName: helper.isEnabled ? "checkmark.circle.fill" : "exclamationmark.circle")
                            .foregroundStyle(helper.isEnabled ? Color.green : Color.orange)
                        Text(helper.statusText).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let error = helper.lastError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                HStack {
                    switch helper.status {
                    case .enabled:
                        Button("Remove Helper", role: .destructive) { helper.uninstall() }
                    case .requiresApproval:
                        Button("Open Login Items…") { helper.openLoginItems() }
                        Button("Check Again") { helper.refresh() }
                    default:
                        Button("Install Helper…") { helper.install() }
                    }
                }
            } footer: {
                Text("""
                The helper lets BetterCleaner clean system-wide caches and logs, old files in \
                /private/var/tmp, launch daemons left by removed apps, and apps in /Applications owned by \
                the system. It runs as an administrator, but it can only move items from those folders into \
                your Trash, never delete them, and it refuses anything macOS protects. \
                macOS asks you to allow it once in System Settings › General › Login Items.
                """)
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { helper.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            helper.refresh()
        }
    }
}

/// Menu bar options.
private struct GeneralSettings: View {
    @AppStorage(MenuBarSettings.showMenuBarExtraKey) private var showMenuBarExtra = true
    @AppStorage(MenuBarSettings.showFreeSpaceKey) private var showFreeSpace = true

    var body: some View {
        Form {
            Section {
                Toggle("Show BetterCleaner in the menu bar", isOn: $showMenuBarExtra)
                Toggle("Show free space next to the icon", isOn: $showFreeSpace)
                    .disabled(!showMenuBarExtra)
            } footer: {
                Text("""
                The menu bar shows free disk space and what the last scan found, and runs a Quick Scan \
                (caches, logs, temporary files and developer junk) in a few seconds. \
                With the menu bar item hidden, BetterCleaner quits when you close its window.
                """)
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
