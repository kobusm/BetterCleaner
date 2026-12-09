import Foundation

/// A snapshot of running apps, used to leave their caches alone while they're open.
/// The app layer fills it from `NSWorkspace`; tests build it by hand.
public struct RunningApps: Sendable, Equatable {
    /// Lowercased bundle ID → display name.
    private let apps: [String: String]

    public static let none = RunningApps([:])

    /// - Parameter apps: bundle ID → display name.
    public init(_ apps: [String: String]) {
        var lowered: [String: String] = [:]
        for (id, name) in apps { lowered[id.lowercased()] = name }
        self.apps = lowered
    }

    public var isEmpty: Bool { apps.isEmpty }

    /// The name of the running app that owns `item`, or nil if it's free to clean.
    ///
    /// Matches the exact bundle ID, and related IDs in either direction, so
    /// `com.apple.Safari.SafeBrowsing` is blocked while `com.apple.Safari` runs, and
    /// `com.google.Chrome` is blocked while only `com.google.Chrome.helper` runs.
    public func blockingApp(for item: ScanItem) -> String? {
        guard let owner = item.ownerBundleID?.lowercased() else { return nil }
        if let name = apps[owner] { return name }
        for (id, name) in apps where owner.hasPrefix(id + ".") || id.hasPrefix(owner + ".") {
            return name
        }
        return nil
    }
}
