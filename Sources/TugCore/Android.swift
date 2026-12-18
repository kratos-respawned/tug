import Foundation

// Android instances run in Tug's VM like browser tabs, each with its own /data and adb port (research/android.md, 2.8).
public enum AndroidRequest: Sendable, Equatable {
    case list
    // Boots the instance, creating it the first time, or thaws it.
    case start(String)
    case stop(String)
    case freeze(String)
    case thaw(String)
    // Stops the instance and removes it with its /data; the reply lists the app windows that closed.
    case delete(String)
    // An FCM HTTP v1 message body for one app, delivered by the Play services stub (research/android.md, 2.8).
    case push(AndroidPush)
    // Starts an activity (package/class), booting the instance if needed; the reply names its window session.
    case open(name: String, component: String)
    // Opens a URL in the app Android picks for it.
    case view(name: String, url: String)
    // Installs an APK, a file URL in /Users, into the instance whose apps draw in a window session.
    case install(session: String, file: String)
    // No reply line: the connection carries the shell's frames from here on (MachineFrame).
    case shell(MachineShell)

    public static let defaultName = "android"
}

public struct AndroidPush: Codable, Sendable, Equatable {
    public var name: String
    public var package: String
    public var message: String

    public init(name: String, package: String, message: String) {
        self.name = name
        self.package = package
        self.message = message
    }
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
        case action, name, shell, push, component, url, session, file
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
        case "delete": self = .delete(try name())
        case "shell": self = .shell(try values.decode(MachineShell.self, forKey: .shell))
        case "push": self = .push(try values.decode(AndroidPush.self, forKey: .push))
        case "open": self = .open(name: try name(), component: try values.decode(String.self, forKey: .component))
        case "view": self = .view(name: try name(), url: try values.decode(String.self, forKey: .url))
        case "install":
            self = .install(session: try values.decode(String.self, forKey: .session), file: try values.decode(String.self, forKey: .file))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .action, in: values, debugDescription: "unknown android action \(other)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        switch self {
        case .list: try values.encode("list", forKey: .action)
        case .start(let name), .stop(let name), .freeze(let name), .thaw(let name), .delete(let name):
            try values.encode(agentWords[0], forKey: .action)
            try values.encode(name, forKey: .name)
        case .shell(let shell):
            try values.encode("shell", forKey: .action)
            try values.encode(shell, forKey: .shell)
        case .push(let push):
            try values.encode("push", forKey: .action)
            try values.encode(push, forKey: .push)
        case .open(let name, let component):
            try values.encode("open", forKey: .action)
            try values.encode(name, forKey: .name)
            try values.encode(component, forKey: .component)
        case .view(let name, let url):
            try values.encode("view", forKey: .action)
            try values.encode(name, forKey: .name)
            try values.encode(url, forKey: .url)
        case .install(let session, let file):
            try values.encode("install", forKey: .action)
            try values.encode(session, forKey: .session)
            try values.encode(file, forKey: .file)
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
        case .delete(let name): ["delete", name]
        case .shell: ["shell"]
        case .open(let name, let component): ["open", name, component]
        case .view(let name, let url): ["view", name, url]
        case .install(let session, let file): ["install", session, file]
        // One line of JSON: the message may hold spaces, and the agent reads a request as one line.
        case .push(let push): ["push", String(decoding: (try? JSONEncoder().encode(push)) ?? Data(), as: UTF8.self)]
        }
    }
}
