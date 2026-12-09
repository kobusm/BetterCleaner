import Foundation

/// Full Disk Access can't be requested in code. We detect it by trying to list folders that need it.
public enum FullDiskAccess {
    public enum Status: Sendable, Equatable {
        case granted
        case denied
        /// None of the probe folders exist, so we can't tell.
        case unknown
    }

    /// Opens System Settings › Privacy & Security › Full Disk Access.
    public static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    )!

    public static func check(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Status {
        let probes = [
            "Library/Safari",
            "Library/Mail",
            "Library/Messages",
            "Library/Containers/com.apple.Safari",
        ].map { home.appending(path: $0).path }

        var sawDenied = false
        for probe in probes {
            do {
                _ = try FileManager.default.contentsOfDirectory(atPath: probe)
                return .granted
            } catch let error as CocoaError where error.code == .fileReadNoPermission {
                sawDenied = true
            } catch {
                continue // probably doesn't exist
            }
        }
        return sawDenied ? .denied : .unknown
    }
}

public struct DiskSpace: Sendable, Equatable {
    public let total: Int64
    public let available: Int64
    public var used: Int64 { max(0, total - available) }

    public init(total: Int64, available: Int64) {
        self.total = total
        self.available = available
    }

    /// Space on the volume holding `url` (defaults to the home folder's data volume).
    /// "Available" includes purgeable space macOS would free on demand, matching Finder.
    public static func current(
        for url: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> DiskSpace? {
        #if os(macOS)
        let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ])
        guard let total = values?.volumeTotalCapacity,
              let available = values?.volumeAvailableCapacityForImportantUsage
        else { return nil }
        return DiskSpace(total: Int64(total), available: available)
        #else
        return nil
        #endif
    }
}
