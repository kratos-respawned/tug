import Foundation
import TugCore

final class ControlServer: Sendable {
    private let incoming: any DispatchSourceRead

    init(daemon: Daemon) throws {
        let listener = try UnixSocket.listen(at: Paths.controlSocket.path)
        chmod(Paths.controlSocket.path, 0o600)
        incoming = makeAcceptSource(listener: listener) { connection in
            var noSignal: Int32 = 1
            setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
            Task { await Self.serve(connection, daemon: daemon) }
        }
        incoming.setCancelHandler {
            close(listener)
            unlink(Paths.controlSocket.path)
        }
        incoming.resume()
    }

    func stop() {
        incoming.cancel()
    }

    private static func serve(_ connection: Int32, daemon: Daemon) async {
        guard let line = await SocketReader(connection).line() else {
            close(connection)
            return
        }
        guard line.hasPrefix("{") else { return await serveText(line, on: connection, daemon: daemon) }
        let reply: ControlReply
        do {
            switch try JSONDecoder().decode(ControlRequest.self, from: Data(line.utf8)) {
            case .status:
                reply = ControlReply(status: try await daemon.status())
            case .stop:
                // The connection closes when the VM is off and this process ends.
                await daemon.shutDown()
                reply = ControlReply()
            case .clock(let time, let target):
                reply = try await changeClock(time, of: target, daemon: daemon)
            case .watch:
                return daemon.watchers.add(connection)
            case .docker:
                return Thread.detachNewThread { daemon.agent.relayToDocker(connection) }
            case .machine(.shell(let shell)):
                return Thread.detachNewThread { Machines.relayShell(shell, client: connection) }
            case .machine(let request):
                reply = try await Machines.answer(request, agent: daemon.agent)
            case .app(let request):
                reply = try await daemon.guiSessions.answer(request)
            case .android(.shell(let shell)):
                return Thread.detachNewThread { Machines.relayShell(shell, client: connection, request: "android shell") }
            case .android(let request):
                reply = try await Android.answer(request, agent: daemon.agent)
            }
        } catch let error as DecodingError {
            reply = ControlReply(error: Self.describe(error))
        } catch {
            reply = ControlReply(error: "\(error)")
        }
        answer(reply.line, on: connection)
    }

    // The text requests of tug versions before the JSON format.
    private static func serveText(_ request: String, on connection: Int32, daemon: Daemon) async {
        let words = request.split(separator: " ").map(String.init)
        let reply: String
        do {
            switch words.first {
            case "status":
                reply = String(decoding: try JSONEncoder().encode(await daemon.status()), as: UTF8.self)
            case "stop":
                await daemon.shutDown()
                reply = "ok"
            case "clock" where words.count == 4:
                reply = try await daemon.agent.request(words.joined(separator: " "))
                daemon.watchers.send(.clocksChanged)
            default:
                reply = "error: unknown request \(request)"
            }
        } catch {
            reply = "error: \(error)"
        }
        answer(Data((reply + "\n").utf8), on: connection)
    }

    private static func changeClock(_ time: String, of target: ClockTarget, daemon: Daemon) async throws -> ControlReply {
        let request = switch target {
        case .container(let name): "clock \(time) container \(name)"
        case .project(let name): "clock \(time) project \(name)"
        case .machine(let name): "machine clock \(name) \(time)"
        }
        let changes = try await daemon.agent.request(request)
        daemon.watchers.send(.clocksChanged)
        if case .machine = target { await Machines.remember(agent: daemon.agent) }
        var clocks: [ClockReading] = []
        var notes: [String] = []
        for line in changes.split(separator: "\n") {
            let words = line.split(separator: " ")
            if words.count == 2, let offset = Int64(words[1]) {
                clocks.append(ClockReading(name: String(words[0]), offsetSeconds: offset))
            } else {
                notes.append(String(line))
            }
        }
        return ControlReply(clocks: clocks, notes: notes)
    }

    private static func answer(_ reply: Data, on connection: Int32) {
        _ = reply.withUnsafeBytes { Relay.writeAll(connection, $0) }
        close(connection)
    }

    private static func describe(_ error: DecodingError) -> String {
        switch error {
        case .dataCorrupted(let context), .keyNotFound(_, let context), .typeMismatch(_, let context), .valueNotFound(_, let context):
            context.debugDescription
        @unknown default:
            "\(error)"
        }
    }
}
