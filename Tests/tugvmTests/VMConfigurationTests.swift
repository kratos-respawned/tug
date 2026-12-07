import Foundation
import Security
import Testing
import TugCore
import Virtualization
@testable import tugvm

struct VMConfigurationTests {
    nonisolated static let entitled = SecTaskCreateFromSelf(nil).flatMap {
        SecTaskCopyValueForEntitlement($0, "com.apple.security.virtualization" as CFString, nil)
    } != nil

    @Test(.enabled(if: entitled, "needs the virtualization entitlement: run Tests/tugvmTests/run.sh"), arguments: [true, false])
    func `a stored VM becomes a configuration that can be suspended to disk`(installing: Bool) throws {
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

        let configuration = try VMConfiguration.make(for: vm, displayPixels: CGSize(width: 2880, height: 1800))

        #expect(configuration.usbControllers.isEmpty == !installing)
        try configuration.validateSaveRestoreSupport()
    }
}
