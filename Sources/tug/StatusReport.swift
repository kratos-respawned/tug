import Foundation
import TugCore

enum StatusReport {
    static func showJSON() async throws {
        do {
            print(ControlReply(vm: .running, status: try await ControlClient().status()).readable)
        } catch ControlError.notRunning {
            print(ControlReply(vm: .stopped).readable)
        }
    }

    static func show() async throws {
        let status: Status
        do {
            status = try await ControlClient().status()
        } catch ControlError.notRunning {
            print("VM          stopped")
            return
        }
        let now = Date()
        let uptime = Duration.seconds(now.timeIntervalSince(status.startedAt)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
        let guestUsed = status.guestMemoryTotal - status.guestMemoryAvailable
        print("VM          running for \(uptime), \(status.cpus) CPUs")
        print("Memory      \(bytes(Int64(status.hostMemoryBytes))) on the Mac, \(bytes(guestUsed)) in use of \(bytes(status.guestMemoryTotal)) in the VM")
        print("CPU         \(String(format: "%.1f", status.cpuPercent))% of one core")
        print("x86 images  \(status.translator)")
        print("Containers  \(status.containers.count) running")
        if let machines = status.machines, !machines.isEmpty {
            print("Machines    \(machines.filter(\.isRunning).count) running of \(machines.count), see tug machine list")
        }
        if let androids = status.androids, !androids.isEmpty {
            print("Android     \(androids.filter { $0.state != "stopped" }.count) running of \(androids.count), see tug android list")
        }
        guard !status.containers.isEmpty else { return }

        let width = max(status.containers.map(\.name.count).max() ?? 0, 4) + 2
        print("\n" + "NAME".padding(toLength: width, withPad: " ", startingAt: 0) + "CLOCK")
        for container in status.containers.sorted(by: { $0.name < $1.name }) {
            let label = container.label.map { ", label tug.clock=\($0)" } ?? ""
            let clock = container.offsetSeconds == 0 && container.label == nil
                ? "follows the Mac"
                : "\(ClockText.time(now, offset: container.offsetSeconds))  (now \(ClockText.offset(container.offsetSeconds))\(label))"
            let x86 = container.translator.map { "  x86 under \($0 == "qemu" ? "QEMU" : "FEX")" } ?? ""
            print(container.name.padding(toLength: width, withPad: " ", startingAt: 0) + clock + x86)
        }
    }

    private static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .memory))
    }
}
