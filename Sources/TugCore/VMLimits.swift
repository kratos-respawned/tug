import Foundation

// What a desktop VM may be given on this Mac: all its cores, and up to three quarters of its memory so macOS keeps room.
public struct VMLimits: Sendable, Equatable {
    public let cpus: ClosedRange<Int>
    public let memoryMiB: ClosedRange<Int>
    public let macMemoryMiB: Int

    public static let smallestDiskBytes: UInt64 = 16 << 30
    public static let defaultDiskBytes: UInt64 = 64 << 30
    public static let mac = VMLimits(macCPUs: ProcessInfo.processInfo.activeProcessorCount, macMemoryBytes: ProcessInfo.processInfo.physicalMemory)

    public init(macCPUs: Int, macMemoryBytes: UInt64) {
        let macMemoryMiB = Int(macMemoryBytes >> 20)
        cpus = 1...max(1, macCPUs)
        memoryMiB = 2_048...max(2_048, macMemoryMiB / 4 * 3)
        self.macMemoryMiB = macMemoryMiB
    }

    public var defaultCPUs: Int { min(4, cpus.upperBound) }
    public var defaultMemoryMiB: Int { min(4_096, memoryMiB.upperBound) }

    // Allowed, but the Mac itself runs short while the guest uses it all.
    public func isTight(memoryMiB: Int) -> Bool {
        memoryMiB > macMemoryMiB / 2
    }

    public func problem(cpus: Int, memoryMiB: Int) -> String? {
        if !self.cpus.contains(cpus) { return "CPUs must be between 1 and \(self.cpus.upperBound), the cores of this Mac" }
        if !self.memoryMiB.contains(memoryMiB) {
            return "memory must be between 2G and \(self.memoryMiB.upperBound >> 10)G, three quarters of this Mac's"
        }
        return nil
    }
}

// The settings of an existing VM that can change: CPUs and memory are fixed while it runs and in a saved state;
// the display is read whenever its window opens.
public struct VMSettingsChange: Sendable, Equatable {
    public var cpus: Int
    public var memoryMiB: Int
    public var sharp: Bool

    public init(cpus: Int, memoryMiB: Int, sharp: Bool) {
        self.cpus = cpus
        self.memoryMiB = memoryMiB
        self.sharp = sharp
    }

    public init(_ settings: VMSettings) {
        self.init(cpus: settings.cpus, memoryMiB: settings.memoryMiB, sharp: settings.sharp)
    }
}

public enum VMChangeVerdict: Sendable, Equatable {
    case nothingToChange
    case allowed
    case discardsSavedState
    case refused(String)
}

extension VMSettings {
    public func verdict(on change: VMSettingsChange, of name: String, state: VMState, limits: VMLimits) -> VMChangeVerdict {
        let needsColdBoot = change.cpus != cpus || change.memoryMiB != memoryMiB
        guard needsColdBoot || change.sharp != sharp else { return .nothingToChange }
        if needsColdBoot, let problem = limits.problem(cpus: change.cpus, memoryMiB: change.memoryMiB) { return .refused(problem) }
        if state == .running {
            return .refused(needsColdBoot ? "\(name) is running, shut it down to change its CPUs or memory"
                            : "\(name) is running, switch its display in the window's View menu")
        }
        return needsColdBoot && state == .suspended ? .discardsSavedState : .allowed
    }

    public func applying(_ change: VMSettingsChange) -> VMSettings {
        var changed = self
        changed.cpus = change.cpus
        changed.memoryMiB = change.memoryMiB
        changed.sharp = change.sharp
        return changed
    }
}

extension DesktopVM {
    public func change(to change: VMSettingsChange, discardingSavedState: Bool, limits: VMLimits = .mac) throws {
        let settings = try settings()
        switch settings.verdict(on: change, of: name, state: state, limits: limits) {
        case .nothingToChange: return
        case .refused(let reason): throw VMError.refused(reason)
        case .discardsSavedState where !discardingSavedState:
            throw VMError.refused("\(name) is suspended, and new CPUs or memory discard its saved state")
        case .discardsSavedState:
            try save(settings.applying(change))
            try discardSavedState()
        case .allowed:
            try save(settings.applying(change))
        }
    }

    public func discardSavedState() throws {
        guard FileManager.default.fileExists(atPath: savedState.path) else { return }
        try FileManager.default.removeItem(at: savedState)
    }
}
