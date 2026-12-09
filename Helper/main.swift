import Foundation
import BetterCleanerShared

// BetterCleanerHelper: a launchd daemon that runs as root and does exactly one thing:
// move items from system cache, log, launch and app folders into the *calling* user's Trash.
//
// - It only accepts connections from BetterCleaner.app signed by the same team as the helper
//   (and none at all if the helper itself has no team signature).
// - It re-checks every path itself (PrivilegedTrashPolicy) instead of trusting the app.
// - It exits once idle; launchd starts it again on the next request, so an updated app
//   always gets its updated helper.

final class HelperService: NSObject, BetterCleanerHelperProtocol {
    let callerUID: uid_t

    init(callerUID: uid_t) {
        self.callerUID = callerUID
    }

    func protocolVersion(reply: @escaping (Int) -> Void) {
        reply(HelperConstants.protocolVersion)
    }

    func moveToTrash(paths: [String], reply: @escaping ([String], [String]) -> Void) {
        func refuseAll(_ message: String) {
            reply(paths.map { _ in "" }, paths.map { _ in message })
        }
        guard paths.count <= HelperConstants.maximumPathsPerCall else {
            return refuseAll("Too many items in one request.")
        }
        guard callerUID != 0, let home = Self.homeDirectory(of: callerUID) else {
            return refuseAll(PrivilegedTrashError.trashUnavailable.localizedDescription)
        }
        let policy = PrivilegedTrashPolicy(callerHome: URL(fileURLWithPath: home, isDirectory: true))
        let mover = PrivilegedTrashMover(
            policy: policy,
            trashDirectory: (home as NSString).appendingPathComponent(".Trash"),
            trashOwner: callerUID
        )

        var trashed: [String] = []
        var errors: [String] = []
        for path in paths {
            do {
                let destination = try mover.move(path)
                trashed.append(destination)
                errors.append("")
                NSLog("BetterCleanerHelper: uid %u moved %@ to %@", callerUID, path, destination)
            } catch {
                trashed.append("")
                errors.append(error.localizedDescription)
                NSLog("BetterCleanerHelper: uid %u refused %@: %@", callerUID, path, error.localizedDescription)
            }
        }
        reply(trashed, errors)
    }

    static func homeDirectory(of uid: uid_t) -> String? {
        guard let entry = getpwuid(uid), let dir = entry.pointee.pw_dir else { return nil }
        let home = String(cString: dir)
        return home.hasPrefix("/") && home != "/" ? home : nil
    }
}

final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    static let idleExitDelay: TimeInterval = 30

    let requirement: String?
    private let queue = DispatchQueue(label: "com.bettercleaner.helper.connections")
    private var openConnections = 0
    private var generation = 0

    init(teamIdentifier: String?) {
        requirement = teamIdentifier.flatMap {
            CodeSigning.requirement(identifier: HelperConstants.appBundleIdentifier, team: $0)
        }
        super.init()
        scheduleIdleExit()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard let requirement else {
            NSLog("BetterCleanerHelper: not signed with a team ID; refusing all connections.")
            return false
        }
        // The system checks this on every message; a client that doesn't match is cut off.
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: BetterCleanerHelperProtocol.self)
        connection.exportedObject = HelperService(callerUID: connection.effectiveUserIdentifier)
        connection.invalidationHandler = { [weak self] in self?.connectionClosed() }
        queue.sync {
            openConnections += 1
            generation += 1
        }
        connection.resume()
        return true
    }

    private func connectionClosed() {
        queue.sync { openConnections -= 1 }
        scheduleIdleExit()
    }

    private func scheduleIdleExit() {
        let scheduled = queue.sync { generation }
        queue.asyncAfter(deadline: .now() + Self.idleExitDelay) { [weak self] in
            guard let self, openConnections <= 0, generation == scheduled else { return }
            exit(0)
        }
    }
}

let delegate = ListenerDelegate(teamIdentifier: CodeSigning.ownTeamIdentifier())
let listener = NSXPCListener(machServiceName: HelperConstants.machServiceName)
listener.delegate = delegate
listener.resume()
dispatchMain()
