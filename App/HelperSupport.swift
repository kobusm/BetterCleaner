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
    case refused(String)
    case noAnswer
    case skipped(String)
    case notOurHelper

    var errorDescription: String? {
        switch self {
        case let .unavailable(reason): "The BetterCleaner helper couldn't be reached: \(reason)"
        case let .refused(reason): reason
        case .noAnswer:
            "The BetterCleaner helper didn't answer within \(Int(HelperClient.replyTimeout)) seconds. "
                + "Check that BetterCleaner is allowed in System Settings › General › Login Items."
        case let .skipped(reason): "Skipped, because the helper didn't respond earlier in this cleanup. \(reason)"
        case .notOurHelper: "The helper isn't signed by the same developer as this app, so nothing was sent to it."
        }
    }
}

/// Talks to the helper over XPC. Blocks the calling thread: only call it off the main thread
/// (the Cleaner does).
enum HelperClient {
    /// How long to wait for the helper. Moving one item is a rename, so a healthy helper answers in
    /// well under a second, even when launchd has to start it first.
    static let replyTimeout: TimeInterval = 20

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

        // Not synchronousRemoteObjectProxy: that waits forever if launchd never starts the helper
        // (for example when it isn't allowed in Login Items), which froze cleaning mid-way.
        let reply = HelperReply<(trashed: [String], errors: [String])>()
        let proxy = connection.remoteObjectProxyWithErrorHandler { error in
            reply.deliver(.failure(error))
        }
        guard let helper = proxy as? BetterCleanerHelperProtocol else {
            throw HelperClientError.unavailable("unexpected interface")
        }
        helper.moveToTrash(paths: [url.path]) { trashed, errors in
            reply.deliver(.success((trashed, errors)))
        }

        guard let answer = reply.wait(timeout: replyTimeout) else { throw HelperClientError.noAnswer }
        let result: (trashed: [String], errors: [String])
        do {
            result = try answer.get()
        } catch {
            throw HelperClientError.unavailable(error.localizedDescription)
        }
        guard result.trashed.count == 1, result.errors.count == 1 else {
            throw HelperClientError.unavailable("unexpected answer")
        }
        if !result.errors[0].isEmpty { throw HelperClientError.refused(result.errors[0]) }
        return URL(fileURLWithPath: result.trashed[0])
    }
}

/// Moves to the Trash as the user when possible; if that's refused for lack of permission and
/// the helper is installed, asks the helper instead. Make one per cleanup: once the helper has
/// failed to answer, the remaining items needing it fail at once instead of each waiting.
struct AppTrasher: Trasher {
    let helperEnabled: Bool
    private let standard = FileManagerTrasher()
    private let gate = HelperGate()

    init(helperEnabled: Bool) {
        self.helperEnabled = helperEnabled
    }

    func moveToTrash(_ url: URL) throws -> URL? {
        do {
            return try standard.moveToTrash(url)
        } catch where helperEnabled && Self.isPermissionError(error) {
            if let reason = gate.skipReason { throw HelperClientError.skipped(reason) }
            do {
                return try HelperClient.moveToTrash(url)
            } catch let error as HelperClientError {
                // The helper itself refusing one item is fine; not reaching it at all stops further tries.
                switch error {
                case .noAnswer, .unavailable: gate.markUnreachable(error.localizedDescription)
                case .refused, .skipped, .notOurHelper: break
                }
                throw error
            }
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
