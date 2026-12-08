import Foundation

nonisolated struct Container: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var image: String
    var project: String?
    var state: ContainerState
    var ports: [PublishedPort]
    var clock: ContainerClock
    var platform: Platform
    var command: String
    var mounts: [Mount]
    var environment: [String]
    var labels: [String: String]
    var memoryLimit: Int64
    var created: Date
    var networks: [String] = []
    var imageID = ""

    var shortID: String { String(id.prefix(12)) }
    var webPort: PublishedPort? { ports.first(where: \.isWeb) }
}

nonisolated enum ContainerState: Hashable, Sendable {
    case running, starting, stopping, restarting, paused
    case exited(code: Int)

    var isRunning: Bool { self == .running }
    var isBusy: Bool { self == .starting || self == .stopping || self == .restarting }
    var canStart: Bool { if case .exited = self { true } else { false } }

    var title: String {
        switch self {
        case .running: "Running"
        case .starting: "Starting"
        case .stopping: "Stopping"
        case .restarting: "Restarting"
        case .paused: "Paused"
        case .exited(let code): code == 0 ? "Stopped" : "Exited \(code)"
        }
    }
}

nonisolated struct PublishedPort: Hashable, Sendable {
    var host: Int
    var container: Int
    var isWeb = false
    var onAllAddresses = false
    var transport = "tcp"

    var title: String { "\(host)" }
    var mapping: String { "\(onAllAddresses ? "0.0.0.0" : "127.0.0.1"):\(host) → \(container)/\(transport)" }
    var link: URL { URL(string: "http://localhost:\(host)")! }
}

nonisolated struct Mount: Hashable, Sendable {
    enum Kind: String, Sendable { case volume, bind }
    var kind: Kind
    var source: String
    var target: String
    var readOnly = false
}

nonisolated enum Translator: String, CaseIterable, Sendable {
    case fex, qemu
    var title: String { self == .fex ? "FEX" : "QEMU" }
}

nonisolated enum Platform: Hashable, Sendable {
    case arm64
    case x86(running: Translator, nextStart: Translator)

    var isX86: Bool { if case .x86 = self { true } else { false } }
}

nonisolated enum ContainerAction: Sendable {
    case start, stop, restart, remove
}

nonisolated struct Usage: Hashable, Sendable {
    var cpu: Double
    var memory: Int64
    var networkIn: Double = 0
    var networkOut: Double = 0
    var diskRead: Double = 0
    var diskWrite: Double = 0
    var time = Date()

    static let idle = Usage(cpu: 0, memory: 0)
}

nonisolated struct LogLine: Identifiable, Sendable {
    let id: Int
    var time: Date
    var text: String
    var isError = false
}

nonisolated struct FileNode: Identifiable, Hashable, Sendable {
    var id: String { path }
    var path: String
    var size: Int64?
    var mode: String
    var children: [FileNode]?

    var name: String { (path as NSString).lastPathComponent.isEmpty ? "/" : (path as NSString).lastPathComponent }
}
