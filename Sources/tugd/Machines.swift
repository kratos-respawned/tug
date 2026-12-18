import Foundation
import Synchronization
import TugCore

enum Machines {
    private static let saved = Mutex<[MachineInfo]?>(nil)

    static func answer(_ request: MachineRequest, agent: GuestAgent) async throws -> ControlReply {
        var reply = ControlReply()
        switch request {
        case .create(let name, let image, let arch, let user, let clock):
            try await change("machine create \(name) \(image) \(arch) \(user) \(clock ?? "-")", agent: agent)
        case .list:
            reply.machines = try await list(agent: agent)
        case .info(let name):
            reply.machine = try JSONDecoder().decode(MachineInfo.self, from: Data(try await agent.request("machine info \(name)").utf8))
        case .start(let name):
            try await change("machine start \(name)", agent: agent)
        case .stop(let name):
            try await change("machine stop \(name)", agent: agent)
        case .delete(let name):
            try await change("machine delete \(name)", agent: agent)
        case .shell:
            throw AgentError.refused("a shell is relayed, not answered")
        }
        return reply
    }

    private static func change(_ request: String, agent: GuestAgent) async throws {
        _ = try await agent.request(request)
        await remember(agent: agent)
    }

    static func list(agent: GuestAgent) async throws -> [MachineInfo] {
        try JSONDecoder().decode([MachineInfo].self, from: Data(try await agent.request("machine list").utf8))
    }

    // Written only when a machine comes, goes or changes state or clock; memory moves all the time and is left out.
    static func remember(agent: GuestAgent) async {
        do {
            let machines = try await list(agent: agent).map { machine in
                var kept = machine
                kept.memoryBytes = nil
                return kept
            }
            guard saved.withLock({ saved in defer { saved = machines }; return saved != machines }) else { return }
            try KnownMachines.save(machines)
        } catch {
            log("machine list not saved: \(error)")
        }
    }

    // tugd hangs up on the guest first, after the client has, because libkrun spins a core when the guest closes first.
    static func relayShell(_ shell: MachineShell, client: Int32, request kind: String = "machine shell") {
        guard let guest = try? AgentConnections.open() else {
            close(client)
            return
        }
        let request = Array("\(kind) \(String(decoding: try! JSONEncoder().encode(shell), as: UTF8.self))\n".utf8)
        if request.withUnsafeBytes({ Relay.writeAll(guest, $0) }) {
            let finished = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                copy(from: guest, to: client)
                shutdown(client, SHUT_RDWR)
                finished.signal()
            }
            copy(from: client, to: guest)
            shutdown(guest, SHUT_RDWR)
            finished.wait()
        }
        close(guest)
        close(client)
    }

    // A machine sees all of /Users. The home has a stream of its own, so the heavy traffic there never makes
    // FSEvents drop the containers' events.
    static func countRunning(agent: GuestAgent, idleStop: IdleStop, homeWatcher: MacFolderWatcher) {
        Task {
            do {
                let connection = try AgentConnections.open()
                let request = Array("machine watch\n".utf8)
                guard request.withUnsafeBytes({ Relay.writeAll(connection, $0) }) else { throw AgentError.notReady }
                let reader = SocketReader(connection)
                while let line = await reader.line() {
                    if let count = Int(line.dropFirst("machines ".count)), line.hasPrefix("machines ") {
                        idleStop.machinesRunning(count)
                        homeWatcher.watch(count > 0 ? [NSHomeDirectory()] : [])
                        await remember(agent: agent)
                    }
                }
                close(connection)
            } catch {
                log("lost the machine count: \(error)")
            }
        }
    }

    private static func copy(from source: Int32, to destination: Int32) {
        var buffer = [UInt8](repeating: 0, count: 64 << 10)
        while true {
            let count = read(source, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0, buffer.withUnsafeBytes({ Relay.writeAll(destination, UnsafeRawBufferPointer(rebasing: $0[..<count])) }) else { return }
        }
    }
}
