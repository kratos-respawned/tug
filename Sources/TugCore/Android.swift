import Foundation

// Android instances run in Tug's VM like browser tabs, each with its own /data and adb port (research/android.md, 2.8).
public enum AndroidRequest: Sendable, Equatable {
    case list
    // Boots the instance, creating it the first time, or thaws it.
    case start(String)
    case stop(String)
    case freeze(String)
    case thaw(String)
    // No reply line: the connection carries the shell's frames from here on (MachineFrame).
    case shell(MachineShell)

    public static let defaultName = "android"
}

public struct AndroidInfo: Codable, Sendable, Equatable {
    public var name: String
    // running, frozen or stopped.
    public var state: String
    public var address: String
    public var adbPort: Int
    public var memoryBytes: Int64?

    public var adbAddress: String { "127.0.0.1:\(adbPort)" }
}

extension AndroidRequest: Codable {
    private enum Keys: String, CodingKey {
        case action, name, shell
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        let name = { try values.decode(String.self, forKey: .name) }
        switch try values.decode(String.self, forKey: .action) {
        case "list": self = .list
        case "start": self = .start(try name())
        case "stop": self = .stop(try name())
        case "freeze": self = .freeze(try name())
        case "thaw": self = .thaw(try name())
        case "shell": self = .shell(try values.decode(MachineShell.self, forKey: .shell))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .action, in: values, debugDescription: "unknown android action \(other)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        switch self {
        case .list: try values.encode("list", forKey: .action)
        case .start(let name), .stop(let name), .freeze(let name), .thaw(let name):
            try values.encode(agentWords[0], forKey: .action)
            try values.encode(name, forKey: .name)
        case .shell(let shell):
            try values.encode("shell", forKey: .action)
            try values.encode(shell, forKey: .shell)
        }
    }

    // The request as the guest agent reads it.
    public var agentWords: [String] {
        switch self {
        case .list: ["list"]
        case .start(let name): ["start", name]
        case .stop(let name): ["stop", name]
        case .freeze(let name): ["freeze", name]
        case .thaw(let name): ["thaw", name]
        case .shell: ["shell"]
        }
    }
}
