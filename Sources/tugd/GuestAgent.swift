import Foundation
import TugCore

// tugd hangs up first on one-shot requests, because libkrun spins a core for 5 s on a connection the guest closed first.
struct GuestAgent: Sendable {
    private let connections = AgentConnections()
    private let links = GuestLinks()

    func request(_ line: String) async throws -> String {
        let connection = try AgentConnections.open()
        defer { close(connection) }
        try send(line, on: connection)
        guard let reply = await SocketReader(connection).frame() else { throw AgentError.notReady }
        if reply.hasPrefix("error: ") {
            throw AgentError.refused(String(reply.dropFirst(7)).trimmingCharacters(in: .newlines))
        }
        return reply.trimmingCharacters(in: .newlines)
    }

    // The guest powers off when tugd hangs up, and libkrun then ends this process at once.
    func halt(beforePowerOff: @Sendable () async -> Void) async throws {
        let connection = try AgentConnections.open()
        defer { close(connection) }
        try send("halt", on: connection)
        guard let reply = await SocketReader(connection).frame() else { throw AgentError.notReady }
        if reply.hasPrefix("error: ") {
            throw AgentError.refused(String(reply.dropFirst(7)).trimmingCharacters(in: .newlines))
        }
        await beforePowerOff()
    }

    func relayToDocker(_ client: Int32) {
        relay(client, request: "docker", reading: DockerRequests(client: client).read)
    }

    func relay(_ client: Int32, to port: PublishedPort) {
        relay(client, request: "connect tcp \(port.address) \(port.port)")
    }

    // Everything works without links, only slower, so a Mac that refuses them is not an error.
    func openLinks(on gateway: String) async {
        do {
            _ = try await request("links \(try links.listen(on: gateway))")
        } catch {
            log("large transfers stay on vsock: \(error)")
        }
    }

    func datagrams(to port: PublishedPort) throws -> Int32 {
        let connection = try AgentConnections.open()
        try send("connect udp \(port.address) \(port.port)", on: connection)
        return connection
    }

    func portRequests() throws -> Int32 {
        let connection = try AgentConnections.open()
        try send("ports", on: connection)
        return connection
    }

    func macChanges() throws -> Int32 {
        let connection = try AgentConnections.open()
        try send("changes", on: connection)
        return connection
    }

    enum ContainerReport: Sendable {
        case running(Int)
        case boundFolders([String])
    }

    func containerReports() -> AsyncThrowingStream<ContainerReport, any Error> {
        AsyncThrowingStream { continuation in
            let connection: Int32
            do {
                connection = try AgentConnections.open()
                try send("watch", on: connection)
            } catch {
                continuation.finish(throwing: error)
                return
            }
            Task {
                let reader = SocketReader(connection)
                while let line = await reader.line() {
                    let words = line.split(separator: " ", maxSplits: 1).map(String.init)
                    guard words.count == 2 else { continue }
                    if words[0] == "running", let count = Int(words[1]) {
                        continuation.yield(.running(count))
                    } else if words[0] == "folders", let folders = try? JSONDecoder().decode([String].self, from: Data(words[1].utf8)) {
                        continuation.yield(.boundFolders(folders))
                    }
                }
                close(connection)
                continuation.finish()
            }
        }
    }

    func waitUntilReady(timeout: Duration) async throws {
        let deadline = ContinuousClock.now + timeout
        while true {
            do {
                try await setTime()
                return
            } catch AgentError.notReady where ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    func setTime() async throws {
        _ = try await request("time \(clock_gettime_nsec_np(CLOCK_REALTIME))")
    }

    private func relay(_ client: Int32, request: String, reading: Relay.Reader? = nil) {
        let guest: Int32
        do {
            guest = try connections.take()
        } catch {
            log("relay to the VM failed: \(error)")
            close(client)
            return
        }
        let expected = links.expect()
        defer { links.forget(expected.name) }
        guard (try? send("\(request) \(expected.name)", on: guest)) != nil,
              Relay.guestStaysUsable(afterRelaying: client, through: guest, link: expected.link, reading: reading)
        else {
            close(guest)
            return
        }
        connections.giveBack(guest)
    }

    private func send(_ line: String, on connection: Int32) throws {
        let bytes = Array((line + "\n").utf8)
        guard bytes.withUnsafeBytes({ Relay.writeAll(connection, $0) }) else { throw AgentError.notReady }
    }
}

enum AgentError: Error, CustomStringConvertible {
    case notReady
    case refused(String)

    var description: String {
        switch self {
        case .notReady: "the VM is not answering"
        case .refused(let reason): reason
        }
    }
}
