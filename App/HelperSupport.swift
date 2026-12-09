import Foundation
import Observation
import ServiceManagement
import BetterCleanerKit

/// Installs and tracks the privileged helper (a launchd daemon registered with SMAppService).
/// macOS asks the user to approve it once in System Settings › General › Login Items.
@MainActor
@Observable
final class HelperManager {
    private(set) var status: SMAppService.Status = .notRegistered
    private(set) var lastError: String?

    private let service = SMAppService.daemon(plistName: HelperConstants.launchDaemonPlistName)

    init() { refresh() }

    var isEnabled: Bool { status == .enabled }

    var statusText: String {
        switch status {
        case .enabled: "Installed and allowed."
        case .requiresApproval: "Waiting for your approval in System Settings › General › Login Items."
        case .notRegistered: "Not installed. System caches, system logs and root-owned apps can't be cleaned."
        case .notFound: "The helper is missing from the app. Reinstall BetterCleaner."
        @unknown default: "Unknown status."
        }
    }

    func refresh() {
        status = service.status
    }

    func install() {
        lastError = nil
        do {
            try service.register()
        } catch {
            lastError = error.localizedDescription
        }
        refresh()
        if status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    func uninstall() {
        lastError = nil
        Task {
            do {
                try await service.unregister()
            } catch {
                lastError = error.localizedDescription
            }
            refresh()
        }
    }

    func openLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

enum HelperClientError: LocalizedError {
    case unavailable(String)
    case notOurHelper

    var errorDescription: String? {
        switch self {
        case let .unavailable(reason): "The BetterCleaner helper couldn't be reached: \(reason)"
        case .notOurHelper: "The helper isn't signed by the same developer as this app, so nothing was sent to it."
        }
    }
}

/// Talks to the helper over XPC. Synchronous: only call it off the main thread (the Cleaner does).
enum HelperClient {
    /// Moves one item to the user's Trash as root. Returns where it went.
    static func moveToTrash(_ url: URL) throws -> URL {
        guard let team = CodeSigning.ownTeamIdentifier(),
              let requirement = CodeSigning.requirement(identifier: HelperConstants.helperIdentifier, team: team)
        else { throw HelperClientError.notOurHelper }

        let connection = NSXPCConnection(machServiceName: HelperConstants.machServiceName, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: BetterCleanerHelperProtocol.self)
        connection.setCodeSigningRequirement(requirement)
        connection.resume()
        defer { connection.invalidate() }

        var connectionError: Error?
        var result: (trashed: [String], errors: [String])?
        let proxy = connection.synchronousRemoteObjectProxyWithErrorHandler { error in
            connectionError = error
        }
        guard let helper = proxy as? BetterCleanerHelperProtocol else {
            throw HelperClientError.unavailable("unexpected interface")
        }
        helper.moveToTrash(paths: [url.path]) { trashed, errors in
            result = (trashed, errors)
        }

        if let connectionError { throw HelperClientError.unavailable(connectionError.localizedDescription) }
        guard let result, result.trashed.count == 1, result.errors.count == 1 else {
            throw HelperClientError.unavailable("no answer")
        }
        if !result.errors[0].isEmpty { throw HelperClientError.unavailable(result.errors[0]) }
        return URL(fileURLWithPath: result.trashed[0])
    }
}

/// Moves to the Trash as the user when possible; if that's refused for lack of permission and
/// the helper is installed, asks the helper instead.
struct AppTrasher: Trasher {
    let helperEnabled: Bool
    private let standard = FileManagerTrasher()

    func moveToTrash(_ url: URL) throws -> URL? {
        do {
            return try standard.moveToTrash(url)
        } catch where helperEnabled && Self.isPermissionError(error) {
            return try HelperClient.moveToTrash(url)
        }
    }

    static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain,
           nsError.code == NSFileWriteNoPermissionError || nsError.code == NSFileReadNoPermissionError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(EACCES) || nsError.code == Int(EPERM) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionError(underlying)
        }
        return false
    }
}
