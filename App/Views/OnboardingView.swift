import SwiftUI
import BetterCleanerKit

/// Walks the user through granting Full Disk Access, which apps can't request themselves.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onContinueWithout: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield").font(.system(size: 36)).foregroundStyle(.tint)
                VStack(alignment: .leading) {
                    Text("Allow Full Disk Access").font(.title2.weight(.semibold))
                    Text("So BetterCleaner can see every cache and log on your Mac.")
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Step(number: 1, text: "Open System Settings › Privacy & Security › Full Disk Access.")
                Step(number: 2, text: "Turn on BetterCleaner. If it isn't listed, click + and choose it, or drag it in from Finder.")
                Step(number: 3, text: "Come back here. If it still says off, quit and reopen BetterCleaner.")
            }

            Text("BetterCleaner only reads files to measure them, and only moves the ones you approve to the Trash. Nothing leaves your Mac.")
                .font(.callout).foregroundStyle(.secondary)

            statusLine

            HStack {
                Button("Continue Without") {
                    onContinueWithout()
                    dismiss()
                }
                Spacer()
                Button("Show App in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
                Button("Open System Settings") {
                    NSWorkspace.shared.open(FullDiskAccess.settingsURL)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshPermissions()
            if model.fullDiskAccess == .granted { dismiss() }
        }
    }

    @ViewBuilder private var statusLine: some View {
        switch model.fullDiskAccess {
        case .granted:
            Label("Full Disk Access is on.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .denied:
            Label("Full Disk Access is off.", systemImage: "xmark.circle.fill").foregroundStyle(.orange)
        case .unknown:
            Label("Couldn't tell whether Full Disk Access is on.", systemImage: "questionmark.circle")
                .foregroundStyle(.secondary)
        }
    }
}

private struct Step: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.callout.weight(.bold))
                .frame(width: 22, height: 22)
                .background(.tint.opacity(0.15), in: Circle())
            Text(text)
        }
    }
}
