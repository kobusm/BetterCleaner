import SwiftUI
import BetterCleanerKit

enum SidebarItem: Hashable {
    case overview
    case review
    case category(CleanupCategory)
    case uninstaller
    case history
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var sidebarSelection: SidebarItem? = .overview
    @State private var showOnboarding = false
    @AppStorage("fullDiskAccessOnboardingDismissed") private var onboardingDismissed = false

    var body: some View {
        NavigationSplitView {
            List(selection: $sidebarSelection) {
                Section {
                    Label("Overview", systemImage: "internaldrive").tag(SidebarItem.overview)
                    Label("Review All", systemImage: "checklist")
                        .badge(model.selection.count)
                        .tag(SidebarItem.review)
                }
                Section("Categories") {
                    ForEach(model.categories) { category in
                        HStack {
                            Label(category.title, systemImage: category.systemImage)
                            Spacer()
                            CategoryTrailing(category: category)
                        }
                        .tag(SidebarItem.category(category))
                    }
                }
                Section("Tools") {
                    Label("Uninstaller", systemImage: CleanupCategory.uninstaller.systemImage)
                        .tag(SidebarItem.uninstaller)
                    Label("History", systemImage: "clock.arrow.circlepath").tag(SidebarItem.history)
                }
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 240)
        } detail: {
            switch sidebarSelection ?? .overview {
            case .overview:
                OverviewView(
                    onReview: { sidebarSelection = .review },
                    onShowOnboarding: { showOnboarding = true }
                )
            case .review:
                ReviewListView(title: "Review All", categories: model.categories)
            case let .category(category):
                ReviewListView(title: category.title, categories: [category])
            case .uninstaller:
                UninstallerView()
            case .history:
                HistoryView()
            }
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingView(onContinueWithout: { onboardingDismissed = true })
        }
        .onAppear {
            if model.fullDiskAccess != .granted, !onboardingDismissed { showOnboarding = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshPermissions()
            model.refreshDiskSpace()
        }
    }
}

/// Spinner while scanning, size when done.
private struct CategoryTrailing: View {
    @Environment(AppModel.self) private var model
    let category: CleanupCategory

    var body: some View {
        switch model.status[category] ?? .idle {
        case .scanning:
            ProgressView().controlSize(.small)
        case .done:
            Text(Bytes.string(model.reclaimable(in: category)))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        case .failed:
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
        case .idle:
            EmptyView()
        }
    }
}
