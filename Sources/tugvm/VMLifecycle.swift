import Foundation
import TugCore
import Virtualization

@MainActor
final class VMLifecycle: NSObject, VZVirtualMachineDelegate {
    let vm: DesktopVM
    let machine: VZVirtualMachine
    private var suspension: Task<Void, any Error>?
    private(set) var resumed = false

    init(vm: DesktopVM, configuration: VZVirtualMachineConfiguration) {
        self.vm = vm
        machine = VZVirtualMachine(configuration: configuration)
        super.init()
        machine.delegate = self
    }

    func begin() async throws {
        guard FileManager.default.fileExists(atPath: vm.savedState.path) else { return try await machine.start() }
        do {
            try await machine.restoreMachineStateFrom(url: vm.savedState)
            try await machine.resume()
        } catch {
            throw RestoreFailure(name: vm.name, reason: error.localizedDescription)
        }
        try? FileManager.default.removeItem(at: vm.savedState)
        resumed = true
    }

    // Closing the window and tug vm suspend can ask at the same time; both wait for the one save.
    func suspend() async throws {
        if let suspension { return try await suspension.value }
        let suspension = Task { try await saveState() }
        self.suspension = suspension
        do {
            try await suspension.value
        } catch {
            self.suspension = nil
            throw error
        }
    }

    // Written beside the real file first, so a crash mid-save never leaves a state that cannot be restored.
    private func saveState() async throws {
        let partial = vm.savedState.appendingPathExtension("partial")
        do {
            if machine.state == .running { try await machine.pause() }
            try await machine.saveMachineStateTo(url: partial)
            _ = try FileManager.default.replaceItemAt(vm.savedState, withItemAt: partial)
        } catch {
            try? FileManager.default.removeItem(at: partial)
            try? await machine.resume()
            throw error
        }
        try? await machine.stop()
    }

    func stop(force: Bool) async throws {
        try? FileManager.default.removeItem(at: vm.savedState)
        if force || !machine.canRequestStop {
            try await machine.stop()
            end()
        }
        try machine.requestStop()
        Task {
            try? await Task.sleep(for: .seconds(15))
            try? await machine.stop()
            end()
        }
    }

    var display: VZGraphicsDisplay? { machine.graphicsDevices.first?.displays.first }

    nonisolated func guestDidStop(_ virtualMachine: VZVirtualMachine) {
        MainActor.assumeIsolated {
            if suspension == nil { end() }
        }
    }

    nonisolated func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: any Error) {
        MainActor.assumeIsolated {
            log("the VM stopped with an error: \(error.localizedDescription)")
            end()
        }
    }

    func end() -> Never {
        HelperLock.release(vm)
        exit(0)
    }
}

// The framework's key for a saved state opens only while the Mac is unlocked, so a failed restore keeps the state for a later try.
struct RestoreFailure: LocalizedError {
    let name: String
    let reason: String

    var errorDescription: String? {
        "its saved state did not restore (\(reason)). The state is kept: run tug vm open \(name) again once the Mac is unlocked, or tug vm stop --force \(name) to discard it"
    }
}

func log(_ message: String) {
    FileHandle.standardError.write(Data("tugvm: \(message)\n".utf8))
}
