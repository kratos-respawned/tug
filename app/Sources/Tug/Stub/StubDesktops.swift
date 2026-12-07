import Foundation

enum StubDesktops {
    static let machines: [Machine] = [
        Machine(name: "dev", image: "ubuntu:24.04", arch: "arm64", state: .running, clock: .followsMac, memory: 412 << 20),
        Machine(name: "billing-2025", image: "debian:13", arch: "arm64", state: .running, clock: .shifted(by: -30 * 86_400), memory: 221 << 20),
        Machine(name: "edge", image: "alpine:3.22", arch: "arm64", state: .running, clock: .followsMac, memory: 6 << 20),
        Machine(name: "builder", image: "fedora:43", arch: "amd64", state: .stopped, clock: .followsMac),
        Machine(name: "arch", image: "archlinux", arch: "amd64", state: .stopped, clock: .shifted(by: 2 * 3_600)),
    ]

    static let virtualMachines: [VirtualMachine] = [
        vm("ubuntu-desktop", .running, cpus: 4, memoryGiB: 8, diskGiB: 64, usedGiB: 18.4),
        vm("fedora-44", .suspended, cpus: 6, memoryGiB: 12, diskGiB: 128, usedGiB: 31.2),
        vm("debian-gnome", .stopped, cpus: 2, memoryGiB: 4, diskGiB: 64, usedGiB: 9.1, sharp: false),
        vm("kali", .crashed, cpus: 4, memoryGiB: 4, diskGiB: 64, usedGiB: 22.7),
        vm("nixos-try", .stopped, cpus: 4, memoryGiB: 4, diskGiB: 64, usedGiB: 0,
           installer: "~/Downloads/nixos-graphical-25.11-aarch64-linux.iso"),
    ]

    static let downloading = vm("ubuntu-26.04", .downloading(done: 1_310 << 20, total: 6_420 << 20), cpus: 4, memoryGiB: 8, diskGiB: 64, usedGiB: 0)
    static let failedDownload = vm("fedora-rawhide", .failed("https://download.fedoraproject.org/pub/fedora/linux/development/rawhide/Workstation/aarch64/iso/Fedora-Rawhide.iso answered 404"),
                                   cpus: 4, memoryGiB: 4, diskGiB: 64, usedGiB: 0)

    static let worstCaseMachines: [Machine] = [
        Machine(name: "a-machine-whose-name-is-sixty-three-characters-long-for-testing", image: "ubuntu:24.04", arch: "amd64",
                state: .running, clock: .shifted(by: -(400 * 86_400 + 5 * 3_600)), memory: 31 << 30),
        Machine(name: "x", image: "archlinux", arch: "amd64", state: .stopping, clock: .followsMac, memory: 1 << 20),
    ]

    static let worstCaseVMs: [VirtualMachine] = [
        vm("Ubuntu_26.04-desktop.arm64.with.every.package.installed-for-qa", .running, cpus: 12, memoryGiB: 27, diskGiB: 2_048, usedGiB: 1_931.5),
        vm("v", .shuttingDown, cpus: 1, memoryGiB: 2, diskGiB: 16, usedGiB: 15.9),
    ]

    private static func vm(_ name: String, _ state: VMStatus, cpus: Int, memoryGiB: Int, diskGiB: Int64, usedGiB: Double,
                           sharp: Bool = true, installer: String? = nil) -> VirtualMachine {
        VirtualMachine(name: name, state: state, cpus: cpus, memoryMiB: memoryGiB << 10, sharp: sharp, diskBytes: diskGiB << 30,
                       diskUsedBytes: Int64(usedGiB * 1_073_741_824), installer: installer,
                       folder: URL.homeDirectory.appending(path: ".tug/vms/\(name)"))
    }
}
