import Foundation

struct ContainerImage: Identifiable, Hashable, Sendable {
    let id: String
    var repository: String
    var tags: [String]
    var size: Int64
    var created: Date
    var architecture: String
    var usedBy: [String]

    var shortID: String { String(id.trimmingPrefix("sha256:").prefix(12)) }
    var reference: String { tags.first.map { "\(repository):\($0)" } ?? repository }
}

struct Volume: Identifiable, Hashable, Sendable {
    var id: String { name }
    var name: String
    var driver = "local"
    var size: Int64
    var created: Date
    var usedBy: [String]
}

struct Network: Identifiable, Hashable, Sendable {
    var id: String { name }
    var name: String
    var driver: String
    var subnet: String?
    var gateway: String?
    var usedBy: [String]
    var isBuiltIn = false
}

struct PullProgress: Sendable {
    var reference: String
    var layers: [Layer]
    var isDone: Bool { layers.allSatisfy { $0.done >= $0.size } }

    struct Layer: Identifiable, Sendable {
        let id: String
        var size: Int64
        var done: Int64
    }
}

enum Loadable<Value: Sendable>: Sendable {
    case loading
    case loaded(Value)
    case failed(String)

    var value: Value? { if case .loaded(let value) = self { value } else { nil } }
}

enum EngineState: Hashable, Sendable {
    case running, idle, starting, stopping, stopped

    var title: String {
        switch self {
        case .running: "Running"
        case .idle: "Idle, stopped"
        case .starting: "Starting"
        case .stopping: "Stopping"
        case .stopped: "Stopped"
        }
    }

    var isUp: Bool { self == .running }
}

struct MachineUsage: Hashable, Sendable {
    var cpu: Double
    var cpuCount: Int
    var memory: Int64
    var memoryLimit: Int64
}

struct EngineSettings: Hashable, Sendable {
    var cpus = 4
    var memoryGiB = 8
    var translator = Translator.fex
    var portsOnAllAddresses = false
    var subnet = "192.168.205.0"
    var idleStopSeconds = 60
    var startAtLogin = true
}
