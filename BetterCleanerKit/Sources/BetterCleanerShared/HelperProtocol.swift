import Foundation

public enum HelperConstants {
    /// Mach service the helper listens on (also its launchd label).
    public static let machServiceName = "com.bettercleaner.helper"
    /// File name in BetterCleaner.app/Contents/Library/LaunchDaemons.
    public static let launchDaemonPlistName = "com.bettercleaner.helper.plist"
    /// The only app allowed to connect (plus the helper's own team ID, checked by the helper).
    public static let appBundleIdentifier = "com.bettercleaner.app"
    /// The helper's own signing identifier; the app checks it before sending anything.
    public static let helperIdentifier = "com.bettercleaner.helper"
    /// Bump when the protocol changes, so the app can tell an outdated helper apart.
    public static let protocolVersion = 1
    /// Most paths accepted in one call.
    public static let maximumPathsPerCall = 1_000
}

/// The helper's whole interface: it can move paths to the caller's Trash, nothing else.
@objc public protocol BetterCleanerHelperProtocol {
    /// For each path, in order: `trashedPaths[i]` is where it went ("" if it failed) and
    /// `errors[i]` is why it failed ("" if it worked).
    func moveToTrash(paths: [String], reply: @escaping (_ trashedPaths: [String], _ errors: [String]) -> Void)

    func protocolVersion(reply: @escaping (Int) -> Void)
}
