import Foundation
import Testing
@testable import TugCore

struct VMSettingsRulesTests {
    static let mac = VMLimits(macCPUs: 12, macMemoryBytes: 36 << 30)
    static let current: VMSettings = {
        var settings = VMSettings(cpus: 4, memoryMiB: 4_096, installer: nil, macAddress: "02:00:00:00:00:01")
        settings.sharp = true
        return settings
    }()

    private func verdict(cpus: Int = 4, memoryMiB: Int = 4_096, sharp: Bool = true, state: VMState) -> VMChangeVerdict {
        Self.current.verdict(on: VMSettingsChange(cpus: cpus, memoryMiB: memoryMiB, sharp: sharp), of: "dev", state: state, limits: Self.mac)
    }

    @Test(arguments: [VMState.stopped, .suspended, .running])
    func `the same settings change nothing in any state`(state: VMState) {
        #expect(verdict(state: state) == .nothingToChange)
    }

    @Test func `a stopped VM takes new CPUs, memory and display`() {
        #expect(verdict(cpus: 8, memoryMiB: 8_192, sharp: false, state: .stopped) == .allowed)
    }

    @Test func `new CPUs or memory on a suspended VM discard its saved state, the display alone does not`() {
        #expect(verdict(cpus: 6, state: .suspended) == .discardsSavedState)
        #expect(verdict(memoryMiB: 6_144, state: .suspended) == .discardsSavedState)
        #expect(verdict(sharp: false, state: .suspended) == .allowed)
    }

    @Test func `nothing changes on a running VM, and the reason says what to do`() {
        #expect(verdict(cpus: 6, state: .running) == .refused("dev is running, shut it down to change its CPUs or memory"))
        #expect(verdict(sharp: false, state: .running) == .refused("dev is running, switch its display in the window's View menu"))
    }

    @Test func `a VM gets no more than the Mac's cores and three quarters of its memory, and at least 2G`() {
        #expect(Self.mac.cpus == 1...12)
        #expect(Self.mac.memoryMiB == 2_048...27_648)
        #expect(verdict(cpus: 12, memoryMiB: 27_648, state: .stopped) == .allowed)
        #expect(verdict(cpus: 13, state: .stopped) == .refused("CPUs must be between 1 and 12, the cores of this Mac"))
        #expect(verdict(cpus: 0, state: .stopped) == .refused("CPUs must be between 1 and 12, the cores of this Mac"))
        #expect(verdict(memoryMiB: 27_649, state: .stopped) == .refused("memory must be between 2G and 27G, three quarters of this Mac's"))
        #expect(verdict(memoryMiB: 1_024, state: .suspended) == .refused("memory must be between 2G and 27G, three quarters of this Mac's"))
    }

    @Test func `memory above half the Mac's is allowed but tight`() {
        #expect(!Self.mac.isTight(memoryMiB: 18_432))
        #expect(Self.mac.isTight(memoryMiB: 19_456))
    }

    @Test func `a new VM is checked against the same limits and its name`() {
        let recipe = VMRecipe(name: "dev", installer: VMInstaller("~/ubuntu.iso"), cpus: 4, memoryMiB: 4_096, diskBytes: VMLimits.defaultDiskBytes)
        #expect(recipe.problem(takenNames: [], limits: Self.mac) == nil)
        #expect(recipe.problem(takenNames: ["dev"], limits: Self.mac) == "a VM named dev already exists")
        var tooBig = recipe
        tooBig.cpus = 16
        #expect(tooBig.problem(takenNames: [], limits: Self.mac) == "CPUs must be between 1 and 12, the cores of this Mac")
        var badName = recipe
        badName.name = "my vm"
        #expect(badName.problem(takenNames: [], limits: Self.mac) == "a VM name is letters, digits, dots, dashes and underscores")
        var smallDisk = recipe
        smallDisk.diskBytes = 8 << 30
        #expect(smallDisk.problem(takenNames: [], limits: Self.mac) == "the disk must be at least 16G")
        var badHash = recipe
        badHash.sha256 = "abc"
        #expect(badHash.problem(takenNames: [], limits: Self.mac) == "a SHA-256 is 64 hexadecimal digits")
    }

    @Test func `a suspended VM keeps its saved state unless the change is confirmed`() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "vm-rules-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let vm = DesktopVM(name: "dev", folder: folder)
        try vm.create(Self.current, diskBytes: 1 << 20)
        FileManager.default.createFile(atPath: vm.savedState.path, contents: Data("memory".utf8))
        let more = VMSettingsChange(cpus: 6, memoryMiB: 4_096, sharp: true)

        #expect(throws: VMError.refused("dev is suspended, and new CPUs or memory discard its saved state")) {
            try vm.change(to: more, discardingSavedState: false, limits: Self.mac)
        }
        #expect(try vm.settings().cpus == 4)
        #expect(vm.state == .suspended)

        try vm.change(to: VMSettingsChange(cpus: 4, memoryMiB: 4_096, sharp: false), discardingSavedState: false, limits: Self.mac)
        #expect(try vm.settings().sharp == false)
        #expect(vm.state == .suspended)

        try vm.change(to: more, discardingSavedState: true, limits: Self.mac)
        #expect(try vm.settings().cpus == 6)
        #expect(vm.state == .stopped)
    }
}
