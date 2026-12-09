import Foundation

public struct SimulatorDevice: Sendable, Equatable {
    public let name: String
    /// "iOS 16.4", derived from the runtime identifier.
    public let runtime: String
    /// The device's folder (parent of its `data` folder).
    public let deviceDirectory: URL
    public let isAvailable: Bool
}

/// Lists simulator devices. A protocol so tests don't need Xcode.
public protocol SimulatorListing: Sendable {
    func devices() -> [SimulatorDevice]
}

/// Asks `xcrun simctl` for devices. Does nothing unless full Xcode is selected, because running
/// `xcrun` without developer tools pops up macOS's "install command line tools" dialog.
public struct SimctlSimulatorListing: SimulatorListing {
    public init() {}

    public func devices() -> [SimulatorDevice] {
        #if os(macOS)
        guard let developerDir = run("/usr/bin/xcode-select", ["-p"]).flatMap({ String(data: $0, encoding: .utf8) }),
              developerDir.contains(".app/Contents/Developer"),
              let json = run("/usr/bin/xcrun", ["simctl", "list", "devices", "--json"])
        else { return [] }
        return Self.parse(json)
        #else
        return []
        #endif
    }

    /// Parses `simctl list devices --json`.
    public static func parse(_ data: Data) -> [SimulatorDevice] {
        struct Listing: Decodable {
            struct Device: Decodable {
                let name: String
                let dataPath: String?
                let isAvailable: Bool?
            }
            let devices: [String: [Device]]
        }
        guard let listing = try? JSONDecoder().decode(Listing.self, from: data) else { return [] }
        return listing.devices.flatMap { runtimeID, devices in
            devices.compactMap { device -> SimulatorDevice? in
                guard let dataPath = device.dataPath else { return nil }
                return SimulatorDevice(
                    name: device.name,
                    runtime: runtimeName(runtimeID),
                    deviceDirectory: URL(fileURLWithPath: dataPath).deletingLastPathComponent(),
                    isAvailable: device.isAvailable ?? true
                )
            }
        }
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-16-4" → "iOS 16.4"
    static func runtimeName(_ id: String) -> String {
        let last = id.split(separator: ".").last.map(String.init) ?? id
        guard let dash = last.firstIndex(of: "-") else { return last }
        let platform = last[..<dash]
        let version = last[last.index(after: dash)...].replacingOccurrences(of: "-", with: ".")
        return "\(platform) \(version)"
    }

    #if os(macOS)
    private func run(_ tool: String, _ arguments: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }
    #endif
}

/// Fixed answers, for tests.
public struct FixedSimulatorListing: SimulatorListing {
    let list: [SimulatorDevice]
    public init(_ list: [SimulatorDevice] = []) { self.list = list }
    public func devices() -> [SimulatorDevice] { list }
}
