import SwiftUI
import SwiftData

@main
struct BetterCleanerApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("BetterCleaner") {
            ContentView()
                .environment(model)
                .frame(minWidth: 860, minHeight: 540)
        }
        .modelContainer(for: CleanupRun.self)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Scan") { model.startScan() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(model.isScanning || model.isCleaning)
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}
