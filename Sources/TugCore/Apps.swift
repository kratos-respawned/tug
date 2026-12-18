import Foundation

public enum AppRequest: Sendable, Equatable {
    case run(AppLaunch)
    // A Mac launcher starts its machine's app and hosts the session itself.
    case launch(machine: String, desktop: String, x11Scale: String? = nil)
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
    // "native" lets the machine's X11 programs draw at the Mac's 2x themselves; nil or "mac" draws them at 1x.
    public var x11Scale: String?

    public init(machine: String? = nil, container: String? = nil, image: String? = nil, command: [String], directory: String? = nil,
                clock: String? = nil, user: String? = nil, x11Scale: String? = nil) {
        self.machine = machine
        self.container = container
        self.image = image
        self.command = command
        self.directory = directory
        self.clock = clock
        self.user = user
        self.x11Scale = x11Scale
    }
}

// A GUI session as the guest agent reports it (docs/window-protocol.md, "Agent requests").
public struct AppSession: Codable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var appId: String
    public var machine: String?
    public var container: String?
    // The Android instance whose apps draw in the session, and the app ids its hosts claimed.
    public var android: String?
    public var claims: [String]?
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
        public var appId: String?
    }

    public var isWaitingForHost: Bool { host == "waiting" }
}

extension AppRequest: Codable {
    private enum Keys: String, CodingKey {
        case action, launch, session, machine, desktop, x11Scale
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        switch try values.decode(String.self, forKey: .action) {
        case "run": self = .run(try values.decode(AppLaunch.self, forKey: .launch))
        case "launch":
            self = .launch(machine: try values.decode(String.self, forKey: .machine), desktop: try values.decode(String.self, forKey: .desktop),
                           x11Scale: try values.decodeIfPresent(String.self, forKey: .x11Scale))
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
        case .launch(let machine, let desktop, let x11Scale):
            try values.encode("launch", forKey: .action)
            try values.encode(machine, forKey: .machine)
            try values.encode(desktop, forKey: .desktop)
            try values.encodeIfPresent(x11Scale, forKey: .x11Scale)
        case .windows: try values.encode("windows", forKey: .action)
        case .stop(let session):
            try values.encode("stop", forKey: .action)
            try values.encode(session, forKey: .session)
        }
    }
}

// A Mac launcher of a machine's app, as tug app list shows it.
public struct AppLauncher: Codable, Sendable, Equatable {
    public var name: String
    public var machine: String
    public var id: String
    public var path: String
    public var isAndroid: Bool?

    public static let machineKey = "TugMachine"
    public static let desktopKey = "TugDesktopID"
    public static let x11ScaleKey = "TugX11Scale"
    // Set on an Android app's launcher, whose machine is the instance and whose desktop id is the activity's component.
    public static let androidKey = "TugAndroid"

    // Read from the launchers themselves, so the list needs no running VM.
    public static func installed(in folder: URL = Paths.appLaunchers) -> [AppLauncher] {
        let bundles = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return bundles.compactMap { bundle in
            guard bundle.pathExtension == "app", let info = NSDictionary(contentsOf: bundle.appending(path: "Contents/Info.plist")),
                  let machine = info[machineKey] as? String, let id = info[desktopKey] as? String
            else { return nil }
            return AppLauncher(name: bundle.deletingPathExtension().lastPathComponent, machine: machine, id: id, path: bundle.path,
                               isAndroid: info[androidKey] as? Bool == true ? true : nil)
        }.sorted { ($0.machine, $0.name) < ($1.machine, $1.name) }
    }
}
