import SwiftUI
import SwiftData

@main
struct BetterCleanerApp: App {
    static let mainWindowID = "main"
    // Hosted on Cloudflare Pages from site/ (see wrangler.toml).
    static let supportURL = URL(string: "https://bettercleaner-app.pages.dev/")!
    static let privacyURL = URL(string: "https://bettercleaner-app.pages.dev/privacy")!

    @State private var model = AppModel()
    @State private var uninstaller = UninstallerModel()
    @AppStorage(MenuBarSettings.showMenuBarExtraKey) private var showMenuBarExtra = true

    var body: some Scene {
        // A single window, so "Open BetterCleaner" in the menu bar brings it back instead of adding another.
        Window("BetterCleaner", id: Self.mainWindowID) {
            ContentView()
                .environment(model)
                .environment(uninstaller)
                .frame(minWidth: 860, minHeight: 540)
        }
        .modelContainer(for: CleanupRun.self)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Scan") { model.startScan() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(model.isScanning || model.isCleaning)
                Button("Quick Scan") { model.startScan(quick: true) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.isScanning || model.isCleaning)
            }
            CommandGroup(replacing: .help) {
                Link("BetterCleaner Support", destination: Self.supportURL)
                Link("Privacy Policy", destination: Self.privacyURL)
            }
        }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuBarView()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}
