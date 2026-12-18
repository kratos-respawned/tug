import Foundation
import TugCore

nonisolated struct AndroidInstance: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    var state: AndroidStatus
    var adbPort: Int
    var memory: Int64?

    var adbAddress: String? { adbPort == 0 ? nil : "127.0.0.1:\(adbPort)" }
}

nonisolated enum AndroidStatus: Hashable, Sendable {
    case running, frozen, stopped, starting, stopping, freezing, thawing, deleting

    init(reported: String) {
        self = switch reported {
        case "running": .running
        case "frozen": .frozen
        default: .stopped
        }
    }

    var title: String {
        switch self {
        case .running: "Running"
        case .frozen: "Frozen"
        case .stopped: "Stopped"
        case .starting: "Starting"
        case .stopping: "Stopping"
        case .freezing: "Freezing"
        case .thawing: "Thawing"
        case .deleting: "Deleting"
        }
    }

    var isBusy: Bool { ![.running, .frozen, .stopped].contains(self) }
}

nonisolated enum AndroidAction: Hashable, Sendable {
    case start, stop, freeze, thaw, delete

    var busy: AndroidStatus {
        switch self {
        case .start: .starting
        case .stop: .stopping
        case .freeze: .freezing
        case .thaw: .thawing
        case .delete: .deleting
        }
    }

    func request(for name: String) -> AndroidRequest {
        switch self {
        case .start: .start(name)
        case .stop: .stop(name)
        case .freeze: .freeze(name)
        case .thaw: .thaw(name)
        case .delete: .delete(name)
        }
    }

    // The agent's own rule for a name; it also keeps the hidden spare's name out of reach.
    static func problem(with name: String) -> String? {
        name.range(of: "^[a-z0-9][a-z0-9-]{0,30}$", options: .regularExpression) == nil
            ? "An Android name is up to 31 lowercase letters, digits and dashes" : nil
    }
}

// An app of an instance, as its Mac launcher in Tug Apps shows it.
nonisolated struct AndroidApp: Identifiable, Hashable, Sendable {
    var id: String { launcher.path }
    let name: String
    let instance: AndroidInstance.ID
    let launcher: URL

    var icon: URL { launcher.appending(path: "Contents/Resources/AppIcon.icns") }

    static func installed(in folder: URL = Paths.appLaunchers) -> [AndroidApp] {
        AppLauncher.installed(in: folder).filter { $0.isAndroid == true }.map { launcher in
            // A second instance's launchers are named like "Files (pixel)", which the instance's own list need not repeat.
            let suffix = " (\(launcher.machine))"
            let name = launcher.name.hasSuffix(suffix) ? String(launcher.name.dropLast(suffix.count)) : launcher.name
            return AndroidApp(name: name, instance: launcher.machine, launcher: URL(filePath: launcher.path))
        }
    }
}
