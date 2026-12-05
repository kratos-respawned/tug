import Foundation
import TugCore

final class ControlServer: Sendable {
    private let incoming: any DispatchSourceRead

    init(daemon: Daemon) throws {
        let listener = try UnixSocket.listen(at: Paths.controlSocket.path)
        chmod(Paths.controlSocket.path, 0o600)
        incoming = makeAcceptSource(listener: listener) { connection in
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
        defer { close(connection) }
        guard let request = await SocketReader(connection).line() else { return }
        let words = request.split(separator: " ").map(String.init)
        let reply: String
        do {
            switch words.first {
            case "status":
                reply = String(decoding: try JSONEncoder().encode(await daemon.status()), as: UTF8.self)
            case "stop":
                // The connection closes when the VM is off and this process ends.
                await daemon.shutDown()
                reply = "ok"
            case "clock" where words.count == 4:
                reply = try await daemon.agent.request(words.joined(separator: " "))
            default:
                reply = "error: unknown request \(request)"
            }
        } catch {
            reply = "error: \(error)"
        }
        let bytes = Array((reply + "\n").utf8)
        _ = write(connection, bytes, bytes.count)
    }
}
