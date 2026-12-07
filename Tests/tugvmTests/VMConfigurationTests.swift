import CoreGraphics
import Foundation
import Security
import Testing
import TugCore
import Virtualization
@testable import tugvm

@MainActor
struct VMConfigurationTests {
    nonisolated static let entitled = SecTaskCreateFromSelf(nil).flatMap {
        SecTaskCopyValueForEntitlement($0, "com.apple.security.virtualization" as CFString, nil)
    } != nil
    nonisolated static let unlocked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool != true

    // validateSaveRestoreSupport() passes for configurations whose saved state then fails to restore, so the test restores one for real.
    @Test(.enabled(if: entitled, "needs the virtualization entitlement: run Tests/tugvmTests/run.sh"),
          .enabled(if: unlocked, "the framework restores a saved state only while the Mac is unlocked"), arguments: [true, false])
    func `a stored VM is suspended to disk and resumed`(installing: Bool) async throws {
        let folder = URL.temporaryDirectory.appending(path: "tugvm-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let installer = folder.appending(path: "installer.iso")
        let vm = DesktopVM(name: "test", folder: folder)
        try vm.create(VMSettings(cpus: 2, memoryMiB: 2048, installer: installer.path, macAddress: VMStore.randomMACAddress()), diskBytes: 1 << 30)
        try Data(count: 1 << 20).write(to: installer)
        if !installing {
            let disk = try FileHandle(forWritingTo: vm.disk)
            try disk.seek(toOffset: 512)
            try disk.write(contentsOf: Data("EFI PART".utf8))
            try disk.close()
        }
        let display = CGSize(width: 2880, height: 1800)

        let configuration = try VMConfiguration.make(for: vm, displayPixels: display)
        #expect(configuration.storageDevices.count == (installing ? 2 : 1))
        try configuration.validateSaveRestoreSupport()
        let running = VZVirtualMachine(configuration: configuration)
        try await running.start()
        try await running.pause()
        try await running.saveMachineStateTo(url: vm.savedState)
        try await running.stop()

        let resumed = VZVirtualMachine(configuration: try VMConfiguration.make(for: vm, displayPixels: display))
        try await resumed.restoreMachineStateFrom(url: vm.savedState)
        try await resumed.resume()
        #expect(resumed.state == .running)
        try await resumed.stop()
    }
}
