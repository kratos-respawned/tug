import Foundation

nonisolated struct ContainerImage: Identifiable, Hashable, Sendable {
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

nonisolated struct Volume: Identifiable, Hashable, Sendable {
    var id: String { name }
    var name: String
    var driver = "local"
    var size: Int64?
    var created: Date
    var usedBy: [String]
}

nonisolated struct Network: Identifiable, Hashable, Sendable {
    var id: String { name }
    var name: String
    var driver: String
    var subnet: String?
    var gateway: String?
    var usedBy: [String]
    var isBuiltIn = false
}

nonisolated struct PullProgress: Sendable {
    var reference: String
    var layers: [Layer]
    var finished = false
    var failure: String?
    var isDone: Bool { finished && failure == nil }

    struct Layer: Identifiable, Sendable {
        let id: String
        var size: Int64
        var done: Int64

        var isFinished: Bool { size > 0 && done >= size }
        var fraction: Double { size > 0 ? Double(done) / Double(size) : 0 }
    }
}

nonisolated enum Loadable<Value: Sendable>: Sendable {
    case loading
    case loaded(Value)
    case failed(String)

    var value: Value? { if case .loaded(let value) = self { value } else { nil } }
}

nonisolated enum EngineState: Hashable, Sendable {
    case running, idle, starting, stopping, stopped, notInstalled, tooOld, connecting

    var title: String {
        switch self {
        case .running: "Running"
        case .idle: "Idle"
        case .starting: "Starting"
        case .stopping: "Stopping"
        case .stopped: "Stopped"
        case .notInstalled: "Not installed"
        case .tooOld: "Too old"
        case .connecting: "Connecting"
        }
    }

    var isUp: Bool { self == .running }
    var canPower: Bool { self == .running || self == .idle || self == .stopped }
}

nonisolated struct MachineUsage: Hashable, Sendable {
    var cpu: Double
    var cpuCount: Int
    var memory: Int64
    var memoryLimit: Int64
}

nonisolated struct EngineSettings: Hashable, Sendable {
    var cpus = 4
    var memoryGiB = 8
    var translator = Translator.fex
    var portsOnAllAddresses = false
    var subnet = ""
    var idleStopSeconds = 60
}
