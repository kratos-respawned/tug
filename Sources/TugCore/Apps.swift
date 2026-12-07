import Foundation

public enum AppRequest: Sendable, Equatable {
    case run(AppLaunch)
    case windows
    case stop(String)
}

// What tug app run asks for. Exactly one of machine, container and image is set.
public struct AppLaunch: Codable, Sendable, Equatable {
    public var machine: String?
    public var container: String?
    public var image: String?
    public var command: [String]
    public var directory: String?
    public var clock: String?
    public var user: String?

    public init(machine: String? = nil, container: String? = nil, image: String? = nil, command: [String], directory: String? = nil,
                clock: String? = nil, user: String? = nil) {
        self.machine = machine
        self.container = container
        self.image = image
        self.command = command
        self.directory = directory
        self.clock = clock
        self.user = user
    }
}

// A GUI session as the guest agent reports it (docs/window-protocol.md, "Agent requests").
public struct AppSession: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var appId: String
    public var machine: String?
    public var container: String?
    public var command: [String]
    public var host: String
    public var startedAt: Date
    public var windows: [AppWindow]

    public struct AppWindow: Codable, Sendable, Equatable {
        public var id: Int
        public var title: String
        public var width: Int
        public var height: Int
        public var scale: Double
    }

    public var isWaitingForHost: Bool { host == "waiting" }
}

extension AppRequest: Codable {
    private enum Keys: String, CodingKey {
        case action, launch, session
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        switch try values.decode(String.self, forKey: .action) {
        case "run": self = .run(try values.decode(AppLaunch.self, forKey: .launch))
        case "windows": self = .windows
        case "stop": self = .stop(try values.decode(String.self, forKey: .session))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .action, in: values, debugDescription: "unknown app action \(other)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        switch self {
        case .run(let launch):
            try values.encode("run", forKey: .action)
            try values.encode(launch, forKey: .launch)
        case .windows: try values.encode("windows", forKey: .action)
        case .stop(let session):
            try values.encode("stop", forKey: .action)
            try values.encode(session, forKey: .session)
        }
    }
}
