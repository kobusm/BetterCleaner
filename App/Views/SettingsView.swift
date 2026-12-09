import SwiftUI
import UniformTypeIdentifiers
import BetterCleanerKit

/// ⌘, — exclusions the user manages, and the built-in list they can't change.
struct SettingsView: View {
    var body: some View {
        TabView {
            ExclusionsSettings()
                .tabItem { Label("Exclusions", systemImage: "eye.slash") }
            ProtectedSettings()
                .tabItem { Label("Protected", systemImage: "lock.shield") }
        }
        .frame(width: 560, height: 400)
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
