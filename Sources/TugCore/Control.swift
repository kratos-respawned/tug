import Foundation

// One JSON line each way on the control socket. A newer request version gets an error reply, never a guess.
public enum Control {
    public static let version = 1
}

public enum ControlRequest: Sendable, Equatable {
    case status
    case stop
    case clock(String, of: ClockTarget)
    // Replies with a line per change: the running container count, and that some clock moved.
    case watch
    // No reply line: the connection carries Docker API traffic from here on, without counting as a Docker client for idle stop.
    case docker
    case machine(MachineRequest)
    case app(AppRequest)
    case android(AndroidRequest)
}

public enum ClockTarget: Sendable, Equatable {
    case container(String)
    case project(String)
    case machine(String)
}

public struct ClockReading: Codable, Sendable, Equatable {
    public var name: String
    public var offsetSeconds: Int64

    public init(name: String, offsetSeconds: Int64) {
        self.name = name
        self.offsetSeconds = offsetSeconds
    }
}

public enum MachineState: String, Codable, Sendable {
    case running, stopped
}

public enum ControlEvent: Sendable, Equatable {
    case running(Int)
    case clocksChanged
}

public struct ControlReply: Codable, Sendable, Equatable {
    public var version = Control.version
    public var error: String?
    public var status: Status?
    public var clocks: [ClockReading]?
    public var notes: [String]?
    public var running: Int?
    public var clocksChanged: Bool?
    public var vm: MachineState?
    public var machines: [MachineInfo]?
    public var machine: MachineInfo?
    public var androids: [AndroidInfo]?
    public var android: AndroidInfo?
    public var sessions: [AppSession]?
    public var session: AppSession?

    public init(error: String? = nil, vm: MachineState? = nil, status: Status? = nil, clocks: [ClockReading]? = nil, notes: [String]? = nil,
                running: Int? = nil, clocksChanged: Bool? = nil) {
        self.error = error
        self.vm = vm
        self.status = status
        self.clocks = clocks
        self.notes = notes
        self.running = running
        self.clocksChanged = clocksChanged
    }

    public init(event: ControlEvent) {
        switch event {
        case .running(let count): running = count
        case .clocksChanged: clocksChanged = true
        }
    }

    public var event: ControlEvent? {
        if let running { return .running(running) }
        return clocksChanged == true ? .clocksChanged : nil
    }

    public var line: Data { (try! JSONEncoder().encode(self)) + Data("\n".utf8) }

    // What tug status --json prints: the same reply, with dates a script can read.
    public var readable: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try! encoder.encode(self), as: UTF8.self)
    }
}

extension ControlRequest: Codable {
    private enum Keys: String, CodingKey {
        case version, request, time, container, project, machine
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        let version = try values.decode(Int.self, forKey: .version)
        guard version <= Control.version else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: values,
                                                   debugDescription: "this tugd speaks control version \(Control.version), not \(version)")
        }
        switch try values.decode(String.self, forKey: .request) {
        case "status": self = .status
        case "stop": self = .stop
        case "watch": self = .watch
        case "docker": self = .docker
        case "clock":
            let time = try values.decode(String.self, forKey: .time)
            if let container = try values.decodeIfPresent(String.self, forKey: .container) {
                self = .clock(time, of: .container(container))
            } else if let machine = try values.decodeIfPresent(String.self, forKey: .machine) {
                self = .clock(time, of: .machine(machine))
            } else {
                self = .clock(time, of: .project(try values.decode(String.self, forKey: .project)))
            }
        case "machine": self = .machine(try MachineRequest(from: decoder))
        case "app": self = .app(try AppRequest(from: decoder))
        case "android": self = .android(try AndroidRequest(from: decoder))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .request, in: values, debugDescription: "unknown request \(other)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        try values.encode(Control.version, forKey: .version)
        switch self {
        case .status: try values.encode("status", forKey: .request)
        case .stop: try values.encode("stop", forKey: .request)
        case .watch: try values.encode("watch", forKey: .request)
        case .docker: try values.encode("docker", forKey: .request)
        case .clock(let time, let target):
            try values.encode("clock", forKey: .request)
            try values.encode(time, forKey: .time)
            switch target {
            case .container(let name): try values.encode(name, forKey: .container)
            case .project(let name): try values.encode(name, forKey: .project)
            case .machine(let name): try values.encode(name, forKey: .machine)
            }
        case .machine(let request):
            try values.encode("machine", forKey: .request)
            try request.encode(to: encoder)
        case .app(let request):
            try values.encode("app", forKey: .request)
            try request.encode(to: encoder)
        case .android(let request):
            try values.encode("android", forKey: .request)
            try request.encode(to: encoder)
        }
    }

    public var line: Data { (try! JSONEncoder().encode(self)) + Data("\n".utf8) }
}
