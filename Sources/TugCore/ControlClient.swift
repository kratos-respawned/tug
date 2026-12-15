import Foundation

// What the tug command and the app use to talk to a running tugd.
public struct ControlClient: Sendable {
    private let socket: String

    public init(socket: URL = Paths.controlSocket) {
        self.socket = socket.path
    }

    public func status() async throws -> Status {
        guard let status = try await ask(.status).status else { throw ControlError.unreadable }
        return status
    }

    // tugd ends without a reply once the VM is off.
    public func stop() async throws {
        _ = try await ask(.stop, allowingNoReply: true)
    }

    public func setClock(_ time: String, of target: ClockTarget) async throws -> (clocks: [ClockReading], notes: [String]) {
        let reply = try await ask(.clock(time, of: target))
        return (reply.clocks ?? [], reply.notes ?? [])
    }

    public func events() -> AsyncThrowingStream<ControlEvent, any Error> {
        AsyncThrowingStream { continuation in
            let connection: Int32
            do {
                connection = try send(.watch)
            } catch {
                return continuation.finish(throwing: error)
            }
            // Ending the stream wakes the blocked read below.
            continuation.onTermination = { _ in shutdown(connection, SHUT_RDWR) }
            Task {
                let reader = SocketReader(connection)
                while let line = await reader.line() {
                    if line.hasPrefix("error: ") { continuation.finish(throwing: ControlError.refused(String(line.dropFirst(7)))) }
                    guard let reply = try? JSONDecoder().decode(ControlReply.self, from: Data(line.utf8)) else { continue }
                    if let error = reply.error { continuation.finish(throwing: ControlError.refused(error)) }
                    if let event = reply.event { continuation.yield(event) }
                }
                // Finished first, so the shutdown in onTermination still names this socket.
                continuation.finish()
                close(connection)
            }
        }
    }

    public func machines(_ request: MachineRequest) async throws -> ControlReply {
        try await ask(.machine(request))
    }

    public func apps(_ request: AppRequest) async throws -> ControlReply {
        try await ask(.app(request))
    }

    public func openShell(_ shell: MachineShell) throws -> Int32 {
        try send(.machine(.shell(shell)))
    }

    public func android(_ request: AndroidRequest) async throws -> ControlReply {
        try await ask(.android(request))
    }

    public func openAndroidShell(_ shell: MachineShell) throws -> Int32 {
        try send(.android(.shell(shell)))
    }

    // A connected socket that speaks the Docker Engine API, for reads that must not keep the VM awake.
    public func openDocker() throws -> Int32 {
        try send(.docker)
    }

    // Wakes the VM through launchd when it is stopped, like any Docker client.
    public static func wakeEngine() async throws -> Duration {
        let started = ContinuousClock.now
        guard let connection = try? UnixSocket.connect(to: Paths.dockerSocket.path) else { throw ControlError.notRunning }
        defer { close(connection) }
        let ping = Array("GET /_ping HTTP/1.1\r\nHost: docker\r\nConnection: close\r\n\r\n".utf8)
        _ = write(connection, ping, ping.count)
        let reply = await SocketReader(connection).all()
        guard reply.hasPrefix("HTTP/1.1 200") else {
            let body = reply.components(separatedBy: "\r\n\r\n").dropFirst().joined()
            let message = (try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)))?["message"]
            throw ControlError.refused(message ?? "Docker did not answer: \(reply.prefix(80))")
        }
        return started.duration(to: .now)
    }

    private func ask(_ request: ControlRequest, allowingNoReply: Bool = false) async throws -> ControlReply {
        let connection = try send(request)
        defer { close(connection) }
        let text = await SocketReader(connection).all().trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty && allowingNoReply { return ControlReply() }
        guard let reply = try? JSONDecoder().decode(ControlReply.self, from: Data(text.utf8)) else {
            throw text.hasPrefix("error: ") ? ControlError.refused(String(text.dropFirst(7))) : ControlError.unreadable
        }
        if let error = reply.error { throw ControlError.refused(error) }
        return reply
    }

    private func send(_ request: ControlRequest) throws -> Int32 {
        guard let connection = try? UnixSocket.connect(to: socket) else { throw ControlError.notRunning }
        var noSignal: Int32 = 1
        setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        let line = request.line
        let written = line.withUnsafeBytes { write(connection, $0.baseAddress, $0.count) }
        guard written == line.count else {
            close(connection)
            throw ControlError.notRunning
        }
        return connection
    }
}

public enum ControlError: Error, Equatable, CustomStringConvertible {
    case notRunning
    case refused(String)
    case unreadable

    public var description: String {
        switch self {
        case .notRunning: "Tug is not running"
        case .refused(let reason): reason
        case .unreadable: "tugd sent a reply this version cannot read"
        }
    }
}
