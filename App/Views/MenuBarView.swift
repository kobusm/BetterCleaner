import SwiftUI
import BetterCleanerKit

enum MenuBarSettings {
    static let showMenuBarExtraKey = "showMenuBarExtra"
    static let showFreeSpaceKey = "menuBarShowsFreeSpace"
}

/// The menu bar icon: a drive, plus free space unless the user turned that off.
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @AppStorage(MenuBarSettings.showFreeSpaceKey) private var showFreeSpace = true

    var body: some View {
        if showFreeSpace, let space = model.diskSpace {
            Text("\(Image(systemName: "internaldrive")) \(Bytes.compact(space.available))")
                .monospacedDigit()
        } else {
            Image(systemName: "internaldrive")
        }
    }
}

/// The window that opens from the menu bar: disk space, the last scan, Quick Scan.
struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            diskSpace
            Divider()
            scanStatus
            actions
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 300)
        .onAppear { model.refreshDiskSpace() }
    }

    private var diskSpace: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let space = model.diskSpace {
                HStack(alignment: .firstTextBaseline) {
                    Text(Bytes.string(space.available)).font(.title2.weight(.semibold)).monospacedDigit()
                    Text("free of \(Bytes.string(space.total))").foregroundStyle(.secondary)
                }
                ProgressView(value: Double(space.used), total: Double(max(space.total, 1)))
                    .tint(Double(space.available) / Double(max(space.total, 1)) < 0.1 ? Color.red : Color.accentColor)
            } else {
                Text("Disk space unavailable").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var scanStatus: some View {
        if model.isScanning {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(model.lastScanWasQuick ? "Quick scan in progress…" : "Scanning…")
                Spacer()
                Button("Stop") { model.cancelScan() }.controlSize(.small)
            }
        } else if model.isCleaning {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Moving items to the Trash…")
            }
        } else if let summary = model.lastSummary {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Bytes.string(summary.reclaimableBytes)).font(.headline).monospacedDigit()
                    Text("can be cleaned").foregroundStyle(.secondary)
                }
                Text("\(Bytes.string(summary.safeBytes)) of it is Safe.")
                    .font(.callout).foregroundStyle(.secondary)
                Text("\(summary.isQuick ? "Quick scan" : "Full scan") \(summary.date, format: .relative(presentation: .named))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            Text("No scan yet. A quick scan checks caches, logs, temporary files and developer junk in a few seconds.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actions: some View {
        HStack {
            Button {
                model.startScan(quick: true)
            } label: {
                Label("Quick Scan", systemImage: "bolt")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isScanning || model.isCleaning)

            Spacer()

            Button(model.hasResults ? "Review…" : "Open BetterCleaner") { openMainWindow() }
        }
    }

    private var footer: some View {
        HStack {
            SettingsLink { Text("Settings…") }
                .buttonStyle(.link)
            Spacer()
            Button("Quit BetterCleaner") { NSApp.terminate(nil) }
                .buttonStyle(.link)
        }
        .font(.callout)
    }

    private func openMainWindow() {
        openWindow(id: BetterCleanerApp.mainWindowID)
        NSApp.activate()
    }
}
