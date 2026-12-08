import Foundation
import TugCore

nonisolated struct VirtualMachine: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    var state: VMStatus
    var cpus: Int
    var memoryMiB: Int
    var sharp: Bool
    var diskBytes: Int64
    var diskUsedBytes: Int64
    var installer: String?
    var folder: URL

    var choices: VMChoices { VMChoices(cpus: cpus, memoryMiB: memoryMiB, sharp: sharp) }
}

nonisolated enum VMStatus: Hashable, Sendable {
    case running, suspended, stopped, crashed
    case opening, suspending, shuttingDown, deleting
    case downloading(done: Int64, total: Int64?)
    case checking
    case failed(String)

    var title: String {
        switch self {
        case .running: "Running"
        case .suspended: "Suspended"
        case .stopped: "Stopped"
        case .crashed: "Not shut down"
        case .opening: "Opening"
        case .suspending: "Suspending"
        case .shuttingDown: "Shutting down"
        case .deleting: "Deleting"
        case .downloading(let done, let total):
            if let total { "Downloading \(Int(Double(done) / Double(max(total, 1)) * 100))%" }
            else { done > 0 ? "Downloading \(done.formatted(.byteCount(style: .file)))" : "Downloading" }
        case .checking: "Checking SHA-256"
        case .failed: "Failed"
        }
    }

    var isBusy: Bool {
        switch self {
        case .opening, .suspending, .shuttingDown, .deleting, .downloading, .checking: true
        default: false
        }
    }

    var isBeingCreated: Bool {
        switch self {
        case .downloading, .checking, .failed: true
        default: false
        }
    }

    // What the settings rules see: a VM on its way up or down still holds its CPUs and memory.
    var store: VMState? {
        switch self {
        case .running, .opening, .suspending, .shuttingDown: .running
        case .suspended: .suspended
        case .stopped, .crashed: .stopped
        case .deleting, .downloading, .checking, .failed: nil
        }
    }
}

nonisolated enum VMAction: Hashable, Sendable {
    case open, suspend, shutDown, forceStop, delete
}
