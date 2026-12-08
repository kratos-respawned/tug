import Foundation

// Mac names like first.last have a dot, which the machine images' user check rejects.
public let machineUserName = String(NSUserName().lowercased().prefix { $0 != "." })

public enum MachineRequest: Sendable, Equatable {
    case create(name: String, image: String, arch: String, user: String, clock: String?)
    case list
    case info(String)
    case start(String)
    case stop(String)
    case delete(String)
    // No reply line: the connection carries the shell's frames from here on (MachineFrame).
    case shell(MachineShell)
}

public struct MachineShell: Codable, Sendable, Equatable {
    public var name: String
    public var command: [String]
    public var directory: String
    public var terminal: Bool
    public var columns: UInt16
    public var rows: UInt16
    public var term: String

    public init(name: String, command: [String], directory: String, terminal: Bool, columns: UInt16, rows: UInt16, term: String) {
        self.name = name
        self.command = command
        self.directory = directory
        self.terminal = terminal
        self.columns = columns
        self.rows = rows
        self.term = term
    }
}

// Each frame of a shell is a 4 byte big-endian length, then one of these and the data.
public enum MachineFrame: Unicode.Scalar, Sendable {
    case input = "i"
    case inputEnded = "e"
    case windowSize = "s"
    case output = "o"
    case errorOutput = "2"
    case exitStatus = "x"
    case failure = "f"

    public var byte: UInt8 { UInt8(rawValue.value) }

    public init?(byte: UInt8) {
        self.init(rawValue: Unicode.Scalar(byte))
    }
}

public struct MachineInfo: Codable, Sendable, Equatable {
    public var name: String
    public var image: String
    public var arch: String
    public var user: String
    public var state: String
    public var clock: String?
    public var offsetSeconds: Int64
    public var memoryBytes: Int64?

    public var isRunning: Bool { state == "running" }
}

// The machines as tugd last saw them, so they can be listed while the VM is down without booting it.
public enum KnownMachines {
    public static func save(_ machines: [MachineInfo]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(machines).write(to: Paths.knownMachines, options: .atomic)
    }

    // With the VM down every machine is stopped, and starts again on the clock it was created with.
    public static func whileStopped() -> [MachineInfo] {
        guard let data = try? Data(contentsOf: Paths.knownMachines),
              let machines = try? JSONDecoder().decode([MachineInfo].self, from: data) else { return [] }
        return machines.map { machine in
            var stopped = machine
            stopped.state = "stopped"
            stopped.memoryBytes = nil
            if machine.clock == nil { stopped.offsetSeconds = 0 }
            return stopped
        }
    }
}

extension MachineRequest: Codable {
    private enum Keys: String, CodingKey {
        case action, name, image, arch, user, clock, shell
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        let name = { try values.decode(String.self, forKey: .name) }
        switch try values.decode(String.self, forKey: .action) {
        case "create":
            self = .create(name: try name(), image: try values.decode(String.self, forKey: .image),
                           arch: try values.decode(String.self, forKey: .arch), user: try values.decode(String.self, forKey: .user),
                           clock: try values.decodeIfPresent(String.self, forKey: .clock))
        case "list": self = .list
        case "info": self = .info(try name())
        case "start": self = .start(try name())
        case "stop": self = .stop(try name())
        case "delete": self = .delete(try name())
        case "shell": self = .shell(try values.decode(MachineShell.self, forKey: .shell))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .action, in: values, debugDescription: "unknown machine action \(other)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        switch self {
        case .create(let name, let image, let arch, let user, let clock):
            try values.encode("create", forKey: .action)
            try values.encode(name, forKey: .name)
            try values.encode(image, forKey: .image)
            try values.encode(arch, forKey: .arch)
            try values.encode(user, forKey: .user)
            try values.encodeIfPresent(clock, forKey: .clock)
        case .list: try values.encode("list", forKey: .action)
        case .info(let name): try values.encode("info", forKey: .action); try values.encode(name, forKey: .name)
        case .start(let name): try values.encode("start", forKey: .action); try values.encode(name, forKey: .name)
        case .stop(let name): try values.encode("stop", forKey: .action); try values.encode(name, forKey: .name)
        case .delete(let name): try values.encode("delete", forKey: .action); try values.encode(name, forKey: .name)
        case .shell(let shell): try values.encode("shell", forKey: .action); try values.encode(shell, forKey: .shell)
        }
    }
}
