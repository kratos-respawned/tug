import Foundation

nonisolated struct Machine: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    var image: String
    var arch: String
    var state: MachineStatus
    var clock: ContainerClock
    var memory: Int64?
}

nonisolated enum MachineStatus: Hashable, Sendable {
    case running, stopped, creating, starting, stopping, deleting

    var title: String {
        switch self {
        case .running: "Running"
        case .stopped: "Stopped"
        case .creating: "Creating"
        case .starting: "Starting"
        case .stopping: "Stopping"
        case .deleting: "Deleting"
        }
    }

    var isBusy: Bool { self != .running && self != .stopped }
}

nonisolated enum MachineAction: Hashable, Sendable {
    case start, stop, delete

    var busy: MachineStatus {
        switch self {
        case .start: .starting
        case .stop: .stopping
        case .delete: .deleting
        }
    }
}

nonisolated struct MachineRecipe: Hashable, Sendable {
    enum Image: String, CaseIterable, Identifiable {
        case ubuntu = "ubuntu:24.04", debian = "debian:13", fedora = "fedora:43", alpine = "alpine:3.22", arch = "archlinux"

        var id: Self { self }
        var title: String {
            switch self {
            case .ubuntu: "Ubuntu 24.04"
            case .debian: "Debian 13"
            case .fedora: "Fedora 43"
            case .alpine: "Alpine 3.22"
            case .arch: "Arch Linux"
            }
        }

        // Arch publishes no arm64 image.
        var architectures: [String] { self == .arch ? ["amd64"] : ["arm64", "amd64"] }
    }

    var name: String
    var image: Image
    var arch: String

    var problem: String? {
        if name.range(of: "^[a-z0-9][a-z0-9-]{0,62}$", options: .regularExpression) == nil {
            return "A machine name is lowercase letters, digits and dashes"
        }
        return image.architectures.contains(arch) ? nil : "\(image.title) runs on amd64 only"
    }
}
