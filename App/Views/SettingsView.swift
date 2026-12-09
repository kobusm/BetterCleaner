import SwiftUI
import UniformTypeIdentifiers
import BetterCleanerKit

/// ⌘, — exclusions the user manages, and the built-in list they can't change.
struct SettingsView: View {
    var body: some View {
        TabView {
            ScanningSettings()
                .tabItem { Label("Scanning", systemImage: "magnifyingglass") }
            ExclusionsSettings()
                .tabItem { Label("Exclusions", systemImage: "eye.slash") }
            ProtectedSettings()
                .tabItem { Label("Protected", systemImage: "lock.shield") }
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
